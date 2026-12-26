open Test_util
module J = Yojson.Basic
module Ds = Datascript
module Q = Query_block_test
module R = Result_view_test
let member = Q.member
let result response = check_eq ~msg:(J.to_string response) (member "ok" response) (`Bool true); member "result" response

let graph_catalog_network_is_prepared_without_sending () =
  let sent = ref false in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    send = (fun _ -> sent := true; Error "The UI must not wait for the network") } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com","token":"test-token","graphId":""}|}));
  let prepared = result (Rpc_test.dispatch_json session "prepareGraphCatalog" "{}") in
  check (not !sent);
  check_eq (member "url" (member "request" prepared)) (`String "https://example.com/graphs");
  let completed = result (Rpc_test.dispatch_json session "completeGraphCatalog" (J.to_string (`Assoc [
    "baseUrl", `String "https://example.com"; "token", `String "test-token";
    "status", `Int 200; "body", `String {|{"graphs":[{"graph-id":"remote","graph-name":"Remote","graph-ready-for-use?":true}]}|} ]))) in
  check (not !sent);
  check_eq (List.length (Q.items "graphs" completed)) 1;
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://other.test","token":"new-token","graphId":""}|}));
  let stale = Rpc_test.dispatch_json session "completeGraphCatalog" (J.to_string (`Assoc [
    "baseUrl", `String "https://example.com"; "token", `String "test-token";
    "status", `Int 200; "body", `String "[]"])) in
  check_eq ~msg:"A late response cannot replace a different account's graph catalog" (member "ok" stale) (`Bool false)

let refresh_with_catalog_responses responses =
  let attempts = ref 0 in
  let remaining = ref responses in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    send = (fun _ ->
      incr attempts;
      match !remaining with
      | response :: rest -> remaining := rest; response
      | [] -> Error "unexpected graph catalog request") } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com","token":"test-token","graphId":""}|}));
  Rpc_test.dispatch_json session "refresh" "", attempts

let initial_catalog_refresh_retries_once_only_for_transient_failures () =
  let transient, transient_attempts = refresh_with_catalog_responses [
    Ok (Api.response 503 "unavailable");
    Ok (Api.response 200 Rpc_test.encrypted_graph_catalog) ] in
  let completed = result transient in
  check_eq !transient_attempts 2;
  let graphs = Q.items "graphs" completed in
  check_eq (List.length graphs) 1;
  check_eq (member "id" (List.hd graphs)) (`String "encrypted-1");
  check_eq (member "isEncrypted" (List.hd graphs)) (`Bool true);
  let persistent, persistent_attempts = refresh_with_catalog_responses [
    Error "offline"; Error "offline" ] in
  check_eq !persistent_attempts 2;
  check_eq (member "ok" persistent) (`Bool false);
  let unauthorized, unauthorized_attempts = refresh_with_catalog_responses [
    Ok (Api.response 401 "unauthorized") ] in
  check_eq !unauthorized_attempts 1;
  check_eq (member "ok" unauthorized) (`Bool false)

let remote_deletion_only_targets_a_managed_graph () =
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some
      {|{"graphs":[{"graph-id":"owned","role":"manager"},{"graph-id":"shared","role":"member"}]}|}) } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com/api","token":"test-token","graphId":""}|}));
  let prepare id = Rpc_test.dispatch_json session "prepareGraphDeletion"
    (J.to_string (`Assoc ["graphId", `String id])) in
  check_eq (member "ok" (prepare "shared")) (`Bool false);
  let request = member "request" (result (prepare "owned")) in
  check_eq (member "method" request) (`String "DELETE");
  check_eq (member "url" request) (`String "https://example.com/graphs/owned")

let deleting_selected_remote_preserves_download () =
  let saved = ref {|{"graphs":[{"graph-id":"owned","graph-name":"Trip","graph-ready-for-use?":true,"graph-e2ee?":false,"role":"manager"}]}|} in
  let restore () =
    let session = Rpc_session.create_session { Rpc_session.default_options with
      load_graph_catalog = Some (fun () -> Some !saved);
      save_graph_catalog = Some (fun body -> saved := body) } in
    let call = Rpc_test.dispatch_json session in
    let snapshot = result (call "configure"
      {|{"baseUrl":"https://example.com","token":"test","graphId":"owned"}|}) in
    call, snapshot in
  let call, _ = restore () in
  let prepare = {|{"graphId":"owned"}|} in
  ignore (result (call "prepareGraphDeletion" prepare));
  ignore (result (call "completeGraphCatalog"
    {|{"baseUrl":"https://example.com","token":"test","deletedGraphId":"owned","keepLocal":true,"status":204}|}));
  ignore (result (call "completeGraphCatalog"
    {|{"baseUrl":"https://example.com","token":"test","status":200,"body":"{\"graphs\":[]}"}|}));
  let call, snapshot = restore () in
  check_eq (List.map (member "name") (Q.items "graphs" snapshot)) [`String "Trip"];
  check_eq (member "ok" (call "prepareGraphDeletion" prepare)) (`Bool false);
  check_eq (member "ok" (call "beginSyncTransport" "{}")) (`Bool false)


let read_file path =
  let channel = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr channel) (fun () ->
    really_input_string channel (in_channel_length channel))

let write_file path content =
  let channel = open_out_gen [ Open_wronly; Open_creat; Open_trunc; Open_binary ] 0o600 path in
  Fun.protect ~finally:(fun () -> close_out_noerr channel) (fun () ->
    output_string channel content)

let rec remove_tree path =
  match (try Some (Unix.lstat path) with Unix.Unix_error _ -> None) with
  | None -> ()
  | Some { Unix.st_kind = Unix.S_DIR; _ } ->
    Array.iter (fun name -> remove_tree (Filename.concat path name)) (Sys.readdir path);
    Unix.rmdir path
  | Some _ -> Sys.remove path

let with_mobile_host f =
  let root = Filename.temp_file "logseq-catalog-retention" "" in
  Sys.remove root;
  Unix.mkdir root 0o700;
  let host = Mobile_session.create (fun _ -> failwith "unexpected crypto call") in
  Fun.protect
    ~finally:(fun () ->
      Mobile_database.close host.Mobile_session.database;
      remove_tree root)
    (fun () -> f host root)

let graph_record ?name ?schema_version ?(role = Some "manager") ?(e2ee = false)
    ?(ready = true) ?(local_only = false) id : Api.api_graph =
  { Api.id = id
  ; name = Option.value ~default:id name
  ; schema_version
  ; role
  ; local_only
  ; e2ee
  ; ready
  }

let write_catalog path graphs =
  let catalog = Sqlite.open_session path in
  Fun.protect ~finally:(fun () -> Sqlite.close catalog) (fun () ->
    Sqlite.store_string catalog "logseq/graph-catalog/v1" (Api.graph_catalog_body graphs))

let write_checkpoint path graph_id =
  match Sync_checkpoint.save_checkpoint_atomic path (Sync_checkpoint.create graph_id "65.34" 0) with
  | Ok () -> ()
  | Error message -> fail message

let write_sqlite_checkpoint path graph_id =
  match Graph_store.write_checkpoint path (Sync_checkpoint.create graph_id "65.34" 0) with
  | Ok () -> ()
  | Error message -> fail message

let write_real_graph directory =
  let active = Filename.concat directory "graph.sqlite" in
  Graph_sqlite.prepare_staging active;
  ignore (Datascript.store (Graph_bootstrap.install_canonical_entities
    (Datascript.parse_tx_data_string Graph_bootstrap_data.transaction_edn
     |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active)));
  active

let open_mobile host catalog_path =
  let request = J.to_string (`Assoc [
    "apiVersion", `Int 1; "method", `String "open";
    "params", `Assoc ["path", `String catalog_path] ]) in
  let response = J.from_string (Mobile_session.call host request) in
  check_eq ~msg:"opening the mobile catalog succeeds" (member "ok" response) (`Bool true);
  !(host.Mobile_session.session)

let configure ?(graph_id = "") ?(token = "test-token")
    ?(base_url = "https://example.com") session =
  result (Rpc_test.dispatch_json session "configure"
    (J.to_string (`Assoc [
      "baseUrl", `String base_url; "graphId", `String graph_id; "token", `String token ])))

let complete_catalog ?(base_url = "https://example.com") ?(token = "test-token")
    ?(status = 200) session body =
  Rpc_test.dispatch_json session "completeGraphCatalog"
    (J.to_string (`Assoc [
      "baseUrl", `String base_url; "token", `String token;
      "status", `Int status; "body", `String body ]))

let catalog_graphs session =
  (Session_types.state session).Session_types.available_graphs

let find_graph session id =
  List.find_opt (fun (graph : Api.api_graph) -> graph.id = id) (catalog_graphs session)

let response_ids response =
  Q.items "graphs" response
  |> List.map (fun row -> match member "id" row with `String id -> id | _ -> "")

let check_local_graph ?(msg = "retained local graph") ~name ~schema_version ~e2ee ~ready graph =
  match graph with
  | Some (graph : Api.api_graph) ->
    check ~msg (graph.name = name && graph.schema_version = schema_version
      && graph.e2ee = e2ee && graph.ready = ready && graph.role = None && graph.local_only)
  | None -> check ~msg false

let omission_retains_downloaded_graph_in_mobile_storage_across_restart () =
  with_mobile_host (fun host root ->
    let catalog_path = Filename.concat root "logseq.sqlite" in
    write_catalog catalog_path [
      graph_record ~name:"Field Notes" ~schema_version:"65.34" ~e2ee:true ~ready:true "field-1";
      graph_record ~name:"Control" "control-1";
      graph_record ~name:"Cloud Only" "cloud-1" ];
    let graphs_root = Filename.concat root "graphs" in
    Unix.mkdir graphs_root 0o700;
    let field_dir = Filename.concat graphs_root "opaque-copy-name" in
    Unix.mkdir field_dir 0o700;
    let active = write_real_graph field_dir in
    write_sqlite_checkpoint active "field-1";
    let active_bytes = read_file active in
    let control_body =
      {|{"graphs":[{"graph-id":"control-1","graph-name":"Control","graph-e2ee?":false,"graph-ready-for-use?":true,"role":"manager"}]}|} in
    let session = open_mobile host catalog_path in
    ignore (configure session);
    let completed = result (complete_catalog session control_body) in
    check_eq ~msg:"picker retains downloaded graph and drops remote-only"
      (List.sort compare (response_ids completed)) ["control-1"; "field-1"];
    check_local_graph ~msg:"omitted downloaded graph metadata"
      ~name:"Field Notes" ~schema_version:(Some "65.34") ~e2ee:true ~ready:true
      (find_graph session "field-1");
    check_eq ~msg:"remote-only graph is dropped" (find_graph session "cloud-1") None;
    check_eq ~msg:"local files unchanged" (read_file active) active_bytes;
    let restarted = open_mobile host catalog_path in
    check_local_graph ~msg:"restart preserves retained graph"
      ~name:"Field Notes" ~schema_version:(Some "65.34") ~e2ee:true ~ready:true
      (find_graph restarted "field-1");
    check_eq ~msg:"restart keeps remote-only graph dropped" (find_graph restarted "cloud-1") None;
    ignore (configure restarted);
    let repeated = result (complete_catalog restarted control_body) in
    check_eq ~msg:"repeat refresh keeps retained graph without duplication"
      (List.sort compare (response_ids repeated)) ["control-1"; "field-1"];
    check_local_graph ~msg:"repeat refresh keeps local metadata"
      ~name:"Field Notes" ~schema_version:(Some "65.34") ~e2ee:true ~ready:true
      (find_graph restarted "field-1"))

let omission_requires_valid_local_evidence () =
  with_mobile_host (fun host root ->
    let catalog_path = Filename.concat root "logseq.sqlite" in
    let graphs_root = Filename.concat root "graphs" in
    Unix.mkdir graphs_root 0o700;
    let directory name =
      let path = Filename.concat graphs_root name in
      Unix.mkdir path 0o700;
      path in
    let active directory content = write_file (Filename.concat directory "graph.sqlite") content in
    let outside = Filename.concat root "outside" in
    Unix.mkdir outside 0o700;
    ignore (active outside "outside-db");
    write_checkpoint (Filename.concat outside "sync.checkpoint") "symlink-dir";
    let good = directory "unrelated-folder-name" in
    ignore (write_real_graph good);
    write_checkpoint (Filename.concat good "sync.checkpoint") "good";
    let missing_db = directory "missing-db" in
    write_checkpoint (Filename.concat missing_db "sync.checkpoint") "missing-db";
    let missing_checkpoint = directory "missing-checkpoint" in
    ignore (active missing_checkpoint "db");
    let bad_checkpoint = directory "bad-checkpoint" in
    ignore (write_real_graph bad_checkpoint);
    write_file (Filename.concat bad_checkpoint "sync.checkpoint") "not a checkpoint";
    let wrong_id = directory "wrong-id" in
    ignore (write_real_graph wrong_id);
    write_checkpoint (Filename.concat wrong_id "sync.checkpoint") "different-id";
    Unix.symlink outside (Filename.concat graphs_root "symlink-dir");
    let symlink_db = directory "symlink-db" in
    Unix.symlink (Filename.concat outside "graph.sqlite")
      (Filename.concat symlink_db "graph.sqlite");
    write_checkpoint (Filename.concat symlink_db "sync.checkpoint") "symlink-db";
    let symlink_checkpoint = directory "symlink-checkpoint" in
    ignore (active symlink_checkpoint "db");
    Unix.symlink (Filename.concat outside "sync.checkpoint")
      (Filename.concat symlink_checkpoint "sync.checkpoint");
    let ids = [ "good"; "missing-db"; "missing-checkpoint"; "bad-checkpoint";
      "wrong-id"; "symlink-dir"; "symlink-db"; "symlink-checkpoint" ] in
    write_catalog catalog_path
      (List.map (fun id -> graph_record ~name:("Graph " ^ id) ~schema_version:"65.34"
        ~e2ee:true ~ready:true id) ids);
    let session = open_mobile host catalog_path in
    ignore (configure session);
    let completed = result (complete_catalog session {|{"graphs":[]}|}) in
    check_eq ~msg:"only regular db with matching valid checkpoint is retained"
      (response_ids completed) ["good"];
    check_local_graph ~msg:"valid local evidence"
      ~name:"Graph good" ~schema_version:(Some "65.34") ~e2ee:true ~ready:true
      (find_graph session "good");
    List.iter (fun id ->
      check ~msg:("invalid local evidence is not retained: " ^ id)
        (find_graph session id = None)) (List.tl ids))

let omission_does_not_follow_a_symlinked_graphs_root () =
  with_mobile_host (fun host root ->
    let outside_graphs = Filename.concat root "outside-graphs" in
    Unix.mkdir outside_graphs 0o700;
    let copy = Filename.concat outside_graphs "valid-copy" in
    Unix.mkdir copy 0o700;
    ignore (write_real_graph copy);
    write_checkpoint (Filename.concat copy "sync.checkpoint") "outside-valid";
    Unix.symlink outside_graphs (Filename.concat root "graphs");
    let catalog_path = Filename.concat root "logseq.sqlite" in
    write_catalog catalog_path [ graph_record ~name:"Outside" "outside-valid" ];
    let session = open_mobile host catalog_path in
    ignore (configure session);
    let completed = result (complete_catalog session {|{"graphs":[]}|}) in
    check_eq ~msg:"a symlinked graphs root is not traversed" (response_ids completed) [])

let omission_scans_only_for_relevant_omissions () =
  let saved = ref (Api.graph_catalog_body [
    graph_record ~name:"Legacy" ~local_only:true ~role:None "legacy";
    graph_record ~name:"Cloud" "cloud" ]) in
  let scans = ref 0 in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !saved);
    save_graph_catalog = Some (fun body -> saved := body);
    downloaded_graph_ids = Some (fun () -> incr scans; ["orphan"]) } in
  ignore (configure session);
  let first = result (complete_catalog session {|{"graphs":[]}|}) in
  check_eq ~msg:"scan runs once for omitted nonlocal graph" !scans 1;
  check_eq ~msg:"local-only preserved and orphan not imported" (response_ids first) ["legacy"];
  ignore (result (complete_catalog session {|{"graphs":[]}|}));
  check_eq ~msg:"repeat local-only refresh does not scan" !scans 1;
  let control_saved = ref (Api.graph_catalog_body [
    graph_record ~name:"Field" "field"; graph_record ~name:"Control" "control" ]) in
  let control_scans = ref 0 in
  let control = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !control_saved);
    save_graph_catalog = Some (fun body -> control_saved := body);
    downloaded_graph_ids = Some (fun () -> incr control_scans; ["field"]) } in
  ignore (configure control);
  let unchanged = result (complete_catalog control
    {|{"graphs":[{"graph-id":"field","graph-name":"","schema-version":"","graph-e2ee?":"false","graph-ready-for-use?":1,"role":"manager"},{"graph-id":"control","graph-name":"Control","graph-e2ee?":false,"graph-ready-for-use?":true,"role":"manager"}]}|}) in
  check_eq ~msg:"no omission does not scan" !control_scans 0;
  check_eq ~msg:"remote graphs remain without duplicates"
    (List.sort compare (response_ids unchanged)) ["control"; "field"]

let invalid_catalog_responses_do_not_revoke_or_scan () =
  let original = Api.graph_catalog_body [
    graph_record ~name:"Field" ~schema_version:"65.34" ~e2ee:true ~ready:true "field" ] in
  let saved = ref original and scans = ref 0 in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !saved);
    save_graph_catalog = Some (fun body -> saved := body);
    downloaded_graph_ids = Some (fun () -> incr scans; ["field"]) } in
  ignore (configure session);
  List.iter (fun body ->
    let response = complete_catalog session body in
    check_eq ~msg:("malformed body rejected: " ^ body) (member "ok" response) (`Bool false);
    check_eq ~msg:("malformed body unchanged: " ^ body) !saved original;
    check_eq ~msg:("malformed body no scan: " ^ body) !scans 0)
    [ "[]"; "{}"; {|{"graphs":null}|}; {|{"graphs":{}}|}; {|{"graphs":["field"]}|};
      {|{"graphs":[{"graph-name":"Missing id"}]}|}; {|{"graphs":[{"graph-id":""}]}|};
      {|{"graphs":[{"graph-id":"field"},{"graph-id":"field"}]}|}; "not json" ];
  let failed = complete_catalog ~status:503 session {|{"graphs":[]}|} in
  check_eq ~msg:"failed response rejected" (member "ok" failed) (`Bool false);
  check_eq ~msg:"failed response unchanged" !saved original;
  let stale = complete_catalog ~token:"other-token" session {|{"graphs":[]}|} in
  check_eq ~msg:"stale response rejected"
    (member "code" (member "error" stale)) (`String "stale_graph_catalog");
  check_eq ~msg:"stale response unchanged" !saved original;
  check_eq ~msg:"failed and stale responses do not scan" !scans 0;
  let error_saved = ref original in
  let error_session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !error_saved);
    save_graph_catalog = Some (fun body -> error_saved := body);
    downloaded_graph_ids = Some (fun () -> failwith "storage read failed") } in
  ignore (configure error_session);
  let storage_error = complete_catalog error_session {|{"graphs":[]}|} in
  check_eq ~msg:"local storage read error fails closed"
    (member "ok" storage_error) (`Bool false);
  check_eq ~msg:"local storage read error keeps known graph"
    !error_saved original

let direct_refresh_retains_and_rejects_invalid () =
  List.iter (fun action ->
    let scans = ref 0 and requests = ref 0 in
    let session = Rpc_session.create_session { Rpc_session.default_options with
      load_graph_catalog = Some (fun () -> Some (Api.graph_catalog_body [
        graph_record ~name:"Field" ~schema_version:"65.34" ~e2ee:true ~ready:true "field";
        graph_record ~name:"Cloud" "cloud" ]));
      downloaded_graph_ids = Some (fun () -> incr scans; ["field"]);
      send = (fun _ -> incr requests; Ok (Api.response 200 {|{"graphs":[]}|})) } in
    ignore (configure session);
    let response = result (Rpc_test.dispatch_json session action "") in
    check_eq ~msg:(action ^ " retains downloaded graph") (response_ids response) ["field"];
    check_eq ~msg:(action ^ " scans and requests once") (!scans, !requests) (1, 1);
    check_local_graph ~msg:(action ^ " retained metadata")
      ~name:"Field" ~schema_version:(Some "65.34") ~e2ee:true ~ready:true
      (find_graph session "field");
    check_eq ~msg:(action ^ " drops cloud-only graph") (find_graph session "cloud") None)
    ["refresh"; "refreshGraphCatalog"];
  let original = Api.graph_catalog_body [ graph_record ~name:"Field" "field" ] in
  let saved = ref original and scans = ref 0 in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !saved);
    save_graph_catalog = Some (fun body -> saved := body);
    downloaded_graph_ids = Some (fun () -> incr scans; ["field"]);
    send = (fun _ -> Ok (Api.response 200 "[]")) } in
  ignore (configure session);
  check_eq ~msg:"direct invalid refresh fails"
    (member "ok" (Rpc_test.dispatch_json session "refresh" "")) (`Bool false);
  check_eq ~msg:"direct refresh catalog keeps original"
    (response_ids (result (Rpc_test.dispatch_json session "refreshGraphCatalog" ""))) ["field"];
  check_eq ~msg:"invalid direct responses leave catalog and scan unchanged"
    (!saved, !scans) (original, 0)

