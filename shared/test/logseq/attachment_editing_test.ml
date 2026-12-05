open Test_util
module State = Outliner_state
module Cache = Cache_model
module Ds = Datascript
module U = Yojson.Basic.Util

let attachment_presenters_commit_and_release_the_editor () =
  let context = Outliner_state_test.context_for [Outliner_state_test.block "a" ""] in
  List.iter (fun toolbar ->
    let current = Outliner_state_test.start context "a" "Draft before photo" 18 in
    let next, commands = State.update context current (State.Toolbar toolbar) in
    check ~msg:"The editor must finish before a native attachment presenter opens" (next.editing = None);
    match commands with
    | State.Commit_title value :: _ -> check_eq value.Pending_ops.title "Draft before photo"
    | _ -> fail "The draft must be saved before requesting the camera or file picker"
  ) [State.Camera; State.Attachment; State.Audio]

let image_import_reuses_an_empty_target_without_a_blank_parent () =
  let session = Rpc_session.create_session Rpc_session.default_options in
  let cache = (Rpc_session.state session).Session_types.model in
  Cache.upsert_blocks cache [Cache.local_block "empty" "" "page" (Some "parent") 10] 10;
  let payload = {|{"uuid":"photo","title":"Photo.png","assetType":"png","assetSize":42,"assetChecksum":"abc","localPath":"Assets/photo.png","targetBlockId":"empty","now":20}|} in
  List.iter (fun _ ->
    let response = Rpc_test.dispatch_json session "addAsset" payload in
    check_eq ~msg:(Yojson.Basic.to_string response) (U.member "ok" response) (`Bool true);
    let target = Option.get (Cache.read_block cache "empty") in
    check ~msg:"An empty insertion target becomes the image itself" target.is_asset;
    check_eq target.parent_id (Some "parent");
    check ~msg:"Retrying an import does not duplicate or self-parent the image" (Cache.read_block cache "photo" = None)
  ) [1;2]

let empty_image_target_is_projected_without_losing_its_identity () =
  let module P = Pending_projection_test in
  let db = P.with_tx (P.base_db ()) [
    P.add 20 "block/uuid" (Ds.Uuid "empty");
    P.add 20 "block/title" (Ds.String "");
    P.add 20 "block/page" (Ds.Ref 1);
    P.add 20 "block/parent" (Ds.Ref 1);
    P.add 20 "block/order" (Ds.String "a1");
    P.add 20 "user.property/label" (Ds.String "Keep this property") ] in
  let intent = Pending_ops.Create_asset {
    uuid = "empty"; title = "Photo.png"; page_uuid = "page"; parent_uuid = "page";
    order = "a1"; created_at = 20; asset_type = "png"; asset_size = 42;
    asset_checksum = "checksum"; image_dimensions = None; transcript = None; numbering = None } in
  let projected = P.apply_intent db intent in
  check_eq (Ds.entid projected "block/uuid" (Ds.Uuid "empty")) (Some 20);
  check_eq (P.value projected "empty" "block/parent") (Some (Ds.Ref 1));
  check_eq (P.value projected "empty" "user.property/label") (Some (Ds.String "Keep this property"));
  check (Pending_projection.satisfied projected intent);
  List.iter (fun tx ->
    check ~msg:"Import must preserve pages, deleted blocks and nonempty targets"
      (Result.is_error (Pending_projection.compile (P.with_tx db tx) intent))) [
    [P.add 20 "block/name" (Ds.String "named page")];
    [P.add 20 "block/title" (Ds.String "Existing content")];
    [P.add 20 "logseq.property/deleted-at" (Ds.Int64 30L)];
    [P.add 21 "block/uuid" (Ds.Uuid "child"); P.add 21 "block/parent" (Ds.Ref 20)] ]

let importing_twice_keeps_one_asset_in_the_live_projection () =
  Result_view_test.with_runtime (fun session runtime conn ->
    let uuid = "f1000000-0000-4000-8000-000000000001" in
    let module Q = Query_block_test in
    Editor_command_test.rebase runtime conn [
      Datascript.Add (Datascript.Entity_id 990000, "block/uuid", Datascript.Uuid uuid);
      Q.put uuid "block/title" (Datascript.String "");
      Q.put uuid "block/page" (Datascript.Ref_to (Q.ref_uuid Q.page));
      Q.put uuid "block/parent" (Datascript.Ref_to (Q.ref_uuid Q.page));
      Q.put uuid "block/order" (Datascript.String "a9") ];
    let session = {session with Session_types.host = {session.host with
      graph_sidebar_pages = Some (fun () -> Some {Graph_read.favorites = [{uuid = Q.page; title = "Workspace"}]; recent_pages = []})}} in
    let selected = Rpc_test.dispatch_json session "selectPage" Q.page in
    check_eq (U.member "ok" selected) (`Bool true);
    let payload = Yojson.Basic.to_string (`Assoc [
      "uuid", `String "f1000000-0000-4000-8000-000000000002";
      "title", `String "Photo.png"; "assetType", `String "png"; "assetSize", `Int 42;
      "assetChecksum", `String "checksum"; "localPath", `String "Assets/photo.png";
      "targetBlockId", `String uuid; "now", `Int 100 ]) in
    List.iter (fun _ ->
      let response = Rpc_test.dispatch_json session "addAsset" payload in
      check_eq ~msg:(Yojson.Basic.to_string response) (U.member "ok" response) (`Bool true);
      let snapshot = Rpc_session.snapshot_visible session |> Yojson.Basic.from_string in
      let rows = U.member "result" snapshot |> U.member "outlinerRows" |> U.to_list in
      let image = List.find (fun row -> U.member "block" row |> U.member "uuid" = `String uuid) rows |> U.member "block" in
      check_eq ~msg:"A newly imported image must expose its local preview without any network request"
        (U.member "localPath" image) (`String "Assets/photo.png");
      let db = Graph_runtime.db runtime in
      let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid uuid)) in
      check_eq (Graph_read.value db eid "logseq.property.asset/type") (Some (Ds.String "png"));
      check_eq (Ds.entid db "block/uuid" (Ds.Uuid "f1000000-0000-4000-8000-000000000002")) None
    ) [1;2])

