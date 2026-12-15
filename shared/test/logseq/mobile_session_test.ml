open Test_util

let snapshot = "{\"apiVersion\":1,\"method\":\"snapshot\",\"params\":{}}"

let catalog =
  "{\"graphs\":[{\"graph-id\":\"plain\",\"graph-name\":\"Plain\",\"graph-e2ee?\":false,\"graph-ready-for-use?\":true}]}"

let host () =
  Mobile_session.create (fun _ -> failwith "unexpected crypto call")

let rec remove_tree path =
  if Sys.file_exists path then begin
    if Sys.is_directory path then begin
      Array.iter
        (fun name -> remove_tree (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path
    end
    else Sys.remove path
  end

let with_host f =
  let path = Filename.temp_file "logseq-mobile-session" "" in
  let host = host () in
  Sys.remove path;
  Unix.mkdir path 0o755;
  Fun.protect
    ~finally:(fun () ->
       Mobile_database.close host.Mobile_session.database;
       remove_tree path)
    (fun () -> f host path)

let open_request path =
  "{\"apiVersion\":1,\"method\":\"open\",\"params\":{\"path\":"
  ^ Yojson.Basic.to_string (`String path)
  ^ "}}"

let requests_without_a_database_path_use_the_existing_session () =
  let host = host () in
  let previous = !(host.Mobile_session.session) in
  List.iter
    (fun request ->
       check_eq
         (Rpc_session.call previous request)
         (Mobile_session.call host request);
       check (previous == !(host.Mobile_session.session)))
    [
      snapshot;
      "{";
      "null";
      "{\"apiVersion\":2,\"method\":\"snapshot\",\"params\":{}}";
      "{\"apiVersion\":1,\"method\":\"open\",\"params\":{}}";
      "{\"apiVersion\":1,\"method\":\"open\",\"params\":{\"path\":42}}";
    ]

let opening_a_catalog_replaces_the_session_and_returns_its_snapshot () =
  with_host (fun host dir ->
       let path = Filename.concat dir "catalog.sqlite" in
       let saved = Sqlite.open_session path in
       let previous = !(host.Mobile_session.session) in
       Fun.protect
         ~finally:(fun () -> Sqlite.close saved)
         (fun () ->
            Sqlite.store_string saved "logseq/graph-catalog/v1" catalog);
       Cache_model.cache_local_message
         (Rpc_session.state previous).Session_types.model "draft"
         "Old session" 100;
       let response = Mobile_session.call host (open_request path) in
       let current = !(host.Mobile_session.session) in
       check (not (previous == current));
       check_eq (Rpc_session.call current snapshot) response;
       check_eq (`Bool true)
         (Yojson.Basic.Util.member "ok" (Yojson.Basic.from_string response));
       check_eq [ "plain" ]
         (List.map
            (fun (graph : Api.api_graph) -> graph.Api.id)
            (Rpc_session.state current).Session_types.available_graphs);
       check
         (Cache_model.read_block
            (Rpc_session.state current).Session_types.model "draft"
         = None))

let reopening_closes_the_old_catalog_and_retains_persisted_catalog_data () =
  with_host (fun host dir ->
       let path = Filename.concat dir "catalog.sqlite" in
       ignore (Mobile_session.call host (open_request path));
       match !(host.Mobile_session.database.Mobile_database.catalog) with
       | Some first ->
         Sqlite.store_string first "logseq/graph-catalog/v1" catalog;
         ignore (Mobile_session.call host (open_request path));
         check !(first.Sqlite.closed);
         check_eq [ "plain" ]
           (List.map
              (fun (graph : Api.api_graph) -> graph.Api.id)
              (Rpc_session.state !(host.Mobile_session.session))
              .Session_types.available_graphs)
       | None -> fail "catalog was not opened")

let database_open_failure_propagates_without_replacing_the_rpc_session () =
  with_host (fun host dir ->
       ignore (Mobile_session.call host (open_request (Filename.concat dir "catalog.sqlite")));
       let previous = !(host.Mobile_session.session) in
       check
         (try
             ignore
               (Mobile_session.call host
                  (open_request (Filename.concat dir "missing/catalog.sqlite")));
             false
           with Failure _ -> true);
       check (previous == !(host.Mobile_session.session));
       check
         (!(host.Mobile_session.database.Mobile_database.catalog) = None))

let synced_encrypted_assets_decrypt_to_raw_image_bytes () =
  with_host (fun host directory ->
    let bytes = "\137PNG\000\255image" in
    let ring = { host.Mobile_session.keyring with
      crypto = { host.keyring.crypto with decrypt_aes_gcm = (fun _ _ _ -> Ok bytes) } } in
    Hashtbl.replace ring.keys "encrypted-image" "test-key";
    let options = Mobile_session.host_options host.database ring None in
    let session = Rpc_session.create_session { options with
      load_graph_catalog = Some (fun () -> Some {|{"graphs":[{"graph-id":"encrypted-image","graph-e2ee?":true,"graph-ready-for-use?":true}]}|});
      resolve_asset_path = (fun path -> Filename.concat directory path) } in
    let call action payload = Rpc_session.call session (Yojson.Basic.to_string (`Assoc [
      "apiVersion", `Int 1; "method", `String "dispatch";
      "params", `Assoc ["action", `String action; "payload", `String payload]])) |> Yojson.Basic.from_string in
    ignore (call "configure" {|{"graphId":"encrypted-image","baseUrl":"https://api.example","token":"test"}|});
    let source = Filename.concat directory "download" in
    ignore (Asset_files.write_file source (Transit_native.Transit.Json.to_string
      (Transit_core.Json.Array [Binary "iv"; Binary "ciphertext"])));
    let result = call "cacheDownloadedAsset" (Yojson.Basic.to_string (`Assoc [
      "graphId", `String "encrypted-image"; "uuid", `String "image";
      "assetType", `String "png"; "path", `String source])) in
    let open Yojson.Basic.Util in
    check_eq ~msg:"encrypted image download succeeds" (result |> member "ok") (`Bool true);
    let path = result |> member "result" |> member "localPath" |> to_string in
    check_eq (Asset_files.read_file path) (Ok bytes))

let configured_identity_authors_new_nodes_and_survives_reopen () =
  with_host (fun host directory ->
    let module Ds = Datascript in
    let module Graph = Mobile_graph in
    let module Ops = Pending_ops in
    let graph = host.Mobile_session.database.Mobile_database.graph in
    let active = Filename.concat directory "graph.sqlite" in
    let checkpoint = Filename.concat directory "checkpoint" in
    Graph_sqlite.prepare_staging active;
    ignore (Ds.store (Graph_bootstrap.install_canonical_entities
      (Ds.parse_tx_data_string Graph_bootstrap_data.transaction_edn
       |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active)));
    (match Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create "graph" "1" 7) with
     | Ok () -> () | Error message -> fail message);
    let configure token =
      let payload = Yojson.Basic.to_string (`Assoc ["graphId", `String "graph";
        "baseUrl", `String "https://example.com"; "token", `String token]) in
      let request = Yojson.Basic.to_string (`Assoc ["apiVersion", `Int 1; "method", `String "dispatch";
        "params", `Assoc ["action", `String "configure"; "payload", `String payload]]) in
      let response = Mobile_session.call host request |> Yojson.Basic.from_string in
      check_eq ~msg:"configure succeeds" (Yojson.Basic.Util.member "ok" response) (`Bool true)
    in
    let open_graph () =
      match Graph.open_graph graph (Yojson.Basic.to_string (`Assoc ["graphId", `String "graph";
        "activePath", `String active; "checkpointPath", `String checkpoint; "isEncrypted", `Bool false])) with
      | Ok () -> () | Error message -> fail message
    in
    let database () = match !(graph.current) with
      | Some opened -> Graph_runtime.db opened.read_runtime
      | None -> fail "graph is not open" in
    let author uuid =
      let db = database () in
      match Ds.entity db (Ds.Lookup_ref ("block/uuid", Ds.Uuid uuid)) with
      | None -> None
      | Some entity ->
        match Ds.Entity.entity_attr_raw entity "logseq.property/created-by-ref" with
        | Some (Ds.One_value (Ds.Ref id)) ->
          Option.bind (Ds.entity db (Ds.Entity_id id)) (fun actor ->
            match Ds.Entity.entity_attr_raw actor "block/uuid" with
            | Some (Ds.One_value (Ds.Uuid uuid)) -> Some uuid | _ -> None)
        | _ -> None in
    let stage id intent =
      match Graph.stage graph { Ops.operation_id = id; base_t = 7; state = Ops.Queued; intent } with
      | Ok _ -> () | Error message -> fail message in
    let alice = "00000000-0000-4000-8000-000000000001" in
    let bob = "00000000-0000-4000-8000-000000000002" in
    configure "header.eyJzdWIiOiAiMDAwMDAwMDAtMDAwMC00MDAwLTgwMDAtMDAwMDAwMDAwMDAxIiwgImNvZ25pdG86dXNlcm5hbWUiOiAiQWxpY2UiLCAiZW1haWwiOiAiYWxpY2VAZXhhbXBsZS5jb20ifQ.signature";
    open_graph ();
    let journals = Graph_runtime.blocks (Option.get !(graph.current)).read_runtime in
    List.iter (fun (block : Cache_model.block) ->
      check_eq ~msg:"automatic journal nodes retain the signed-in creator" (author block.uuid) (Some alice)) journals;
    stage "page-create" (Ops.Create_page { uuid = "page"; title = "Project"; created_at = 10 });
    check_eq ~msg:"new pages carry a creator entity reference" (author "page") (Some alice);
    stage "block-create" (Ops.Insert_block { uuid = "first"; title = "First";
      page_uuid = "page"; parent_uuid = "page"; order = "a0"; created_at = 11 });
    stage "blank-create" (Ops.Insert_block { uuid = "blank"; title = "";
      page_uuid = "page"; parent_uuid = "page"; order = "a1"; created_at = 12 });
    check_eq (author "first") (Some alice);
    configure "header.eyJzdWIiOiAiMDAwMDAwMDAtMDAwMC00MDAwLTgwMDAtMDAwMDAwMDAwMDAyIiwgImNvZ25pdG86dXNlcm5hbWUiOiAiQm9iIiwgImVtYWlsIjogImJvYkBleGFtcGxlLmNvbSJ9.signature";
    stage "ordinary-edit" (Ops.Save_title { uuid = "first"; expected_title = "First"; title = "Edited" });
    check_eq ~msg:"editing another user's nonempty block preserves its creator" (author "first") (Some alice);
    stage "fill-blank" (Ops.Save_title { uuid = "blank"; expected_title = ""; title = "Bob's text" });
    check_eq ~msg:"first text entry assigns the current creator, matching Logseq" (author "blank") (Some bob);
    stage "second-create" (Ops.Insert_block { uuid = "second"; title = "Second";
      page_uuid = "page"; parent_uuid = "page"; order = "a2"; created_at = 13 });
    check_eq (author "second") (Some bob);
    open_graph ();
    check_eq ~msg:"offline pending replay preserves the original account" (author "first") (Some alice);
    check_eq (author "second") (Some bob);
    let db = database () in
    let actor = Option.get (Ds.entity db (Ds.Lookup_ref ("block/uuid", Ds.Uuid alice))) in
    check_eq (Ds.Entity.entity_attr_raw actor "logseq.property.user/email")
      (Some (Ds.One_value (Ds.String "alice@example.com")));
    configure "malformed-token";
    stage "without-identity" (Ops.Insert_block { uuid = "anonymous"; title = "Anonymous";
      page_uuid = "page"; parent_uuid = "page"; order = "a3"; created_at = 14 });
    check_eq ~msg:"invalid or removed identity never reuses a prior account" (author "anonymous") None)