let selected_omission_invalidates_sync_pending_and_snapshot_import () =
  let saved = ref (Api.graph_catalog_body [
    graph_record ~name:"Field" ~schema_version:"65.34" ~e2ee:false ~ready:true "field" ]) in
  let scans = ref 0 and applied = ref 0 and imported = ref 0 in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !saved);
    save_graph_catalog = Some (fun body -> saved := body);
    downloaded_graph_ids = Some (fun () -> incr scans; ["field"]);
    sync_cursor = Some (fun () -> Some 10);
    apply_sync_event = Some (fun _ -> incr applied; Ok ());
    import_snapshot = Some (fun _ -> incr imported; Ok ()) } in
  ignore (configure ~graph_id:"field" session);
  ignore (result (Rpc_test.dispatch_json session "send"
    {|{"text":"Pending note","uuid":"pending-1","now":100}|}));
  check ~msg:"pending work before omission"
    (Rpc_test.pending_request (Rpc_test.dispatch_json session "beginPendingSync" "") <> None);
  let transport_generation =
    match member "generation" (member "syncTransport"
      (result (Rpc_test.dispatch_json session "beginSyncTransport" "{}"))) with
    | `Int value -> value | _ -> fail "expected transport generation" in
  let download_generation =
    match member "generation" (member "graphBootstrap"
      (result (Rpc_test.dispatch_json session "bootstrapGraph"
         {|{"graphId":"field","activePath":"/missing/a","checkpointPath":"/missing/c","isEncrypted":false,"hasAccessToken":true}|}))) with
    | `Int value -> value | _ -> fail "expected download generation" in
  let completed = result (complete_catalog session {|{"graphs":[]}|}) in
  check_eq ~msg:"selected graph retained local-only" (response_ids completed) ["field"];
  check_local_graph ~msg:"selected omitted graph metadata"
    ~name:"Field" ~schema_version:(Some "65.34") ~e2ee:false ~ready:true
    (find_graph session "field");
  check_eq ~msg:"local-only snapshot state" (member "isGraphLocalOnly" completed) (`Bool true);
  check_eq ~msg:"selected omission scans once" !scans 1;
  check_eq ~msg:"pending work cleared"
    (Rpc_test.pending_request (Rpc_test.dispatch_json session "beginPendingSync" "")) None;
  check_eq ~msg:"sync refused for local-only graph"
    (member "ok" (Rpc_test.dispatch_json session "beginSyncTransport" "{}")) (`Bool false);
  ignore (result (Rpc_test.dispatch_json session "syncTransportEvent"
    (J.to_string (`Assoc ["generation", `Int transport_generation; "graphId", `String "field";
      "type", `String "frame"; "body", `String {|{"type":"pull/ok","t":12,"data":[]}|}]))));
  check_eq ~msg:"stale transport frame ignored" !applied 0;
  let stale_import = Rpc_test.dispatch_json session "importSnapshot"
    (J.to_string (`Assoc ["graphId", `String "field"; "forceSnapshot", `Bool true;
      "generation", `Int download_generation])) in
  check_eq ~msg:"stale snapshot rejected"
    (member "code" (member "error" stale_import)) (`String "graph_changed");
  let current_import = Rpc_test.dispatch_json session "importSnapshot"
    (J.to_string (`Assoc ["graphId", `String "field"; "forceSnapshot", `Bool true;
      "generation", `Int (download_generation + 1)])) in
  check_eq ~msg:"local-only snapshot rejected"
    (member "code" (member "error" current_import)) (`String "snapshot_unavailable");
  check_eq ~msg:"no snapshot imported after omission" !imported 0;
  let restored = result (complete_catalog session
    {|{"graphs":[{"graph-id":"field","graph-name":"Field Restored","schema-version":"65.35","graph-e2ee?":false,"graph-ready-for-use?":true,"role":"manager"}]}|}) in
  check_eq ~msg:"regrant produces one remote row" (response_ids restored) ["field"];
  (match find_graph session "field" with
   | Some graph ->
     check ~msg:"regrant restores remote metadata"
       (not graph.local_only && graph.role = Some "manager" && graph.name = "Field Restored")
   | None -> fail "regranted graph is missing");
  check_eq ~msg:"regrant does not scan" !scans 1;
  check_eq ~msg:"sync available after regrant"
    (member "ok" (Rpc_test.dispatch_json session "beginSyncTransport" "{}")) (`Bool true)

let explicit_forget_and_delete_are_not_revived_by_local_files () =
  let saved = ref (Api.graph_catalog_body [ graph_record ~name:"Field" "field" ]) in
  let scans = ref 0 in
  let make_session () = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some !saved);
    save_graph_catalog = Some (fun body -> saved := body);
    downloaded_graph_ids = Some (fun () -> incr scans; ["field"]) } in
  let session = make_session () in
  ignore (configure ~graph_id:"field" session);
  ignore (result (complete_catalog session {|{"graphs":[]}|}));
  ignore (result (Rpc_test.dispatch_json session "forgetLocalGraph" {|{"graphId":"field"}|}));
  let after_forget = result (complete_catalog session {|{"graphs":[]}|}) in
  check_eq ~msg:"forgotten row is not resurrected from local files"
    (response_ids after_forget) [];
  saved := Api.graph_catalog_body [ graph_record ~name:"Field" "field" ];
  let delete_session = make_session () in
  ignore (configure delete_session);
  ignore (result (Rpc_test.dispatch_json delete_session "prepareGraphDeletion" {|{"graphId":"field"}|}));
  ignore (result (Rpc_test.dispatch_json delete_session "completeGraphCatalog"
    (J.to_string (`Assoc [ "baseUrl", `String "https://example.com"; "token", `String "test-token";
      "status", `Int 204; "deletedGraphId", `String "field"; "keepLocal", `Bool false ]))));
  let after_delete = result (complete_catalog delete_session {|{"graphs":[]}|}) in
  check_eq ~msg:"deleted row is not resurrected from local files"
    (response_ids after_delete) [];
  check_eq ~msg:"removed rows do not trigger scans" !scans 1