let imported_asset_preview_is_local_even_when_the_block_uuid_is_reused () =
  Asset_files_test.with_directory (fun dir ->
    let path = Filename.concat dir "imported-file.png" in
    ignore (Asset_files_test.expect_ok (Asset_files.write_file path "local image bytes"));
    let requests = ref 0 in
    let session = Rpc_session.create_session {Rpc_session.default_options with
      send = (fun _ -> incr requests; Error "Offline");
      upload_file = (fun _ -> incr requests; Error "Offline")} in
    ignore (Rpc_test.configure_plain_session session);
    let cache = (Rpc_session.state session).Session_types.model in
    Cache.upsert_blocks cache [Cache.local_block "empty" "" "page" (Some "parent") 10] 10;
    let imported = Rpc_test.dispatch_json session "addAsset" (Yojson.Basic.to_string (`Assoc [
      "uuid", `String "new-file"; "title", `String "Photo.png"; "assetType", `String "png";
      "assetSize", `Int 17; "assetChecksum", `String "checksum";
      "localPath", `String path; "targetBlockId", `String "empty"; "now", `Int 20])) in
    check_eq (U.member "ok" imported) (`Bool true);
    let preview () = Rpc_test.dispatch_json session "prepareAssetDownload"
      {|{"uuid":"empty","assetType":"png"}|} |> U.member "result" in
    let result = preview () in
    check_eq ~msg:"Preview must use the imported file, rather than request the reused block UUID from the server"
      (U.member "localPath" result) (`String path);
    check_eq (U.member "request" result) `Null;
    check_eq !requests 0;
    Sys.remove path;
    check ~msg:"A missing local file must remain downloadable"
      (U.member "request" (preview ()) <> `Null))

let toolbar_image_upload_reaches_the_transaction_queue persisted encrypted () =
  Result_view_test.with_runtime (fun session runtime conn ->
    let module Q = Query_block_test in
    let session = {session with Session_types.host = {session.host with
      prepare_operations = Some (Graph_runtime.prepare_sync_batch runtime);
      record_sync_failure = Some (fun ~semantic:_ uuid error ->
        Graph_sqlite.record_sync_failure runtime.path uuid error);
      load_sync_error = Some (fun () ->
        Option.map snd (List.nth_opt (Graph_sqlite.sync_failures runtime.path) 0))}} in
    let session = if not encrypted then session else
      let current = !(session.Session_types.state) in
      session.state := {current with available_graphs = Api.graphs_from_graphs_body
        {|{"graphs":[{"graph-id":"plain-1","graph-name":"Private","graph-e2ee?":true,"graph-ready-for-use?":true}]}|}};
      {session with Session_types.host = {session.host with
        encrypt_title = Some (fun _ title -> Ok title);
        encrypt_asset_file = Some (fun _ path -> Ok (path ^ ".encrypted", 84));
        cleanup_file = (fun _ -> ())}} in
    let uuid = "f1000000-0000-4000-8000-000000000010" in
    if persisted then Editor_command_test.rebase runtime conn [
      Ds.Add (Ds.Entity_id 990010, "block/uuid", Ds.Uuid uuid);
      Q.put uuid "block/title" (Ds.String "");
      Q.put uuid "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
      Q.put uuid "block/parent" (Ds.Ref_to (Q.ref_uuid Q.page));
      Q.put uuid "block/order" (Ds.String "a9") ]
    else check_ok (Rpc_session.enqueue_semantic session {
      Pending_ops.operation_id = "insert-empty"; base_t = 42; state = Pending_ops.Queued;
      intent = Pending_ops.Insert_block {uuid; title = ""; page_uuid = Q.page;
        parent_uuid = Q.page; order = "a9"; created_at = 10} });
    let response = Rpc_test.dispatch_json session "addAsset" (Yojson.Basic.to_string (`Assoc [
      "uuid", `String "f1000000-0000-4000-8000-000000000011";
      "title", `String "Photo.png"; "assetType", `String "png"; "assetSize", `Int 42;
      "assetChecksum", `String "checksum"; "localPath", `String "Assets/photo.png";
      "targetBlockId", `String uuid; "now", `Int 100 ])) in
    check_eq ~msg:(Yojson.Basic.to_string response) (U.member "ok" response) (`Bool true);
    let cache = (Rpc_session.state session).Session_types.model in
    ignore (Cache.mark_block_sync_failed cache uuid);
    Graph_sqlite.record_sync_failure runtime.path uuid (Some "Update block failed on build 45");
    let upload = Rpc_test.proxy_asset_upload session in
    check_eq ~msg:("toolbar images upload their binary first: " ^ Yojson.Basic.to_string upload) (Q.member "method" upload) (`String "PUT");
    check_eq ~msg:"encrypted graphs upload encrypted image bytes"
      (Q.member "contentType" upload) (`String (if encrypted then "text/plain" else "image/png"));
    let after = Rpc_test.complete_request session upload {|{"ok":true}|} in
    check_eq ~msg:"retrying clears the persisted failure without deleting the graph"
      (Graph_sqlite.sync_failures runtime.path) [];
    let request = Q.member "pendingSyncRequest" after in
    check ~msg:("the transaction must not get stuck after the photo upload: " ^ Yojson.Basic.to_string after)
      (request <> `Null);
    let txs = Q.member "body" request |> U.to_string |> Yojson.Basic.from_string |> Q.items "txs" in
    check ~msg:"the asset conversion reaches the sync transaction"
      (List.exists (fun tx -> Q.member "tx-id" tx = `String uuid) txs);
    if not persisted then check_eq ~msg:"the empty block must be created before its asset conversion"
      (Q.member "tx-id" (List.hd txs)) (`String "insert-empty"))

let clipboard_images_preserve_the_target_page_and_draft empty () =
  Result_view_test.with_runtime (fun session runtime conn ->
    let module Q = Query_block_test in
    let page = "f1000000-0000-4000-8000-000000000020" in
    let target = "f1000000-0000-4000-8000-000000000021" in
    Editor_command_test.rebase runtime conn [
      Ds.Add (Ds.Entity_id 990020, "block/uuid", Ds.Uuid page);
      Q.put page "block/title" (Ds.String "October 1st, 2026");
      Q.put page "block/name" (Ds.String "october 1st, 2026");
      Q.put page "block/journal-day" (Ds.Int64 20261001L);
      Ds.Add (Ds.Entity_id 990021, "block/uuid", Ds.Uuid target);
      Q.put target "block/title" (Ds.String "");
      Q.put target "block/page" (Ds.Ref_to (Q.ref_uuid page));
      Q.put target "block/parent" (Ds.Ref_to (Q.ref_uuid page));
      Q.put target "block/order" (Ds.String "a0") ];
    let session = {session with Session_types.host = {session.host with
      graph_blocks = Some (fun () -> Some (Graph_runtime.blocks_for_page runtime page))}} in
    let opened = Rpc_test.dispatch_json session "openNode"
      (Yojson.Basic.to_string (`Assoc ["uuid", `String page])) in
    check_eq ~msg:"Open the previous journal" (U.member "ok" opened) (`Bool true);
    let tap = Rpc_test.dispatch_json session "outlinerEvent"
      (Yojson.Basic.to_string (`Assoc ["type", `String "tapBlock"; "uuid", `String target])) in
    check_eq ~msg:(Yojson.Basic.to_string tap) (U.member "ok" tap) (`Bool true);
    let draft = if empty then "" else "Unsaved text from yesterday" in
    let asset id typ = `Assoc [
      "uuid", `String id; "title", `String ("Photo." ^ typ); "assetType", `String typ;
      "assetSize", `Int 42; "assetChecksum", `String id;
      "localPath", `String ("Assets/" ^ id ^ "." ^ typ); "now", `Int 100 ] in
    let first = "f1000000-0000-4000-8000-000000000022" in
    let second = "f1000000-0000-4000-8000-000000000023" in
    let fields = ["type", `String "pasteContent"; "uuid", `String target;
      "beforeTitle", `String draft; "selectionStart", `Int (String.length draft);
      "selectionLength", `Int 0; "plainText", `String ""; "blocksEDN", `String "";
      "assets", `List [asset first "png"; asset second "jpg"]] in
    let response = Rpc_test.dispatch_json session "outlinerEvent" (Yojson.Basic.to_string (`Assoc fields)) in
    check_eq ~msg:(Yojson.Basic.to_string response) (U.member "ok" response) (`Bool true);
    let db = Graph_runtime.db runtime in
    let image_id = if empty then target else first in
    List.iter (fun uuid ->
      check ~msg:("Pasted image must exist: " ^ uuid) (Ds.entid db "block/uuid" (Ds.Uuid uuid) <> None);
      let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid uuid)) in
      check_eq ~msg:"Clipboard images stay on the edited journal page" (Graph_read.value db eid "block/page")
        (Some (Ds.Ref (Option.get (Ds.entid db "block/uuid" (Ds.Uuid page)))));
      check ~msg:"Clipboard data must become an asset, not empty pasted text"
        (Graph_read.value db eid "logseq.property.asset/type" <> None)
    ) [image_id; second];
    if not empty then (
      let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid target)) in
      check_eq ~msg:"Save the native draft before importing its child images"
        (Graph_read.value db eid "block/title") (Some (Ds.String draft))) else
      check_eq ~msg:"The empty target becomes the first image without a blank parent"
        (Ds.entid db "block/uuid" (Ds.Uuid first)) None)

let failed_clipboard_image_import_keeps_the_editor_and_can_retry () =
  Result_view_test.with_runtime (fun session runtime conn ->
    let module Q = Query_block_test in
    let target = "f1000000-0000-4000-8000-000000000030" in
    Editor_command_test.rebase runtime conn [
      Ds.Add (Ds.Entity_id 990030, "block/uuid", Ds.Uuid target);
      Q.put target "block/title" (Ds.String "");
      Q.put target "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
      Q.put target "block/parent" (Ds.Ref_to (Q.ref_uuid Q.page));
      Q.put target "block/order" (Ds.String "a9") ];
    let fails = ref true in
    let session = {session with Session_types.host = {session.host with
      import_asset_file = (fun _ path -> if !fails then Error "Disk full" else Ok path)}} in
    ignore (Rpc_test.dispatch_json session "outlinerEvent" (Yojson.Basic.to_string (`Assoc [
      "type", `String "tapBlock"; "uuid", `String target])));
    let asset = `Assoc ["uuid", `String "f1000000-0000-4000-8000-000000000031";
      "title", `String "Photo.png"; "assetType", `String "png"; "assetSize", `Int 42;
      "assetChecksum", `String "checksum"; "localPath", `String "Assets/photo.png"] in
    let paste ?(original_target = target) uuid assets = Rpc_test.dispatch_json session "outlinerEvent" (Yojson.Basic.to_string (`Assoc [
      "type", `String "pasteContent"; "uuid", `String uuid; "beforeTitle", `String "";
      "targetBlockId", `String original_target;
      "selectionStart", `Int 0; "selectionLength", `Int 0; "assets", `List assets])) in
    fails := false;
    let stale = paste ~original_target:"previous-editor" target [asset] in
    check_eq ~msg:"A paste captured by a previous editor cannot be rebound to the new block"
      (U.member "ok" stale) (`Bool false);
    fails := true;
    List.iter (fun (uuid, assets) ->
      let response = paste uuid assets in
      check_eq ~msg:"Invalid or failed image imports are reported" (U.member "ok" response) (`Bool false);
      check_eq ~msg:"A rejected paste leaves the original editor usable"
        (State.editing_uuid (Rpc_session.state session).outliner_state) (Some target))
      ["stale-target", [asset]; target, []; target, [`Assoc []]; target, [asset]];
    fails := false;
    let retried = paste target [asset] in
    check_eq ~msg:"The same native editor can retry after an import failure" (U.member "ok" retried) (`Bool true);
    check_eq ~msg:"An imported image must not retain an empty text editor over its preview"
      (State.editing_uuid (Rpc_session.state session).outliner_state) None)

let cases = [
  case "failed clipboard images retain their editor and can retry" failed_clipboard_image_import_keeps_the_editor_and_can_retry;
  case "clipboard images preserve a previous journal and its unsaved draft" (clipboard_images_preserve_the_target_page_and_draft false);
  case "clipboard images reuse an empty target on a previous journal" (clipboard_images_preserve_the_target_page_and_draft true);
  case "encrypted toolbar image uploads resume transactions for existing empty blocks" (toolbar_image_upload_reaches_the_transaction_queue true true);
  case "encrypted toolbar image uploads preserve pending block creation order" (toolbar_image_upload_reaches_the_transaction_queue false true);
  case "toolbar image uploads resume transactions for existing empty blocks" (toolbar_image_upload_reaches_the_transaction_queue true false);
  case "toolbar image uploads preserve pending block creation order" (toolbar_image_upload_reaches_the_transaction_queue false false);
  case "imported asset previews stay local while offline" imported_asset_preview_is_local_even_when_the_block_uuid_is_reused;
  case "retrying image import keeps one live asset" importing_twice_keeps_one_asset_in_the_live_projection;
  case "empty image target projection preserves existing identity" empty_image_target_is_projected_without_losing_its_identity;
  case "attachment presenters commit and release the editor" attachment_presenters_commit_and_release_the_editor;
  case "image import reuses an empty target without a blank parent" image_import_reuses_an_empty_target_without_a_blank_parent;
]