let assets_are_stored_inside_the_open_graph () =
  with_host (fun host root ->
    let directory = Filename.concat root "graphs" in
    Unix.mkdir directory 0o700;
    let directory = Filename.concat directory "My Notes - graph" in
    Unix.mkdir directory 0o700;
    let active = Filename.concat directory "graph.sqlite" in
    let checkpoint = Filename.concat directory "sync.checkpoint" in
    Graph_sqlite.prepare_staging active;
    ignore (Datascript.store (Graph_bootstrap.install_canonical_entities
      (Datascript.parse_tx_data_string Graph_bootstrap_data.transaction_edn
       |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active)));
    (match Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create "graph" "1" 7) with
     | Ok () -> () | Error message -> fail message);
    let call action fields = Mobile_session.call host (Yojson.Basic.to_string (`Assoc [
      "apiVersion", `Int 1; "method", `String "dispatch";
      "params", `Assoc ["action", `String action;
        "payload", `String (Yojson.Basic.to_string (`Assoc fields))]])) |> Yojson.Basic.from_string in
    let ok result = check_eq ~msg:"RPC succeeds" (Yojson.Basic.Util.member "ok" result) (`Bool true) in
    ok (call "configure" ["graphId", `String "graph"; "baseUrl", `String "https://example.com"; "token", `String "test"]);
    ok (call "openGraph" ["graphId", `String "graph"; "activePath", `String active;
      "checkpointPath", `String checkpoint; "isEncrypted", `Bool false]);
    let source = Filename.concat root "photo.png" in
    ignore (Asset_files.write_file source "local-image");
    ok (call "addAsset" ["uuid", `String "00000000-0000-4000-8000-000000000201"; "title", `String "Photo";
      "assetType", `String "png"; "assetSize", `Int 11; "assetChecksum", `String "checksum";
      "localPath", `String source]);
    check_eq ~msg:"imported files belong to the graph"
      (Asset_files.read_file (Filename.concat directory "Assets/00000000-0000-4000-8000-000000000201-photo.png")) (Ok "local-image");
    let second_source_dir = Filename.concat root "second" in
    Unix.mkdir second_source_dir 0o700;
    let second_source = Filename.concat second_source_dir "photo.png" in
    ignore (Asset_files.write_file second_source "second-image");
    ok (call "addAsset" ["uuid", `String "00000000-0000-4000-8000-000000000202"; "title", `String "Photo";
      "assetType", `String "png"; "assetSize", `Int 12; "assetChecksum", `String "checksum2";
      "localPath", `String second_source]);
    check_eq (Asset_files.read_file (Filename.concat directory "Assets/00000000-0000-4000-8000-000000000202-photo.png")) (Ok "second-image");
    check_eq ~msg:"same filenames never overwrite an existing attachment"
      (Asset_files.read_file (Filename.concat directory "Assets/00000000-0000-4000-8000-000000000201-photo.png")) (Ok "local-image");
    List.iter (fun (uuid, expected_index) ->
      let gallery = Rpc_session.dispatch !(host.Mobile_session.session) "cachedImageGallery" (Some uuid)
        |> Yojson.Basic.from_string in
      check_eq ~msg:(Yojson.Basic.to_string gallery)
        (Yojson.Basic.Util.member "ok" gallery) (`Bool true);
      let result = Yojson.Basic.Util.member "result" gallery in
      check_eq ~msg:"gallery includes both locally imported siblings"
        (result |> Yojson.Basic.Util.member "paths")
        (`List [ `String (Filename.concat directory "Assets/00000000-0000-4000-8000-000000000201-photo.png");
                 `String (Filename.concat directory "Assets/00000000-0000-4000-8000-000000000202-photo.png") ]);
      check_eq ~msg:"gallery opens the selected sibling"
        (result |> Yojson.Basic.Util.member "selectedIndex") (`Int expected_index))
      ["00000000-0000-4000-8000-000000000201", 0; "00000000-0000-4000-8000-000000000202", 1];
    let missing = call "addAsset" ["uuid", `String "missing"; "title", `String "Missing";
      "assetType", `String "png"; "assetSize", `Int 0; "assetChecksum", `String "checksum";
      "localPath", `String (Filename.concat root "missing.png")] in
    check_eq ~msg:"missing files are rejected before staging" (Yojson.Basic.Util.member "ok" missing) (`Bool false);
    let prepare uuid = call "prepareAssetDownload" ["uuid", `String uuid; "assetType", `String "png"] in
    let pending = prepare "remote-photo" in
    ok pending;
    check (Yojson.Basic.Util.member "request" (Yojson.Basic.Util.member "result" pending) <> `Null);
    ok (call "cacheDownloadedAsset" ["uuid", `String "remote-photo"; "assetType", `String "png"; "path", `String source]);
    let cached = prepare "remote-photo" in
    ok cached;
    check_eq ~msg:"remote cache belongs to the graph"
      (cached |> Yojson.Basic.Util.member "result" |> Yojson.Basic.Util.member "localPath")
      (`String (Filename.concat directory "Assets/remote-photo.png"));
    check_eq (Asset_files.read_file (Filename.concat directory "Assets/remote-photo.png")) (Ok "local-image");
    let legacy = Filename.concat root "Assets" in
    Unix.mkdir legacy 0o700;
    ignore (Asset_files.write_file (Filename.concat legacy "legacy.png") "old-image");
    let graph = host.Mobile_session.database.Mobile_database.graph in
    check_eq ~msg:"projection lookup reads the legacy image in place"
      (Mobile_graph.resolve_asset_path ~migrate:false graph "Assets/legacy.png")
      (Filename.concat legacy "legacy.png");
    check ~msg:"projection lookup does not migrate file contents"
      (not (Sys.file_exists (Filename.concat directory "Assets/legacy.png")));
    check_eq ~msg:"old upload references migrate to this graph"
      (Mobile_graph.resolve_asset_path graph "Assets/legacy.png")
      (Filename.concat directory "Assets/legacy.png");
    check_eq (Asset_files.read_file (Filename.concat directory "Assets/legacy.png")) (Ok "old-image");
    let legacy_graph = Filename.concat legacy "graph" in
    Unix.mkdir legacy_graph 0o700;
    ignore (Asset_files.write_file (Filename.concat legacy_graph "old-cache.png") "cached-image");
    let cached = prepare "old-cache" in
    ok cached;
    check_eq (cached |> Yojson.Basic.Util.member "result" |> Yojson.Basic.Util.member "localPath")
      (`String (Filename.concat directory "Assets/old-cache.png"));
    check_eq (Asset_files.read_file (Filename.concat directory "Assets/old-cache.png")) (Ok "cached-image");
    let neighbor = Filename.concat root "graphs/Other - other" in
    Unix.mkdir neighbor 0o700;
    check_eq ~msg:"another graph cannot read a cached attachment"
      (Asset_files.resolve_path (Some (Filename.concat neighbor "sync.checkpoint")) "Assets/remote-photo.png")
      (Filename.concat neighbor "Assets/remote-photo.png"))

let with_favorite_graphs f =
  with_host (fun host dir ->
    let catalog_path = Filename.concat dir "catalog.sqlite" in
    let saved = Sqlite.open_session catalog_path in
    Sqlite.store_string saved "logseq/graph-catalog/v1"
      {|{"graphs":[{"graph-id":"graph-a","graph-name":"A","graph-e2ee?":false,"graph-ready-for-use?":true},{"graph-id":"graph-b","graph-name":"B","graph-e2ee?":false,"graph-ready-for-use?":true}]}|};
    Sqlite.close saved;
    ignore (Mobile_session.call host (open_request catalog_path));
    let call action fields =
      let request = Yojson.Basic.to_string (`Assoc ["apiVersion", `Int 1; "method", `String "dispatch";
        "params", `Assoc ["action", `String action; "payload", `String (Yojson.Basic.to_string (`Assoc fields))]]) in
      let response = Mobile_session.call host request |> Yojson.Basic.from_string in
      check_eq ~msg:(action ^ " succeeds") (Yojson.Basic.Util.member "ok" response) (`Bool true);
      Yojson.Basic.Util.member "result" response in
    ignore (call "configure" ["baseUrl", `String "https://example.com"; "token", `String ""; "graphId", `String "graph-a"]);
    let fields id = ["graphId", `String id;
      "activePath", `String (Filename.concat dir (id ^ ".sqlite"));
      "checkpointPath", `String (Filename.concat dir (id ^ ".checkpoint"))] in
    let database id storage =
      let module Ds = Datascript in
      Ds.db_with [
        Ds.Add (Ds.Entity_id 1, "block/uuid", Ds.Uuid (id ^ "-favorites"));
        Ds.Add (Ds.Entity_id 1, "block/name", Ds.String "$$$favorites");
        Ds.Add (Ds.Entity_id 2, "block/uuid", Ds.Uuid (id ^ "-page"));
        Ds.Add (Ds.Entity_id 2, "block/name", Ds.String id);
        Ds.Add (Ds.Entity_id 2, "block/title", Ds.String ("Favorite " ^ id));
        Ds.Add (Ds.Entity_id 3, "block/uuid", Ds.Uuid (id ^ "-link"));
        Ds.Add (Ds.Entity_id 3, "block/page", Ds.Ref 1);
        Ds.Add (Ds.Entity_id 3, "block/parent", Ds.Ref 1);
        Ds.Add (Ds.Entity_id 3, "block/link", Ds.Ref 2);
        Ds.Add (Ds.Entity_id 3, "block/order", Ds.String "a0")
      ] (Ds.empty_db ~schema:Graph_bootstrap.native_schema ~storage ()) in
    let cache id =
      let path = Filename.concat dir (id ^ ".sqlite") in
      Graph_sqlite.prepare_staging path;
      ignore (Datascript.store (database id (Graph_store.storage path)));
      match Sync_checkpoint.save_checkpoint_atomic (Filename.concat dir (id ^ ".checkpoint"))
        (Sync_checkpoint.create id "1" 12) with Ok () -> () | Error message -> fail message in
    let download id =
      let rows = Mobile_graph_test.expect_ok (Graph_bootstrap.snapshot_rows
        (database id (Datascript.memory_storage ()))) in
      let path = Filename.concat dir (id ^ ".snapshot") in
      let output = open_out_bin path in
      Fun.protect ~finally:(fun () -> close_out output)
        (fun () -> output_string output (Graph_bootstrap.frame_rows rows));
      ["downloadPath", `String path; "metadataBody", `String (Yojson.Basic.to_string (`Assoc [
        "ok", `Bool true; "url", `String "snapshot"; "t", `Int 12;
        "schema-version", `String "1"; "row-count", `Int (List.length rows)]))] in
    f host call fields cache download)

let shortcut_captures_without_an_open_graph () =
  with_favorite_graphs (fun host call fields _ _ ->
    let module Ds = Datascript in
    let graph = host.Mobile_session.database.Mobile_database.graph in
    check_eq !(graph.current) None;
    let graph_fields = fields "graph-b" in
    let path name = List.assoc name graph_fields |> Yojson.Basic.Util.to_string in
    let active = path "activePath" in
    Graph_sqlite.prepare_staging active;
    ignore (Ds.store (Graph_bootstrap.install_canonical_entities
      (Ds.parse_tx_data_string Graph_bootstrap_data.transaction_edn
       |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active)));
    (match Sync_checkpoint.save_checkpoint_atomic (path "checkpointPath")
       (Sync_checkpoint.create "graph-b" "1" 12) with
     | Ok () -> () | Error message -> fail message);
    let uuid = "00000000-0000-4000-8000-000000000311" in
    let alice = "00000000-0000-4000-8000-000000000001" in
    let token = "header.eyJzdWIiOiAiMDAwMDAwMDAtMDAwMC00MDAwLTgwMDAtMDAwMDAwMDAwMDAxIiwgImNvZ25pdG86dXNlcm5hbWUiOiAiQWxpY2UiLCAiZW1haWwiOiAiYWxpY2VAZXhhbXBsZS5jb20ifQ.signature" in
    ignore (call "captureLocalShortcutText" (graph_fields @ [
      "catalogPath", `String (Filename.concat (Filename.dirname active) "catalog.sqlite");
      "baseUrl", `String "https://example.com";
      "token", `String token;
      "uuid", `String uuid;
      "text", `String "Captured from Shortcuts";
    ]));
    check_eq ~msg:"capture leaves the app graph closed" !(graph.current) None;
    ignore (call "configure" ["graphId", `String "graph-b"; "baseUrl", `String "https://example.com";
      "token", `String ""]);
    ignore (call "openGraph" graph_fields);
    let db = Option.get (Mobile_graph.projected_db graph) in
    let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid uuid)) in
    let block = Option.get (Graph_read.block (fun value -> Ok value) db eid) in
    check_eq block.title "Captured from Shortcuts";
    let authors = Graph_read.ref_eids db eid "logseq.property/created-by-ref" in
    check_eq ~msg:"capture retains its author after reopening without a token"
      (List.map (fun author -> Graph_read.value db author "block/uuid") authors)
      [Some (Ds.Uuid alice)])

let favorite_ids response =
  let open Yojson.Basic.Util in
  response |> member "favorites" |> to_list |> List.map (fun page -> page |> member "uuid" |> to_string)

let first_cached_graph_bootstrap_loads_favorites () =
  with_favorite_graphs (fun _ call fields cache _ ->
    cache "graph-a";
    let first = call "bootstrapGraph" (fields "graph-a") in
    check_eq (Yojson.Basic.Util.member "kind" (Yojson.Basic.Util.member "graphBootstrap" first)) (`String "ready");
    check_eq ~msg:"the first cached graph response contains favorites"
      (favorite_ids first) ["graph-a-page"];
    check_eq ~msg:"reusing the active graph retains favorites"
      (favorite_ids (call "bootstrapGraph" (fields "graph-a"))) ["graph-a-page"])