let cases =
  [
    case "omission retains downloaded graph across restart"
      omission_retains_downloaded_graph_in_mobile_storage_across_restart;
    case "omission requires valid local evidence" omission_requires_valid_local_evidence;
    case "omission does not follow a symlinked graphs root"
      omission_does_not_follow_a_symlinked_graphs_root;
    case "omission scans only for relevant omissions"
      omission_scans_only_for_relevant_omissions;
    case "invalid catalog responses do not revoke or scan"
      invalid_catalog_responses_do_not_revoke_or_scan;
    case "direct refresh retains and rejects invalid"
      direct_refresh_retains_and_rejects_invalid;
    case "selected omission invalidates sync pending and snapshot import"
      selected_omission_invalidates_sync_pending_and_snapshot_import;
    case "explicit forget and delete are not revived by local files"
      explicit_forget_and_delete_are_not_revived_by_local_files;
    case "remote deletion keeps the selected local graph offline" deleting_selected_remote_preserves_download;
    case "remote deletion only targets a managed graph" remote_deletion_only_targets_a_managed_graph;
    case "catalog responsiveness" graph_catalog_network_is_prepared_without_sending;
    case "initial catalog refresh retries once only for transient failures"
      initial_catalog_refresh_retries_once_only_for_transient_failures;
  ]