let first_download_import_loads_favorites () =
  with_favorite_graphs (fun _ call fields _ download ->
    let plan = call "bootstrapGraph" (fields "graph-a") in
    check_eq (Yojson.Basic.Util.member "kind" (Yojson.Basic.Util.member "graphBootstrap" plan)) (`String "download");
    check_eq ~msg:"a pending download has no stale favorites" (favorite_ids plan) [];
    let imported = call "importSnapshot" (fields "graph-a" @ download "graph-a") in
    check_eq ~msg:"the first imported graph response contains favorites"
      (favorite_ids imported) ["graph-a-page"])

let local_graph_removal_allows_redownload_in_the_same_session () =
  with_favorite_graphs (fun host call fields cache download ->
    let module U = Yojson.Basic.Util in
    ignore (call "configure" ["baseUrl", `String "https://example.com";
      "token", `String "local-test-token"; "graphId", `String "graph-a"]);
    cache "graph-a";
    let original = fields "graph-a" in
    let directory = Filename.concat (Filename.dirname (U.to_string (List.assoc "activePath" original))) "local-graph-a" in
    Unix.mkdir directory 0o700;
    let fields = List.map (fun (key, value) -> match key, value with
      | ("activePath" | "checkpointPath"), `String path ->
        let destination = Filename.concat directory (Filename.basename path) in
        Sys.rename path destination;
        key, `String destination
      | _ -> key, value) original in
    ignore (call "openGraph" fields);
    ignore (call "closeGraph" ["graphId", `String "graph-a"]);
    remove_tree directory;
    let selected = Rpc_test.dispatch_json !(host.Mobile_session.session) "selectGraph" "graph-a" in
    check_eq ~msg:"selecting the remote graph must not read deleted local storage"
      (U.member "ok" selected) (`Bool true);
    let plan = call "bootstrapGraph" fields |> U.member "graphBootstrap" in
    check_eq (U.member "kind" plan) (`String "download");
    check_eq ~msg:"the catalog survives removal of a local graph"
      (List.length (U.to_list (U.member "graphs" (U.member "result" selected)))) 2;
    let config = Option.get (Session_types.state !(host.Mobile_session.session)).config in
    check_eq ~msg:"authentication and API configuration survive local removal"
      (config.base_url, config.token) ("https://example.com", "local-test-token");
    Unix.mkdir directory 0o700;
    let restored = call "importSnapshot" (fields @ download "graph-a") in
    check_eq ~msg:"the same session can restore and read the remote graph"
      (favorite_ids restored) ["graph-a-page"])

let cold_launch_defers_sidebar_but_switching_graphs_loads_it () =
  with_favorite_graphs (fun host call fields cache _ ->
    cache "graph-a"; cache "graph-b";
    check_eq ~msg:"cold launch keeps sidebar reads off the critical path"
      (favorite_ids (call "openGraph" (fields "graph-a"))) [];
    let session = !(host.Mobile_session.session) in
    ignore (Rpc_test.dispatch_json session "selectGraph" "graph-b");
    check_eq ~msg:"switching away from a deferred launch loads the new graph favorites"
      (favorite_ids (call "bootstrapGraph" (fields "graph-b"))) ["graph-b-page"];
    ignore (Rpc_test.dispatch_json session "selectGraph" "graph-a");
    check_eq ~msg:"switching back replaces favorites with the selected graph"
      (favorite_ids (call "bootstrapGraph" (fields "graph-a"))) ["graph-a-page"])

let recent_pages_follow_navigation_and_survive_offline_restart () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module Ds = Datascript in
    let module U = Yojson.Basic.Util in
    let page index = "recent-page-" ^ string_of_int index in
    let path id = List.assoc "activePath" (fields id) |> U.to_string in
    let cap = Graph_read.recent_page_limit in
    let prepare id =
      cache id;
      let db = match Graph_store.restore_db (path id) with
        | Ok db -> db | Error message -> fail message in
      let pages = List.init (2 * cap) (fun index ->
        let eid = Ds.Entity_id (10 + index) in
        [ Ds.Add (eid, "block/uuid", Ds.Uuid (page index));
          Ds.Add (eid, "block/name", Ds.String (page index));
          Ds.Add (eid, "block/title", Ds.String (page index));
          Ds.Add (eid, "block/updated-at", Ds.Int64 (Int64.of_int index)) ]) in
      ignore (Ds.store (Ds.db_with (List.flatten pages) db)) in
    let recent result = result |> U.member "recentPages" |> U.to_list
      |> List.map (fun value -> U.member "uuid" value |> U.to_string) in
    let select_graph id =
      ignore (call "configure" ["graphId", `String id; "baseUrl", `String "https://example.com";
        "token", `String ""]);
      call "bootstrapGraph" (("allowSnapshotDownload", `Bool false) :: fields id) in
    let open_page kind uuid = recent (call "executeEffect" ["kind", `String kind; "text", `String uuid]) in
    prepare "graph-a";
    prepare "graph-b";
    let initial = recent (select_graph "graph-a") in
    check_eq (List.length initial) cap;
    check (not (List.mem (page 0) initial || List.mem (page 1) initial));
    check_eq ~msg:"opening a page already listed in the edited-page fallback keeps its position"
      (open_page "select-sidebar-page" (List.hd (List.rev initial))) initial;
    let from_link = open_page "open-node" (page 0) in
    check_eq ~msg:"journal links add pages absent from Recent"
      from_link (page 0 :: List.take (cap - 1) initial);
    let from_search = open_page "open-search-result" (page 1) in
    check_eq ~msg:"search adds new pages at the top"
      from_search (page 1 :: List.take (cap - 1) from_link);
    check_eq ~msg:"searching for a listed page retains its position"
      (open_page "open-search-result" (page 0)) from_search;
    check_eq ~msg:"following a link to a listed page retains its position"
      (open_page "open-node" (page 0)) from_search;
    let full_history = List.init cap (fun i -> page (cap - 1 - i)) in
    List.iter (fun uuid -> ignore (open_page "open-node" uuid)) (List.rev full_history);
    check_eq ~msg:"opening a favorite from the sidebar keeps all visited pages"
      (open_page "select-sidebar-page" "graph-a-page") full_history;
    check_eq ~msg:"opening a favorite via a node link keeps all visited pages"
      (open_page "open-node" "graph-a-page") full_history;
    let catalog_path = Filename.concat (Filename.dirname (path "graph-a")) "catalog.sqlite" in
    let restart () = ignore (Mobile_session.call host (open_request catalog_path)) in
    restart ();
    check_eq ~msg:"a favorite leaves the visit order intact after restart"
      (recent (select_graph "graph-a")) full_history;
    check_eq ~msg:"reopening a page from the sidebar after restart keeps its position"
      (open_page "select-sidebar-page" (page 0)) full_history;
    let after_new_page = open_page "open-search-result" (page cap) in
    check_eq ~msg:"adding another page evicts only the oldest entry"
      after_new_page (page cap :: List.take (cap - 1) full_history);
    ignore (Rpc_test.response_result (Rpc_test.dispatch_json !(host.Mobile_session.session) "closeNode" ""));
    check_eq ~msg:"opening a listed page after closing search keeps the new order"
      (open_page "select-sidebar-page" (page 1)) after_new_page;
    check_eq ~msg:"visits are isolated between graphs that share page UUIDs"
      (recent (select_graph "graph-b")) initial;
    restart ();
    check_eq ~msg:"the local catalog retains Recent across a restart without credentials"
      (recent (select_graph "graph-a")) after_new_page)

let collapsed_nodes_survive_navigation_restart_and_graph_switches () =
  with_host (fun host dir ->
    let path = Filename.concat dir "catalog.sqlite" in
    let parent = Rpc_test.synced_block "parent" "Parent" in
    let child = { parent with Cache_model.uuid = "child"; title = "Child";
      parent_id = Some "parent" } in
    let reopen () =
      ignore (Mobile_session.call host (open_request path));
      let catalog = Option.get !(host.Mobile_session.database.Mobile_database.catalog) in
      let options = Mobile_session.host_options host.database host.keyring (Some catalog) in
      Rpc_session.create_session { options with
        graph_blocks = Some (fun () -> Some [parent; child]);
        graph_page_blocks = Some (fun _ -> Some [parent; child]);
        graph_node_destination = Some (fun uuid ->
          Some ({ Cache_model.uuid = uuid; title = "Page" }, false)) }
    in
    let configure session graph =
      Rpc_test.dispatch_json session "configure"
        (Yojson.Basic.to_string (`Assoc ["baseUrl", `String "https://example.com";
          "graphId", `String graph; "token", `String "test"]))
      |> Rpc_test.response_result in
    let collapsed result =
      Rpc_test.member "collapsedBlockIds" (Rpc_test.member "outlinerState" result) in
    let expect result uuids =
      check_eq ~msg:"the graph remembers the user's collapsed nodes" (collapsed result)
        (`List (List.map (fun uuid -> `String uuid) uuids));
      let row_ids = Rpc_test.json_items "outlinerRows" result
        |> List.map (fun row -> Rpc_test.member "uuid" (Rpc_test.member "block" row)) in
      check_eq ~msg:"restored folding controls the visible journal rows" row_ids
        (if uuids = [] then [`String "parent"; `String "child"] else [`String "parent"]) in
    let session = reopen () in
    expect (configure session "graph-a") [];
    ignore (Rpc_test.outliner_block_event session "toggleCollapsed" "parent");
    let opened = Rpc_test.response_result (Rpc_test.dispatch_json session "openNode" {|{"uuid":"page"}|}) in
    expect opened ["parent"];
    check_eq ~msg:"opening the journal page keeps folded children hidden"
      (Rpc_test.node_row_ids opened) ["parent"];
    ignore (Rpc_test.outliner_block_event session "toggleCollapsed" "parent");
    expect (Rpc_test.response_result (Rpc_test.dispatch_json session "closeNode" "")) [];
    ignore (Rpc_test.outliner_block_event session "toggleCollapsed" "parent");
    expect (Rpc_test.response_result (Rpc_test.dispatch_json session "clearSelectedPage" "")) ["parent"];
    let session = reopen () in
    expect (configure session "graph-a") ["parent"];
    expect (configure session "graph-b") [];
    expect (configure session "graph-a") ["parent"];
    ignore (Rpc_test.outliner_block_event session "toggleCollapsed" "parent");
    let session = reopen () in
    expect (configure session "graph-a") [])

let offline_edits_survive_logout_restart_and_sync_with_new_credentials () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module J = Yojson.Basic in
    let module U = Yojson.Basic.Util in
    let module Ops = Pending_ops in
    cache "graph-a";
    let configure token = call "configure" ["baseUrl", `String "https://example.com";
      "graphId", `String "graph-a"; "token", `String token] in
    ignore (configure "old-account-token");
    ignore (call "bootstrapGraph" (fields "graph-a"));
    let graph = host.Mobile_session.database.Mobile_database.graph in
    let stage id intent =
      match Mobile_graph.stage graph { Ops.operation_id = id;
        base_t = Option.get (Mobile_graph.sync_cursor graph); state = Ops.Queued; intent } with
      | Ok () -> () | Error message -> fail message in
    let session () = !(host.Mobile_session.session) in
    let begin_sync () = Rpc_test.dispatch_json (session ()) "beginPendingSync" "" in
    let uuid = "00000000-0000-4000-8000-000000000041" in
    stage "before-logout" (Ops.Create_page {uuid; title = "Created before logout"; created_at = 7});
    let old_request = Rpc_test.required_pending (Rpc_test.response_result (begin_sync ())) in
    let signed_out = configure "" in
    check_eq ~msg:"logout keeps the open local graph" (U.member "selectedGraphId" signed_out) (`String "graph-a");
    check_eq ~msg:"the old token cannot continue an in-flight request"
      (U.member "pendingSyncRequest" signed_out) `Null;
    ignore (Rpc_test.pending_completion (session ()) old_request (`Int 200) (`String "{}") `Null);
    stage "while-offline" (Ops.Save_title {uuid;
      expected_title = "Created before logout"; title = "Edited while logged out"});
    check_eq ~msg:"logged-out editing never initiates a network request"
      (Rpc_test.pending_request (begin_sync ())) None;
    let directory = List.assoc "activePath" (fields "graph-a") |> U.to_string |> Filename.dirname in
    ignore (Mobile_session.call host (open_request (Filename.concat directory "catalog.sqlite")));
    ignore (configure "");
    ignore (call "bootstrapGraph" (("allowSnapshotDownload", `Bool false) :: fields "graph-a"));
    let pending_ids () = List.map (fun (op : Ops.pending_operation) -> op.operation_id)
      (Mobile_graph.pending_operations graph) in
    List.iter (fun id -> check ~msg:"both pre-logout and offline edits survive a process restart"
      (List.mem id (pending_ids ()))) ["before-logout"; "while-offline"];
    ignore (configure "new-account-token");
    let rec accept_pending attempts =
      check ~msg:"pending operations finish within a bounded number of batches" (attempts > 0);
      match Rpc_test.pending_request (begin_sync ()) with
      | None -> ()
      | Some request ->
        check_eq ~msg:"resumed uploads use the freshly signed-in credentials"
          (U.member "token" request) (`String "new-account-token");
        let txs = U.member "bodyObject" request |> U.member "txs" |> U.to_list in
        let before = Option.get (Mobile_graph.sync_cursor graph) in
        let accepted = List.mapi (fun index tx -> `Assoc ["t", `Int (before + index + 1);
          "tx-id", U.member "tx-id" tx; "tx", U.member "tx" tx]) txs in
        let body = J.to_string (`Assoc ["type", `String "tx/batch/ok"; "graphId", `String "graph-a";
          "t-before", `Int before; "t", `Int (before + List.length txs); "txs", `List accepted]) in
        let completion = Rpc_test.dispatch_json (session ()) "completePendingSync"
          (J.to_string (`Assoc ["id", U.member "id" request; "status", `Int 200;
            "body", `String body; "error", `Null])) in
        check_eq ~msg:("server acceptance succeeds: " ^ J.to_string completion)
          (U.member "ok" completion) (`Bool true);
        accept_pending (attempts - 1) in
    accept_pending 10;
    check_eq ~msg:"server acknowledgements drain the durable local edits" (pending_ids ()) [];
    let db = Graph_runtime.db (Option.get !(graph.Mobile_graph.current)).read_runtime in
    let title uuid = match Datascript.entity db (Datascript.Lookup_ref ("block/uuid", Datascript.Uuid uuid)) with
      | Some entity -> Datascript.Entity.entity_attr_raw entity "block/title"
      | None -> None in
    check_eq ~msg:"the pre-logout creation is in the confirmed graph"
      (Option.is_some (title uuid)) true;
    check_eq ~msg:"the offline edit is in the confirmed graph"
      (title uuid) (Some (Datascript.One_value (Datascript.String "Edited while logged out")));
    ignore (Mobile_session.call host (open_request (Filename.concat directory "catalog.sqlite")));
    ignore (configure "new-account-token");
    ignore (call "bootstrapGraph" (fields "graph-a"));
    check_eq ~msg:"accepted edits are not uploaded again after another restart" (pending_ids ()) [])

let server_rejections_survive_restart_and_remain_scoped_to_the_graph () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module J = Yojson.Basic in
    let module U = Yojson.Basic.Util in
    cache "graph-a"; cache "graph-b";
    ignore (call "configure" ["baseUrl", `String "https://example.com"; "token", `String "access"; "graphId", `String "graph-a"]);
    ignore (call "bootstrapGraph" (fields "graph-a"));
    let graph = host.Mobile_session.database.Mobile_database.graph in
    let operation = { Pending_ops.operation_id = "rejected-create"; base_t = 12; state = Pending_ops.Queued;
      intent = Pending_ops.Create_page { uuid = "00000000-0000-4000-8000-000000000020";
        title = "Created page"; created_at = 7 } } in
    (match Mobile_graph.stage graph operation with Ok () -> () | Error message -> fail message);
    let dispatch action payload = Rpc_test.dispatch_json !(host.Mobile_session.session) action payload |> Rpc_test.response_result in
    let request () = Rpc_test.required_pending (dispatch "beginPendingSync" "") in
    let first = request () in
    let failed = Rpc_test.pending_completion !(host.Mobile_session.session) first (`Int 403)
      (`String {|{"error":"permission denied 中文 😀"}|}) `Null in
    check ~msg:"the original rejection is returned" (U.member "pendingSyncError" failed <> `Null);
    let directory = Filename.dirname (List.assoc "activePath" (fields "graph-a") |> U.to_string) in
    let reopen id =
      ignore (Mobile_session.call host (open_request (Filename.concat directory "catalog.sqlite")));
      ignore (call "configure" ["baseUrl", `String "https://example.com"; "token", `String "access"; "graphId", `String id]);
      call "bootstrapGraph" (fields id) in
    let restored = reopen "graph-a" in
    check ~msg:"reopening cannot erase a pending server rejection"
      (match U.member "pendingSyncError" restored with `String message -> String.length message > 0 | _ -> false);
    check_eq ~msg:"another graph never inherits the previous graph's error"
      (U.member "pendingSyncError" (reopen "graph-b")) `Null;
    let restored = reopen "graph-a" in
    check ~msg:"returning to the failed graph restores its rejection" (U.member "pendingSyncError" restored <> `Null);
    let retry = request () in
    let tx = U.member "bodyObject" retry |> U.member "txs" |> U.to_list |> List.hd in
    let body = J.to_string (`Assoc ["type", `String "tx/batch/ok"; "t-before", `Int 12; "t", `Int 13;
      "txs", `List [`Assoc ["t", `Int 13; "tx-id", U.member "tx-id" tx; "tx", U.member "tx" tx]]]) in
    let accepted = Rpc_test.pending_completion !(host.Mobile_session.session) retry (`Int 200) (`String body) `Null in
    check_eq ~msg:"acceptance resolves that operation's persisted error" (U.member "pendingSyncError" accepted) `Null;
    check_eq ~msg:"resolved rejections stay resolved after restart" (U.member "pendingSyncError" (reopen "graph-a")) `Null)

let sync_errors_follow_their_operations_through_other_acceptances_and_lost_replies () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module J = Yojson.Basic in
    let module U = Yojson.Basic.Util in
    cache "graph-a";
    ignore (call "configure" ["baseUrl", `String "https://example.com"; "token", `String "access"; "graphId", `String "graph-a"]);
    ignore (call "bootstrapGraph" (fields "graph-a"));
    let graph = host.Mobile_session.database.Mobile_database.graph in
    let session = !(host.Mobile_session.session) in
    let request () = Rpc_test.required_pending (Rpc_test.response_result (Rpc_test.dispatch_json session "beginPendingSync" "")) in
    let stage id uuid =
      let operation = { Pending_ops.operation_id = id; base_t = Option.get (Mobile_graph.sync_cursor graph);
        state = Pending_ops.Queued; intent = Pending_ops.Create_page { uuid; title = id; created_at = 7 } } in
      match Mobile_graph.stage graph operation with Ok () -> () | Error message -> fail message in
    let acknowledgement request =
      let txs = U.member "bodyObject" request |> U.member "txs" |> U.to_list in
      let before = Option.get (Mobile_graph.sync_cursor graph) in
      J.to_string (`Assoc ["type", `String "tx/batch/ok"; "graphId", `String "graph-a";
        "t-before", `Int before; "t", `Int (before + List.length txs);
        "txs", `List (List.mapi (fun index tx -> `Assoc ["t", `Int (before + index + 1);
          "tx-id", U.member "tx-id" tx; "tx", U.member "tx" tx]) txs)]) in
    let has text result = match U.member "pendingSyncError" result with
      | `String message -> (try ignore (Str.search_forward (Str.regexp_string text) message 0); true with Not_found -> false)
      | _ -> false in
    stage "rejected-first" "00000000-0000-4000-8000-000000000030";
    ignore (Rpc_test.pending_completion session (request ()) (`Int 200)
      (`String {|{"type":"tx/reject","reason":"validation failed","error-detail":"First operation remains rejected"}|}) `Null);
    stage "accepted-second" "00000000-0000-4000-8000-000000000031";
    let second = request () in
    let accepted = Rpc_test.pending_completion session second (`Int 200) (`String (acknowledgement second)) `Null in
    check ~msg:"an unrelated success never hides an unresolved rejection" (has "First operation remains rejected" accepted);
    stage "lost-reply" "00000000-0000-4000-8000-000000000032";
    let third = request () in
    let body = acknowledgement third in
    let failed = Rpc_test.pending_completion session third (`Int 503) (`String "Temporary gateway failure") `Null in
    check ~msg:"an interrupted request reports its own failure" (has "Temporary gateway failure" failed);
    let echoed = Rpc_test.dispatch_json session "applySyncEvent" body |> Rpc_test.response_result in
    check ~msg:"a confirmed server echo resolves the lost reply's error" (not (has "Temporary gateway failure" echoed));
    check ~msg:"server confirmation preserves other unresolved failures" (has "First operation remains rejected" echoed);
    let late_failure = Rpc_test.pending_completion session third (`Int 503) (`String "Late failed HTTP reply") `Null in
    check ~msg:"a late HTTP failure cannot recreate an already confirmed operation's error" (not (has "Late failed HTTP reply" late_failure));
    ignore (Rpc_test.pending_completion session third (`Int 200) (`String body) `Null))

let existing_graph_icons_reach_favorites_headers_and_hydrated_nodes () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module Ds = Datascript in
    let module U = Yojson.Basic.Util in
    cache "graph-a";
    let path = List.assoc "activePath" (fields "graph-a") |> U.to_string in
    let db = match Graph_store.restore_db path with Ok db -> db | Error message -> fail message in
    let icon kind id color = Ds.Map [Ds.Keyword "type", Ds.Keyword kind;
      Ds.Keyword "id", Ds.String id; Ds.Keyword "color", Ds.String color] in
    let db = Ds.db_with [
      Ds.Add (Ds.Entity_id 2, "logseq.property/icon", icon "tabler-icon" "Rocket" "#fb434c");
      Ds.Add (Ds.Entity_id 4, "block/uuid", Ds.Uuid "icon-block");
      Ds.Add (Ds.Entity_id 4, "block/title", Ds.String "Colored node");
      Ds.Add (Ds.Entity_id 4, "block/page", Ds.Ref 2);
      Ds.Add (Ds.Entity_id 4, "block/parent", Ds.Ref 2);
      Ds.Add (Ds.Entity_id 4, "block/order", Ds.String "a0");
      Ds.Add (Ds.Entity_id 4, "logseq.property/icon", icon "emoji" "wave" "#00b55b");
      Ds.Add (Ds.Entity_id 4, "block/tags", Ds.Ref 5);
      Ds.Add (Ds.Entity_id 5, "block/uuid", Ds.Uuid "icon-tag");
      Ds.Add (Ds.Entity_id 5, "block/title", Ds.String "Colored tag");
      Ds.Add (Ds.Entity_id 5, "logseq.property/icon", icon "tabler-icon" "HeartFilled" "#5e69d2")
    ] db in
    ignore (Ds.store db);
    let ready = call "bootstrapGraph" (fields "graph-a") in
    let expect result uuid id color =
      let icons = result |> U.member "nodeIcons" in
      check ~msg:"graph metadata includes existing node icons" (icons <> `Null);
      let descriptor = U.member uuid icons in
      check_eq ~msg:(uuid ^ " keeps its existing icon") (U.member "id" descriptor) (`String id);
      check_eq ~msg:(uuid ^ " keeps its existing color") (U.member "color" descriptor) (`String color) in
    expect ready "graph-a-page" "Rocket" "#fb434c";
    let opened = call "openNode" ["uuid", `String "graph-a-page"] in
    expect opened "graph-a-page" "Rocket" "#fb434c";
    expect opened "icon-block" "wave" "#00b55b";
    ignore (Rpc_session.select_page !(host.Mobile_session.session) (Some "graph-a-page"));
    let editing = call "outlinerEvent" ["type", `String "tapBlock"; "uuid", `String "icon-block"] in
    check_eq ~msg:"editing uses a partial outliner response" (U.member "isOutlinerPatch" editing) (`Bool true);
    let patch_fields = match editing with `Assoc fields -> fields | _ -> fail "Expected an outliner patch" in
    check_eq ~msg:"partial outliner responses contain one icon projection"
      (List.length (List.filter (fun (key, _) -> key = "nodeIcons") patch_fields)) 1;
    expect editing "icon-block" "wave" "#00b55b";
    (* A fresh immutable read verifies the same precedence used on reopening. *)
    let db = Ds.db_with [Ds.Retract (Ds.Entity_id 4, "logseq.property/icon", Some (icon "emoji" "wave" "#00b55b"))] db in
    check_eq ~msg:"the fixture removes only the explicit node icon"
      (Graph_read.value db 4 "logseq.property/icon") None;
    ignore (Ds.store db);
    ignore (Mobile_session.call host (open_request (Filename.concat (Filename.dirname path) "catalog.sqlite")));
    ignore (call "configure" ["graphId", `String "graph-a"; "baseUrl", `String "https://example.com"; "token", `String ""]);
    ignore (call "bootstrapGraph" (fields "graph-a"));
    let inherited = call "openNode" ["uuid", `String "graph-a-page"] in
    expect inherited "icon-block" "HeartFilled" "#5e69d2")

let transcription_survives_navigation_and_deduplicates_outside_the_projection () =
  with_favorite_graphs (fun host call fields cache _ ->
    let module Ds = Datascript in
    let module U = Yojson.Basic.Util in
    cache "graph-a";
    let path = List.assoc "activePath" (fields "graph-a") |> U.to_string in
    let db = match Graph_store.restore_db path with Ok db -> db | Error message -> fail message in
    let db = Ds.db_with [
      Ds.Add (Ds.Entity_id 4, "block/uuid", Ds.Uuid "recording");
      Ds.Add (Ds.Entity_id 4, "block/title", Ds.String "recording.m4a");
      Ds.Add (Ds.Entity_id 4, "block/page", Ds.Ref 2);
      Ds.Add (Ds.Entity_id 4, "block/parent", Ds.Ref 2);
      Ds.Add (Ds.Entity_id 4, "block/order", Ds.String "a0");
      Ds.Add (Ds.Entity_id 4, "logseq.property.asset/type", Ds.String "m4a");
      Ds.Add (Ds.Entity_id 5, "block/uuid", Ds.Uuid "previous-transcript");
      Ds.Add (Ds.Entity_id 5, "block/title", Ds.String "Previous transcript");
      Ds.Add (Ds.Entity_id 5, "block/page", Ds.Ref 2);
      Ds.Add (Ds.Entity_id 5, "block/parent", Ds.Ref 4);
      Ds.Add (Ds.Entity_id 5, "block/order", Ds.String "a0");
      Ds.Add (Ds.Entity_id 6, "block/uuid", Ds.Uuid "other-page");
      Ds.Add (Ds.Entity_id 6, "block/title", Ds.String "Another page");
      Ds.Add (Ds.Entity_id 6, "block/name", Ds.String "another page")
    ] db in
    ignore (Ds.store db);
    ignore (call "bootstrapGraph" (fields "graph-a"));
    let session = !(host.Mobile_session.session) in
    let graph = host.Mobile_session.database.Mobile_database.graph in
    let children () = Option.get (Mobile_graph.blocks_for_page graph "graph-a-page")
      |> List.filter (fun (block : Cache_model.block) -> block.parent_id = Some "recording") in
    let complete parent text = Rpc_test.dispatch_json session "completeAssetTranscription"
      (Yojson.Basic.to_string (`Assoc ["parentId", `String parent; "text", `String text])) in
    List.iteri (fun index navigate ->
      navigate ();
      check ~msg:"the recording is outside the active projection"
        (not (List.exists (fun (block : Cache_model.block) -> block.uuid = "recording")
          (Rpc_session.outliner_context session).Outliner_state.blocks));
      let text = "Transcription " ^ string_of_int index ^ " 中文 😀" in
      let response = complete "recording" ("  " ^ text ^ "  ") in
      check_eq ~msg:"a transcription can complete after leaving its page" (U.member "ok" response) (`Bool true);
      check_eq ~msg:"the new transcript keeps its original parent and page"
        (List.filter (fun (block : Cache_model.block) -> block.title = text && block.page_id = "graph-a-page") (children ()) |> List.length) 1;
      let count = List.length (children ()) in
      ignore (complete "recording" text);
      check_eq ~msg:"a repeated offscreen callback never creates a second transcript" (List.length (children ())) count;
      check ~msg:"new transcripts follow the existing children"
        (List.for_all (fun (block : Cache_model.block) -> block.uuid = "previous-transcript" || Option.get block.order > "a0") (children ())))
      [(fun () -> ()); (fun () -> ignore (Rpc_test.dispatch_json session "selectPage" "other-page"))];
    check_eq ~msg:"completing transcription never changes navigation"
      (Option.map (fun (page : Cache_model.entity_summary) -> page.uuid) (Rpc_session.state session).selected_sidebar_page) (Some "other-page");
    let count = List.length (Mobile_graph.pending_operations graph) in
    check_eq ~msg:"a missing parent remains an explicit error" (U.member "ok" (complete "missing-recording" "Missing")) (`Bool false);
    check_eq ~msg:"a missing parent cannot stage an orphan transcript" (List.length (Mobile_graph.pending_operations graph)) count)


let editor_task_status_cycles_in_a_persisted_graph () =
  with_host (fun host directory ->
    let module Ds = Datascript in
    let active = Filename.concat directory "tasks.sqlite" in
    let checkpoint = Filename.concat directory "tasks.checkpoint" in
    let page = "00000000-0000-4000-8000-000000000101" in
    let block = "00000000-0000-4000-8000-000000000102" in
    Graph_sqlite.prepare_staging active;
    let db = Graph_bootstrap.install_canonical_entities
      (Ds.parse_tx_data_string Graph_bootstrap_data.transaction_edn
       |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active) in
    let db = Ds.db_with [
      Ds.Add (Ds.Entity_id 10000, "block/uuid", Ds.Uuid page);
      Ds.Add (Ds.Entity_id 10000, "block/title", Ds.String "Tasks");
      Ds.Add (Ds.Entity_id 10000, "block/name", Ds.String "tasks");
      Ds.Add (Ds.Entity_id 10001, "block/uuid", Ds.Uuid block);
      Ds.Add (Ds.Entity_id 10001, "block/title", Ds.String "Unchanged title 中文 📝");
      Ds.Add (Ds.Entity_id 10001, "block/page", Ds.Ref 10000);
      Ds.Add (Ds.Entity_id 10001, "block/parent", Ds.Ref 10000);
      Ds.Add (Ds.Entity_id 10001, "block/order", Ds.String "a0");
    ] db in
    ignore (Ds.store db);
    (match Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create "tasks" "1" 7) with
     | Ok () -> () | Error message -> fail message);
    let dispatch action fields =
      let session = !(host.Mobile_session.session) in
      let response = Rpc_session.dispatch session action (Some (Yojson.Basic.to_string (`Assoc fields))) in
      let json = Yojson.Basic.from_string response in
      check_eq ~msg:response (Yojson.Basic.Util.member "ok" json) (`Bool true)
    in
    dispatch "configure" ["graphId", `String "tasks"; "baseUrl", `String "https://example.com"; "token", `String ""];
    let open_graph () = dispatch "openGraph" ["graphId", `String "tasks";
      "activePath", `String active; "checkpointPath", `String checkpoint; "isEncrypted", `Bool false] in
    open_graph ();
    dispatch "openNode" ["uuid", `String page; "reveal", `Bool false];
    let event fields = dispatch "outlinerEvent" fields in
    let read () =
      let graph = host.Mobile_session.database.Mobile_database.graph in
      let opened = Option.get !(graph.Mobile_graph.current) in
      Option.get (Graph_read.block (fun value -> Ok value)
        (Graph_runtime.db opened.read_runtime) 10001) in
    event ["type", `String "tapBlock"; "uuid", `String block];
    List.iter (fun expected ->
      event ["type", `String "toolbar"; "action", `String "task"];
      let value = read () in
      check_eq ~msg:"Task changes the persisted graph status" (Option.map (fun (status : Cache_model.status) -> status.title) value.status) expected;
      check_eq value.title "Unchanged title 中文 📝")
      [Some "Todo"; Some "Doing"; Some "Done"; None];
    event ["type", `String "toolbar"; "action", `String "task"];
    open_graph ();
    check_eq ~msg:"Task status survives graph reopen" (Option.map (fun (status : Cache_model.status) -> status.title) (read ()).status) (Some "Todo"))

let configured_task_statuses_survive_snapshots_edits_and_reopen () =
  with_host (fun host directory ->
    let module Ds = Datascript in
    let module U = Yojson.Basic.Util in
    let active = Filename.concat directory "custom-status.sqlite" in
    let checkpoint = Filename.concat directory "custom-status.checkpoint" in
    let page = "00000000-0000-4000-8000-000000000201" in
    let block = "00000000-0000-4000-8000-000000000202" in
    let waiting = "00000000-0000-4000-8000-000000000203" in
    Graph_sqlite.prepare_staging active;
    let db = Graph_bootstrap.install_canonical_entities
      (Ds.parse_tx_data_string Graph_bootstrap_data.transaction_edn
       |> List.map Graph_bootstrap.normalize_scalar_maps) (Graph_store.storage active) in
    let ident name = Option.get (Ds.entid db "db/ident" (Ds.Keyword name)) in
    let property = ident "logseq.property/status" in
    let todo = ident "logseq.property/status.todo" in
    let doing = ident "logseq.property/status.doing" in
    let icon = Ds.Map [Ds.Keyword "type", Ds.String "tabler-icon";
      Ds.Keyword "id", Ds.String "clock"; Ds.Keyword "color", Ds.String "#7c3aed"] in
    let remove_choices = Graph_read.property_choices (fun title -> Ok title) db "logseq.property/status"
      |> List.map (fun (status : Cache_model.status) ->
        let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid status.uuid)) in
        Ds.Retract (Ds.Entity_id eid, "block/closed-value-property", Some (Ds.Ref property))) in
    let db = Ds.db_with (remove_choices @ [
      Ds.Add (Ds.Entity_id todo, "block/title", Ds.String "Next");
      Ds.Add (Ds.Entity_id todo, "block/order", Ds.String "a1");
      Ds.Add (Ds.Entity_id todo, "block/closed-value-property", Ds.Ref property);
      Ds.Add (Ds.Entity_id doing, "block/title", Ds.String "Active");
      Ds.Add (Ds.Entity_id doing, "block/order", Ds.String "a2");
      Ds.Add (Ds.Entity_id doing, "block/closed-value-property", Ds.Ref property);
      Ds.Add (Ds.Entity_id 10002, "block/uuid", Ds.Uuid waiting);
      Ds.Add (Ds.Entity_id 10002, "block/title", Ds.String "Waiting");
      Ds.Add (Ds.Entity_id 10002, "block/order", Ds.String "a0");
      Ds.Add (Ds.Entity_id 10002, "block/closed-value-property", Ds.Ref property);
      Ds.Add (Ds.Entity_id 10002, "logseq.property/icon", icon);
      Ds.Add (Ds.Entity_id 10000, "block/uuid", Ds.Uuid page);
      Ds.Add (Ds.Entity_id 10000, "block/title", Ds.String "Tasks");
      Ds.Add (Ds.Entity_id 10000, "block/name", Ds.String "tasks");
      Ds.Add (Ds.Entity_id 10001, "block/uuid", Ds.Uuid block);
      Ds.Add (Ds.Entity_id 10001, "block/title", Ds.String "Custom status task");
      Ds.Add (Ds.Entity_id 10001, "block/page", Ds.Ref 10000);
      Ds.Add (Ds.Entity_id 10001, "block/parent", Ds.Ref 10000);
      Ds.Add (Ds.Entity_id 10001, "block/order", Ds.String "a0");
      Ds.Add (Ds.Entity_id 10001, "logseq.property/status", Ds.Ref 10002);
    ]) db in
    ignore (Ds.store db);
    (match Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create "custom-status" "1" 7) with
     | Ok () -> () | Error message -> fail message);
    let dispatch action fields =
      let response = Rpc_session.dispatch !(host.Mobile_session.session) action
        (Some (Yojson.Basic.to_string (`Assoc fields))) in
      let json = Yojson.Basic.from_string response in
      check_eq ~msg:response (U.member "ok" json) (`Bool true);
      U.member "result" json in
    ignore (dispatch "configure" ["graphId", `String "custom-status";
      "baseUrl", `String "https://example.com"; "token", `String ""]);
    let open_graph () = dispatch "openGraph" ["graphId", `String "custom-status";
      "activePath", `String active; "checkpointPath", `String checkpoint; "isEncrypted", `Bool false] in
    let assert_choices result expected =
      let choices = U.member "taskStatuses" result |> U.to_list in
      check_eq ~msg:"the graph's configured status order and labels are authoritative"
        (List.map (fun choice -> U.member "title" choice |> U.to_string) choices) expected;
      check_eq ~msg:"custom status color survives projection"
        (U.member "color" (U.member "icon" (List.hd choices))) (`String "#7c3aed") in
    assert_choices (open_graph ()) ["Waiting"; "Next"; "Active"];
    let selected = dispatch "openNode" ["uuid", `String page; "reveal", `Bool false] in
    let route = U.member "nodeRoutes" selected |> U.to_list |> List.hd in
    let selected_status = U.member "blocks" route |> U.to_list |> List.hd |> U.member "status" in
    check_eq ~msg:"a selected custom status preserves its configured icon"
      (U.member "id" (U.member "icon" selected_status)) (`String "clock");
    assert_choices (dispatch "loadSidebar" []) ["Waiting"; "Next"; "Active"];
    ignore (dispatch "outlinerEvent" ["type", `String "setTaskStatus";
      "uuid", `String block; "statusUuid", `String waiting]);
    assert_choices (open_graph ()) ["Waiting"; "Next"; "Active"];
    let opened = Option.get !(host.database.graph.Mobile_graph.current) in
    ignore (Ds.transact_conn opened.conn [
      Ds.Add (Ds.Entity_id 10002, "block/title", Ds.String "On hold")]);
    Graph_runtime.rebase opened.read_runtime 7 [] [waiting];
    assert_choices (dispatch "refresh" []) ["On hold"; "Next"; "Active"])

let cold_launch_favorite_edits_publish_the_sidebar () =
  with_favorite_graphs (fun _ call fields cache _ ->
    cache "graph-a";
    check_eq (favorite_ids (call "openGraph" (fields "graph-a"))) [];
    let favorite value operation_id =
      call "setPageFavorite"
        [ "pageUuid", `String "graph-a-page";
          "favorite", `Bool value;
          "operationId", `String operation_id;
          "now", `Int 100 ]
    in
    ignore (favorite false "cold-unfavorite");
    check_eq ~msg:"a cold-launch favorite edit publishes the current sidebar"
      (favorite_ids (favorite true "cold-favorite")) ["graph-a-page"])

let local_graph_lifecycle_survives_catalog_loss_and_server_refresh () =
  with_host (fun host dir ->
      let module U = Yojson.Basic.Util in
      let catalog_path = Filename.concat dir "logseq.sqlite" in
      let graphs_dir = Filename.concat dir "graphs" in
      Unix.mkdir graphs_dir 0o755;
      let local_id = "625e5ba9-fa25-4385-ad8b-f47d0f844387" in
      let graph_dir = Filename.concat graphs_dir ("Notizen_Privat-" ^ local_id) in
      Unix.mkdir graph_dir 0o755;
      let active = Filename.concat graph_dir "graph.sqlite" in
      let checkpoint = Filename.concat graph_dir "sync.checkpoint" in
      let dispatch host action fields =
        let req =
          Yojson.Basic.to_string
            (`Assoc
               [
                 ("apiVersion", `Int 1);
                 ("method", `String "dispatch");
                 ( "params"
                 , `Assoc
                     [
                       ("action", `String action);
                       ("payload", `String (Yojson.Basic.to_string (`Assoc fields)));
                     ] );
               ])
        in
        let raw = Mobile_session.call host req in
        let parsed = Yojson.Basic.from_string raw in
        check_eq ~msg:("action " ^ action ^ " failed: " ^ raw) (U.member "ok" parsed) (`Bool true);
        U.member "result" parsed
      in
      ignore (Mobile_session.call host (open_request catalog_path));
      ignore
        (dispatch host "configure"
           [ ("baseUrl", `String "https://sync.example"); ("graphId", `String ""); ("token", `String "tok") ]);
      let created =
        dispatch host "createLocalGraph"
          [
            ("graphId", `String local_id);
            ("name", `String "Notizen Privat");
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
          ]
      in
      check_eq (U.member "selectedGraphId" created) (`String local_id);
      check_eq (U.member "selectedGraphOrigin" created) (`String "local");
      (* bootstrapGraph opens the local graph ready and disables sync even with a token. *)
      let boot =
        dispatch host "bootstrapGraph"
          [
            ("graphId", `String local_id);
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
            ("hasAccessToken", `Bool true);
          ]
      in
      let plan = U.member "graphBootstrap" boot in
      check_eq (U.member "kind" plan) (`String "ready");
      check_eq (U.member "syncAllowed" plan) (`Bool false);
      (* Server catalog refresh preserves the local graph alongside remote graphs. *)
      let after_server =
        dispatch host "completeGraphCatalog"
          [
            ("baseUrl", `String "https://sync.example");
            ("token", `String "tok");
            ("status", `Int 200);
            ("body", `String catalog);
            ("error", `String "");
          ]
      in
      let graph_ids result =
        U.member "graphs" result |> U.to_list
        |> List.map (fun g -> U.member "id" g |> U.to_string)
      in
      check_eq (graph_ids after_server) [ local_id; "plain" ];
      (* shortcutGraphs includes both local and remote graphs. *)
      let shortcuts =
        dispatch host "shortcutGraphs" [ ("catalogPath", `String catalog_path) ]
      in
      check_eq
        (shortcuts |> U.to_list |> List.map (fun g -> U.member "id" g |> U.to_string))
        [ local_id; "plain" ];
      (* Simulate catalog loss with an uncataloged synced remote folder alongside the local graph. *)
      let remote_folder_id = "77777777-8888-4999-8aaa-bbbbbbbbbbbb" in
      let remote_folder = Filename.concat graphs_dir ("Cloud-" ^ remote_folder_id) in
      Unix.mkdir remote_folder 0o755;
      let oc = open_out_bin (Filename.concat remote_folder "graph.sqlite") in
      output_string oc "unopened-remote-db";
      close_out oc;
      (match
         Sync_checkpoint.save_checkpoint_atomic
           (Filename.concat remote_folder "sync.checkpoint")
           (Sync_checkpoint.create remote_folder_id Graph_bootstrap.schema_version 9)
       with
       | Ok () -> ()
       | Error message -> fail message);
      Mobile_database.close host.Mobile_session.database;
      Sys.remove catalog_path;
      ignore (Mobile_session.call host (open_request catalog_path));
      let recovered =
        dispatch host "recoverLocalGraphs" [ ("graphsDirectory", `String graphs_dir) ]
      in
      check_eq (graph_ids recovered) [ local_id ];
      let checked_ids result =
        U.member "recoveryCheckedGraphIds" result |> U.to_list |> List.map U.to_string
      in
      check_eq (checked_ids recovered) [ remote_folder_id ];
      let first_graph = U.member "graphs" recovered |> U.to_list |> List.hd in
      check_eq (U.member "name" first_graph) (`String "Notizen Privat");
      check_eq (U.member "origin" first_graph) (`String "local");
      (* Reopen catalog to verify both recovered local graphs and checked remote IDs persist. *)
      let reopened =
        Yojson.Basic.from_string (Mobile_session.call host (open_request catalog_path))
        |> U.member "result"
      in
      check_eq (graph_ids reopened) [ local_id ];
      check_eq (checked_ids reopened) [ remote_folder_id ];
      (* removeLocalGraph deletes the local entry from catalog. *)
      let after_remove =
        dispatch host "removeLocalGraph" [ ("graphId", `String local_id) ]
      in
      check_eq (graph_ids after_remove) [])

let local_graph_edits_commit_offline_and_block_sync () =
  with_host (fun host dir ->
      let module U = Yojson.Basic.Util in
      let catalog_path = Filename.concat dir "logseq.sqlite" in
      let graphs_dir = Filename.concat dir "graphs" in
      Unix.mkdir graphs_dir 0o700;
      let local_id = "9d5e5ba9-fa25-4385-ad8b-f47d0f844388" in
      let graph_dir = Filename.concat graphs_dir ("Offline-" ^ local_id) in
      Unix.mkdir graph_dir 0o700;
      let active = Filename.concat graph_dir "graph.sqlite" in
      let checkpoint = Filename.concat graph_dir "sync.checkpoint" in
      let call_raw action payload =
        let req =
          Yojson.Basic.to_string
            (`Assoc
               [
                 ("apiVersion", `Int 1);
                 ("method", `String "dispatch");
                 ( "params"
                 , `Assoc
                     ([ ("action", `String action) ]
                     @ Option.fold ~none:[] ~some:(fun p -> [ ("payload", `String p) ]) payload) );
               ])
        in
        Yojson.Basic.from_string (Mobile_session.call host req)
      in
      let dispatch_ok action fields =
        let parsed = call_raw action (Some (Yojson.Basic.to_string (`Assoc fields))) in
        check_eq ~msg:("action " ^ action ^ " failed: " ^ Yojson.Basic.to_string parsed)
          (U.member "ok" parsed) (`Bool true);
        U.member "result" parsed
      in
      ignore (Mobile_session.call host (open_request catalog_path));
      ignore
        (dispatch_ok "configure"
           [ ("baseUrl", `String "https://sync.example"); ("graphId", `String ""); ("token", `String "") ]);
      ignore
        (dispatch_ok "createLocalGraph"
           [
             ("graphId", `String local_id);
             ("name", `String "Offline");
             ("activePath", `String active);
             ("checkpointPath", `String checkpoint);
           ]);
      let boot =
        dispatch_ok "bootstrapGraph"
          [
            ("graphId", `String local_id);
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
            ("hasAccessToken", `Bool false);
          ]
      in
      let first_status = U.member "taskStatuses" boot |> U.to_list |> List.hd in
      (* Capture a message and a task without any token or server. *)
      let msg_uuid = "aaaaaaaa-1111-4111-8111-111111111111" in
      let after_send =
        dispatch_ok "send"
          [ ("text", `String "Offline note"); ("uuid", `String msg_uuid) ]
      in
      check_eq (U.member "hasPendingSemanticOperations" after_send) (`Bool false);
      check_eq (Pending_ops.list active) [];
      let task_uuid = "bbbbbbbb-2222-4222-8222-222222222222" in
      let after_task =
        dispatch_ok "sendTask"
          [
            ("text", `String "Offline task");
            ("uuid", `String task_uuid);
            ("status", first_status);
          ]
      in
      check_eq (U.member "hasPendingSemanticOperations" after_task) (`Bool false);
      check_eq (Pending_ops.list active) [];
      (* Add an asset and confirm it is marked synced in projection without pending ops. *)
      let asset_src = Filename.concat dir "sample.png" in
      let oc = open_out_bin asset_src in
      output_string oc "PNGDATA";
      close_out oc;
      let asset_uuid = "cccccccc-3333-4333-8333-333333333333" in
      ignore
        (dispatch_ok "addAsset"
           [
             ("uuid", `String asset_uuid);
             ("title", `String "sample.png");
             ("assetType", `String "png");
             ("assetSize", `Int 7);
             ("assetChecksum", `String "deadbeef");
             ("localPath", `String asset_src);
           ]);
      check_eq (Pending_ops.list active) [];
      let session = !(host.Mobile_session.session) in
      check_eq (Cache_model.pending_blocks (Session_types.state session).model) [];
      (* Missing local asset must error instead of emitting an HTTP download request. *)
      let missing_asset =
        call_raw "graphAsset"
          (Some
             (Yojson.Basic.to_string
                (`Assoc
                   [
                     ("graphId", `String local_id);
                     ("uuid", `String "dddddddd-4444-4444-8444-444444444444");
                     ("assetType", `String "png");
                   ])))
      in
      check_eq (U.member "ok" missing_asset) (`Bool false);
      (* beginSyncTransport must be rejected for local graphs. *)
      let sync_attempt = call_raw "beginSyncTransport" (Some "{}") in
      check_eq (U.member "ok" sync_attempt) (`Bool false);
      check_eq (U.member "error" sync_attempt |> U.member "code")
        (`String "local_graph_sync_disabled");
      (* Restart session and reopen the local graph; all captured blocks must survive. *)
      ignore (Mobile_session.call host (open_request catalog_path));
      ignore
        (dispatch_ok "configure"
           [ ("baseUrl", `String "https://sync.example"); ("graphId", `String local_id); ("token", `String "") ]);
      let reopened =
        dispatch_ok "bootstrapGraph"
          [
            ("graphId", `String local_id);
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
            ("hasAccessToken", `Bool false);
          ]
      in
      let titles =
        U.member "blocks" reopened |> U.to_list
        |> List.map (fun b -> U.member "title" b |> U.to_string)
      in
      check (List.mem "Offline note" titles);
      check (List.mem "Offline task" titles);
      check_eq (U.member "hasPendingSemanticOperations" reopened) (`Bool false))

let local_runtime_blocks_sync_even_when_catalog_omits_or_overrides_origin () =
  with_host (fun host dir ->
      let module U = Yojson.Basic.Util in
      let catalog_path = Filename.concat dir "logseq.sqlite" in
      let graph_dir = Filename.concat dir "local-graph" in
      Unix.mkdir graph_dir 0o700;
      let local_id = "6f5e5ba9-fa25-4385-ad8b-f47d0f844366" in
      let active = Filename.concat graph_dir "graph.sqlite" in
      let checkpoint = Filename.concat graph_dir "sync.checkpoint" in
      ignore
        (match
           Mobile_graph.create_local_graph
             (Yojson.Basic.to_string
                (`Assoc
                   [
                     ("graphId", `String local_id);
                     ("name", `String "Local Only");
                     ("activePath", `String active);
                     ("checkpointPath", `String checkpoint);
                   ]))
         with
         | Ok value -> value
         | Error message -> fail message);
      let call_raw action payload =
        let req =
          Yojson.Basic.to_string
            (`Assoc
               [
                 ("apiVersion", `Int 1);
                 ("method", `String "dispatch");
                 ( "params"
                 , `Assoc
                     ([ ("action", `String action) ]
                     @ Option.fold ~none:[] ~some:(fun p -> [ ("payload", `String p) ]) payload) );
               ])
        in
        Yojson.Basic.from_string (Mobile_session.call host req)
      in
      let dispatch_ok action fields =
        let parsed = call_raw action (Some (Yojson.Basic.to_string (`Assoc fields))) in
        check_eq ~msg:("action " ^ action ^ " failed: " ^ Yojson.Basic.to_string parsed)
          (U.member "ok" parsed) (`Bool true);
        U.member "result" parsed
      in
      (* Scenario 1: Local graph is NOT in the catalog at all, with an active token. *)
      ignore (Mobile_session.call host (open_request catalog_path));
      ignore
        (dispatch_ok "configure"
           [
             ("baseUrl", `String "https://sync.example");
             ("graphId", `String local_id);
             ("token", `String "valid-token");
           ]);
      let boot_missing =
        dispatch_ok "bootstrapGraph"
          [
            ("graphId", `String local_id);
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
            ("hasAccessToken", `Bool true);
          ]
      in
      check_eq ~msg:"syncAllowed must be false when runtime commit_locally=true even if absent from catalog"
        (U.member "graphBootstrap" boot_missing |> U.member "syncAllowed")
        (`Bool false);
      check_eq ~msg:"selectedGraphOrigin reports local from runtime even if absent from catalog"
        (U.member "selectedGraphOrigin" boot_missing)
        (`String "local");
      let sync_missing = call_raw "beginSyncTransport" (Some "{}") in
      check_eq (U.member "ok" sync_missing) (`Bool false);
      check_eq (U.member "error" sync_missing |> U.member "code")
        (`String "local_graph_sync_disabled");
      let after_send_1 =
        dispatch_ok "send"
          [ ("text", `String "Uncataloged local edit"); ("uuid", `String "eeeeeeee-1111-4111-8111-111111111111") ]
      in
      check_eq (U.member "hasPendingSemanticOperations" after_send_1) (`Bool false);
      check_eq (U.member "pendingSyncRequest" after_send_1) `Null;
      check_eq (Pending_ops.list active) [];
      (* Scenario 2: Server catalog returns a Remote entry with the SAME UUID. *)
      let conflicting_server_catalog =
        Printf.sprintf
          {|{"graphs":[{"graph-id":"%s","graph-name":"Server Copy","graph-e2ee?":false,"graph-ready-for-use?":true}]}|}
          local_id
      in
      let after_server_catalog =
        dispatch_ok "completeGraphCatalog"
          [
            ("baseUrl", `String "https://sync.example");
            ("token", `String "valid-token");
            ("status", `Int 200);
            ("body", `String conflicting_server_catalog);
            ("error", `String "");
          ]
      in
      check_eq ~msg:"selectedGraphOrigin stays local while local-only runtime is open"
        (U.member "selectedGraphOrigin" after_server_catalog)
        (`String "local");
      let boot_conflict =
        dispatch_ok "bootstrapGraph"
          [
            ("graphId", `String local_id);
            ("activePath", `String active);
            ("checkpointPath", `String checkpoint);
            ("hasAccessToken", `Bool true);
          ]
      in
      check_eq ~msg:"syncAllowed stays false when server catalog overrides UUID of an open local-only graph"
        (U.member "graphBootstrap" boot_conflict |> U.member "syncAllowed")
        (`Bool false);
      let sync_conflict = call_raw "beginSyncTransport" (Some "{}") in
      check_eq (U.member "ok" sync_conflict) (`Bool false);
      check_eq (U.member "error" sync_conflict |> U.member "code")
        (`String "local_graph_sync_disabled");
      let after_send_2 =
        dispatch_ok "send"
          [ ("text", `String "Still local despite server catalog"); ("uuid", `String "ffffffff-2222-4222-8222-222222222222") ]
      in
      check_eq (U.member "hasPendingSemanticOperations" after_send_2) (`Bool false);
      check_eq (U.member "pendingSyncRequest" after_send_2) `Null;
      check_eq (Pending_ops.list active) [])

let shortcut_capture_in_unopened_local_graph_fires_authoritative_hook () =
  with_host (fun host dir ->
      let module U = Yojson.Basic.Util in
      let catalog_path = Filename.concat dir "logseq.sqlite" in
      let graph_dir = Filename.concat dir "shortcut-local" in
      Unix.mkdir graph_dir 0o700;
      let local_id = "5c5e5ba9-fa25-4385-ad8b-f47d0f844355" in
      let active = Filename.concat graph_dir "graph.sqlite" in
      let checkpoint = Filename.concat graph_dir "sync.checkpoint" in
      let dispatch_ok action fields =
        let req =
          Yojson.Basic.to_string
            (`Assoc
               [
                 ("apiVersion", `Int 1);
                 ("method", `String "dispatch");
                 ( "params"
                 , `Assoc
                     [
                       ("action", `String action);
                       ("payload", `String (Yojson.Basic.to_string (`Assoc fields)));
                     ] );
               ])
        in
        let parsed = Yojson.Basic.from_string (Mobile_session.call host req) in
        check_eq ~msg:("action " ^ action ^ " failed: " ^ Yojson.Basic.to_string parsed)
          (U.member "ok" parsed) (`Bool true);
        U.member "result" parsed
      in
      ignore (Mobile_session.call host (open_request catalog_path));
      ignore
        (dispatch_ok "configure"
           [ ("baseUrl", `String "https://sync.example"); ("graphId", `String ""); ("token", `String "") ]);
      ignore
        (dispatch_ok "createLocalGraph"
           [
             ("graphId", `String local_id);
             ("name", `String "Shortcut Local");
             ("activePath", `String active);
             ("checkpointPath", `String checkpoint);
           ]);
      (* Confirm the local graph is NOT open on the foreground host. *)
      check_eq !(host.Mobile_session.database.Mobile_database.graph.current) None;
      let hook_calls = ref 0 in
      let hook_datoms = ref 0 in
      Mobile_graph.set_on_authoritative_commit
        host.Mobile_session.database.Mobile_database.graph
        (Some
           (fun ~graph_id ~before:_ ~after:_ tx_data ->
             check_eq ~msg:"hook names the shortcut target graph" graph_id local_id;
             incr hook_calls;
             hook_datoms := !hook_datoms + List.length tx_data));
      let captured_uuid = "12121212-3434-4567-8901-abcdefabcdef" in
      ignore
        (dispatch_ok "captureLocalShortcutText"
           [
             ("catalogPath", `String catalog_path);
             ("graphId", `String local_id);
             ("baseUrl", `String "https://sync.example");
             ("activePath", `String active);
             ("checkpointPath", `String checkpoint);
             ("token", `String "");
             ("uuid", `String captured_uuid);
             ("text", `String "Captured into closed local graph");
           ]);
      check ~msg:"authoritative commit hook fired for unopened local shortcut capture"
        (!hook_calls >= 1 && !hook_datoms > 0);
      check_eq ~msg:"shortcut capture left foreground host closed"
        !(host.Mobile_session.database.Mobile_database.graph.current) None;
      check_eq (Pending_ops.list active) [];
      let persisted =
        match Graph_store.restore_db active with
        | Ok db -> db
        | Error message -> fail message
      in
      let eid = Option.get (Datascript.entid persisted "block/uuid" (Datascript.Uuid captured_uuid)) in
      check_eq (Graph_read.value persisted eid "block/title")
        (Some (Datascript.String "Captured into closed local graph")))

let cases =
  [ case "shortcut capture in unopened local graph fires authoritative hook"
      shortcut_capture_in_unopened_local_graph_fires_authoritative_hook;
    case "local runtime blocks sync even when catalog omits or overrides origin"
      local_runtime_blocks_sync_even_when_catalog_omits_or_overrides_origin;
    case "local graph edits commit offline and block sync"
      local_graph_edits_commit_offline_and_block_sync;
    case "local graph lifecycle survives catalog loss and server refresh"
      local_graph_lifecycle_survives_catalog_loss_and_server_refresh;
    case "shortcut capture persists in a graph without opening it in the app" shortcut_captures_without_an_open_graph;
    case "local graph removal allows redownload in the same session" local_graph_removal_allows_redownload_in_the_same_session;
    case "offline edits survive logout restart and sync with new credentials" offline_edits_survive_logout_restart_and_sync_with_new_credentials;
    case "configured task statuses survive snapshots edits and reopen" configured_task_statuses_survive_snapshots_edits_and_reopen;
    case "editor task status cycles in a persisted graph" editor_task_status_cycles_in_a_persisted_graph;
    case "transcription survives navigation and deduplicates outside the projection" transcription_survives_navigation_and_deduplicates_outside_the_projection;
    case "existing graph icons reach favorites headers and hydrated nodes" existing_graph_icons_reach_favorites_headers_and_hydrated_nodes;
    case "sync errors follow operations through other acceptances and lost replies" sync_errors_follow_their_operations_through_other_acceptances_and_lost_replies;
    case "server rejections survive restart and stay graph scoped" server_rejections_survive_restart_and_remain_scoped_to_the_graph;
    case "collapsed nodes survive navigation restart and graph switches" collapsed_nodes_survive_navigation_restart_and_graph_switches;
    case "recent pages follow navigation and survive an offline restart" recent_pages_follow_navigation_and_survive_offline_restart;
    case "first cached graph bootstrap loads favorites" first_cached_graph_bootstrap_loads_favorites;
    case "first download import loads favorites" first_download_import_loads_favorites;
    case "cold launch defers sidebar but switching graphs loads it" cold_launch_defers_sidebar_but_switching_graphs_loads_it; case "assets are stored inside the open graph" assets_are_stored_inside_the_open_graph; case "configured identity authors new nodes and survives reopen" configured_identity_authors_new_nodes_and_survives_reopen;
    case "synced encrypted assets decrypt to raw image bytes" synced_encrypted_assets_decrypt_to_raw_image_bytes;
    case "requests without a database path use the existing session"
      requests_without_a_database_path_use_the_existing_session;
    case "opening a catalog replaces the session and returns its snapshot"
      opening_a_catalog_replaces_the_session_and_returns_its_snapshot;
    case "reopening closes the old catalog and retains persisted catalog data"
      reopening_closes_the_old_catalog_and_retains_persisted_catalog_data;
    case "database open failure propagates without replacing the rpc session"
      database_open_failure_propagates_without_replacing_the_rpc_session;
    case "cold launch favorite edits publish the sidebar"
      cold_launch_favorite_edits_publish_the_sidebar;
  ]
