module Graph = Mobile_graph
module Database = Mobile_database
module Payload = Mobile_payload
module Platform = Platform_crypto
module Keyring = E2ee_keyring
module Assets = Asset_files
module Rpc = Rpc_session
module Types = Session_types
module Sqlite = Sqlite
module Http = Http

type mobile_session =
  { database : Database.mobile_database
  ; keyring : Keyring.e2ee_keyring
  ; session : Types.session ref
  }

let graph_catalog_address = "logseq/graph-catalog/v1"
let local_graphs_catalog_address = "deltos/local-graphs/v1"

let snapshot_request =
  {|{"apiVersion":1,"method":"snapshot","params":{}}|}

let discard_value result =
  match result with
  | Ok _ -> Ok ()
  | Error message -> Error message

let load_page_uuids prefix catalog graph_id =
  match Sqlite.restore_string catalog (prefix ^ graph_id) with
  | None -> []
  | Some body ->
    (try match Yojson.Basic.from_string body with
     | `List values -> List.filter_map (function `String uuid -> Some uuid | _ -> None) values
     | _ -> []
     with Yojson.Json_error _ -> [])

let save_page_uuids prefix catalog graph_id uuids =
  Sqlite.store_string catalog (prefix ^ graph_id)
    (Yojson.Basic.to_string (`List (List.map (fun uuid -> `String uuid) uuids)))

let host_options ?journal_tasks ?show_journal_tasks (database : Database.mobile_database) ring catalog =
  let graph = database.graph in
  let visible_agenda () =
    if Option.fold ~none:true ~some:(fun show -> show ()) show_journal_tasks then journal_tasks else None in
  {
    Rpc.default_options with
    Types.configure_identity = Some (Graph.configure_identity graph);
    outliner_projection_limit = Some 32;
    show_journal_tasks;
    Types.load_graph_catalog =
      (match catalog with
       | Some catalog ->
         Some
           (fun () -> Sqlite.restore_string catalog graph_catalog_address)
       | None -> None);
    load_local_graphs =
      (match catalog with
       | Some catalog ->
         Some
           (fun () -> Sqlite.restore_string catalog local_graphs_catalog_address)
       | None -> None);
    load_local_recovery_skipped =
      (match catalog with
       | Some catalog ->
         Some (fun () -> load_page_uuids "deltos/local-recovery-skipped/" catalog "v1")
       | None -> None);
    load_collapsed_nodes = Option.map (load_page_uuids "logseq/collapsed-nodes/v1/") catalog;
    save_collapsed_nodes = Option.map (save_page_uuids "logseq/collapsed-nodes/v1/") catalog;
    load_recent_pages = Option.map (load_page_uuids "logseq/recent-pages/v1/") catalog;
    save_recent_pages = Option.map (save_page_uuids "logseq/recent-pages/v1/") catalog;
    save_graph_catalog =
      (match catalog with
       | Some catalog ->
         Some
           (fun body ->
             Sqlite.store_string catalog graph_catalog_address body)
       | None -> None);
    save_local_graphs =
      (match catalog with
       | Some catalog ->
         Some
           (fun body ->
             Sqlite.store_string catalog local_graphs_catalog_address body)
       | None -> None);
    save_local_recovery_skipped =
      (match catalog with
       | Some catalog ->
         Some (save_page_uuids "deltos/local-recovery-skipped/" catalog "v1")
       | None -> None);
    open_graph = Some (fun body -> Graph.open_graph graph body);
    create_local_graph = Some Graph.create_local_graph;
    recover_local_graphs = Some Graph.recover_local_graphs;
    close_graph = Some (Database.close_graph database);
    import_snapshot = Some (fun body -> Graph.import_snapshot graph body);
    model_for_graph =
      Some (fun graph_id -> Database.model_for_graph database graph_id);
    apply_sync_event =
      Some (fun body -> Graph.apply_sync_event ?journal_tasks:(visible_agenda ()) graph body);
    sync_cursor = Some (fun () -> Graph.sync_cursor graph);
    graph_blocks = Some (fun () -> Graph.blocks graph);
    empty_journals = Some (fun () -> Graph.empty_journals graph);
    graph_db = Some (fun () -> Graph.projected_db graph);
    authoritative_graph_db = Some (fun () -> Graph.authoritative_db graph);
    authoritative_graph_blocks =
      Some (Graph.authoritative_blocks graph);
    graph_sidebar_pages = Some (fun () -> Graph.sidebar_pages graph);
    graph_tag_pages = Some (fun () -> Graph.tag_pages graph);
    graph_node_is_tag = Some (fun uuid -> Graph.node_is_tag graph uuid);
    graph_node_is_property =
      Some (fun uuid -> Graph.node_is_property graph uuid);
    graph_page_blocks =
      Some (fun uuid -> Graph.blocks_for_page graph uuid);
    graph_node_icon = Some (Graph.node_icon graph);
    graph_node_destination =
      Some (fun uuid -> Graph.node_destination graph uuid);
    graph_node_references =
      Some (fun uuid -> Graph.references_for_node graph uuid);
    graph_tag_objects =
      Some (fun uuid -> Graph.objects_for_tag graph uuid);
    graph_normalize_titles =
      Some (fun uuid titles -> Graph.normalize_titles graph uuid titles);
    graph_search = Some (fun query -> Graph.search graph query);
    graph_maintain_search_index = Some (Graph.maintain_search_index graph);
    graph_maintain_storage = Some (fun () -> Graph.collect_local_garbage graph);
    graph_search_page = Some (Graph.search_page graph);
    graph_due_flashcards =
      Some (fun now -> Graph.due_flashcards graph now);
    graph_review_flashcard =
      Some (fun uuid rating now operation_id ->
        Graph.review_flashcard graph uuid rating now operation_id);
    graph_set_page_favorite =
      Some (fun uuid favorite operation_id now ->
        Graph.set_page_favorite graph uuid favorite operation_id now);
    graph_delete_page =
      Some (fun uuid operation_id now ->
        Graph.delete_page graph uuid operation_id now);
    load_older_journals =
      Some (fun () -> Graph.load_older_journals graph);
    has_older_journals =
      Some (fun () -> Graph.has_older_journals graph);
    stage_operation =
      Some (fun operation -> Graph.stage ?journal_tasks:(visible_agenda ()) graph operation);
    prepare_operation =
      Some (fun operation -> Graph.prepare_sync graph operation);
    prepare_operations = Some (Graph.prepare_sync_batch graph);
    pending_operations =
      Some (fun () -> Graph.pending_operations graph);
    load_sync_error = Some (fun () -> Graph.sync_error graph);
    record_sync_failure = Some (Graph.record_sync_failure graph);
    load_cached_graph_key =
      Some (fun config -> discard_value (Keyring.load_cached ring config));
    unlock_graph =
      Some (fun config password ->
        discard_value (Keyring.unlock ring config password));
    ensure_user_keys = Some (fun config password -> Keyring.ensure_user_keys ring config password);
    provision_graph_key =
      Some (fun config -> discard_value (Keyring.provision ring config));
    graph_unlocked =
      Some (fun graph_id ->
        match Keyring.graph_key ring graph_id with
        | Ok _ -> true
        | Error _ -> false);
    graph_is_local_only = Some (Graph.graph_runtime_is_local_only graph);
    encrypt_title =
      Some (fun graph_id title -> Keyring.encrypt_title ring graph_id title);
    graph_flush_markdown_mirror = Some (Graph.flush_markdown_mirror graph);
    graph_acknowledge_markdown_mirror = Some (Graph.acknowledge_markdown_mirror graph);
    import_asset_file = (fun uuid source_path -> Graph.import_asset_file graph uuid source_path);
    resolve_asset_path =
      (fun source_path -> Graph.resolve_asset_path graph source_path);
    locate_asset_path = Graph.resolve_asset_path ~migrate:false graph;
    decrypt_asset = Some (fun graph_id bytes ->
      let ( let* ) = Result.bind in
      let* key = Keyring.graph_key ring graph_id in
      E2ee.decrypt_bytes ring.crypto key bytes);
    encrypt_asset_file =
      Some (fun graph_id path ->
        Assets.encrypt_file
          (fun gid data -> Keyring.encrypt_asset ring gid data)
          graph_id path);
    journal_page_id =
      Some (fun day -> Graph.journal_page_uuid graph day);
  }

let create_rpc_session ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications database ring catalog =
  let journal_tasks = Journal_task_dates.create_cache () in
  let options = host_options ~journal_tasks ?show_journal_tasks database ring catalog in
  Rpc.create_session ~journal_tasks {options with all_tasks_request; task_lookback; show_notifications}

let create ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications crypto_call =
  let ring = Platform.create_keyring crypto_call Http.send in
  let graph =
    Graph.create
      {
        Graph.require_key =
          (fun graph_id ->
            discard_value (Keyring.graph_key ring graph_id));
        encrypt_title =
          (fun graph_id title -> Keyring.encrypt_title ring graph_id title);
        decrypt_title =
          (fun graph_id title -> Keyring.decrypt_title ring graph_id title);
      }
  in
  let database = Database.create graph in
  let session = create_rpc_session ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications database ring None in
  session.Types.state :=
    { !(session.Types.state) with Types.sidebar_deferred = true };
  { database; keyring = ring; session = ref session }

let shortcut_graphs catalog =
  let remote =
    match Sqlite.restore_string catalog graph_catalog_address with
    | Some body -> (try Api.graphs_from_graphs_body body with _ -> [])
    | None -> []
  in
  let local =
    match Sqlite.restore_string catalog local_graphs_catalog_address with
    | Some body ->
      (try
         List.map
           (fun (graph : Api.api_graph) -> { graph with Api.origin = Api.Local })
           (Api.graphs_from_graphs_body body)
       with _ -> [])
    | None -> []
  in
  Api.merge_graph_catalogs ~local ~remote

let shortcut_action host action payload =
  let module Wire = Rpc_wire in
  Wire.action_response
    (let ( let* ) = Result.bind in
     let* fields = Wire.action_fields action (Option.value ~default:"" payload) in
     let checked result = Wire.graph_workflow_result "capture_failed" result in
     let* path = checked (Wire.required_string fields "catalogPath") in
     if action = "shortcutGraphs" then
       let graphs =
         if not (Sys.file_exists path) then []
         else
           let catalog = Sqlite.open_session path in
           Fun.protect ~finally:(fun () -> Sqlite.close catalog) (fun () -> shortcut_graphs catalog)
       in
       Ok (Wire.success (`List (List.filter_map (fun (graph : Api.api_graph) ->
         if graph.ready then Some (`Assoc ["id", `String graph.id; "name", `String graph.name])
         else None) graphs)))
     else
       let* graph_id = checked (Wire.required_string fields "graphId") in
       let* token = checked (Wire.optional_string fields "token") in
       let capture session =
         let action = if action = "captureLocalShortcutPhoto" then "addAsset" else "captureShortcutText" in
         let response=Rpc.dispatch session action payload in
         match List.assoc_opt "mirrorRoot" fields with
         | Some (`String root) when root <> "" ->
           (try let parsed=Yojson.Basic.from_string response in
             if Yojson.Basic.Util.member "ok" parsed <> `Bool true then response else
             let flush=ref(Rpc.dispatch session "flushMarkdownMirror" (Some (Yojson.Basic.to_string (`Assoc ["force",`Bool true;"mirrorRoot",`String root])))) in
             let pending () = let json=Yojson.Basic.from_string !flush in
               Yojson.Basic.Util.member "pending" (Yojson.Basic.Util.member "result" json)=`Bool true in
             while pending () do flush:=Rpc.dispatch session "flushMarkdownMirror" (Some (Yojson.Basic.to_string (`Assoc ["force",`Bool false;"mirrorRoot",`String root]))) done;
             let flush= !flush in
             match parsed with
             | `Assoc entries -> Yojson.Basic.to_string (`Assoc (("markdownMirror",Yojson.Basic.from_string flush)::entries))
             | _ -> response
           with _ -> response)
         | _ -> response
       in
       match !(host.database.graph.current) with
       | Some opened when opened.graph_id = graph_id ->
         let creator = host.database.graph.creator in
         let previous = !creator in
         Option.iter (fun identity -> creator := Some identity) (Option.bind token Created_by.of_token);
         Fun.protect ~finally:(fun () -> creator := previous) (fun () -> Ok (capture !(host.session)))
       | _ ->
         let* base_url = checked (Wire.required_string fields "baseUrl") in
         let* active_path = checked (Wire.required_string fields "activePath") in
         let* checkpoint_path = checked (Wire.required_string fields "checkpointPath") in
         let* () = checked
           (if List.for_all Sys.file_exists [path; active_path; checkpoint_path] then Ok ()
            else Error "The selected graph is not downloaded") in
         (* The foreground host may be editing or syncing another graph. *)
         let shortcut_graph = Graph.create host.database.graph.crypto in
         Graph.set_on_authoritative_commit shortcut_graph
           (Some
              (fun ~graph_id ~before ~after tx_data ->
                Option.iter
                  (fun hook -> hook ~graph_id ~before ~after tx_data)
                  !(host.database.graph.on_authoritative_commit)));
         let database = Database.create shortcut_graph in
         Fun.protect ~finally:(fun () -> Database.close database) (fun () ->
           let catalog = Database.open_catalog database path in
           let* graph = checked (Option.to_result ~none:"The selected graph is unavailable"
             (List.find_opt (fun (graph : Api.api_graph) -> graph.id = graph_id && graph.ready)
               (shortcut_graphs catalog))) in
           let session = create_rpc_session database host.keyring (Some catalog) in
           let dispatch action fields =
             Rpc.dispatch session action (Some (Yojson.Basic.to_string (`Assoc fields))) in
           ignore (dispatch "configure" ["baseUrl", `String base_url; "graphId", `String graph_id;
             "token", `String (Option.value ~default:"" token)]);
           let opened = dispatch "openGraph" ["graphId", `String graph_id; "activePath", `String active_path;
             "checkpointPath", `String checkpoint_path; "isEncrypted", `Bool graph.e2ee] in
           let response =
             if Yojson.Basic.Util.member "ok" (Yojson.Basic.from_string opened) = `Bool true
             then capture session else opened in
           Ok response))

let backup_action (host : mobile_session) action payload =
  let module Wire = Rpc_wire in
  let save_current_edit () =
    match !(host.database.graph.current) with
    | None -> Ok ()
    | Some _ ->
      let saved = Rpc.dispatch !(host.session) "outlinerEvent" (Some {|{"type":"saveEditing"}|}) in
      (try
         let json = Yojson.Basic.from_string saved in
         if Yojson.Basic.Util.member "ok" json = `Bool true then Ok ()
         else Error "Save the current edit successfully before creating or restoring a backup"
       with _ -> Error "Could not save the current edit") in
  Wire.action_response
    (let ( let* ) = Result.bind in
     let checked result = Wire.graph_workflow_result "graph_backup_failed" result in
     let* fields = Wire.action_fields action (Option.value ~default:"" payload) in
     let* staging_path = checked (Wire.required_string fields "stagingPath") in
     if action = "prepareGraphBackup" then
       match !(host.database.graph.current) with
       | None -> Error ("graph_backup_failed", "Open a local graph before backing it up")
       | Some opened ->
         let* () = checked (if opened.e2ee then Error "Encrypted graphs cannot be backed up in local mode" else Ok ()) in
         let* () = checked (save_current_edit ()) in
         let db = Datascript.conn_db opened.read_runtime.conn in
         let state = !((!(host.session)).Types.state) in
         let name = match List.find_opt (fun (graph : Api.api_graph) -> graph.id = opened.graph_id)
             (state.local_graphs @ state.available_graphs) with
           | Some graph -> graph.name
           | None -> (match Datascript.entid db "db/ident" (Datascript.Keyword "logseq.kv/graph-name") with
             | Some eid -> Option.value ~default:"Graph" (Graph_read.string_value (Graph_read.value db eid "kv/value"))
             | None -> "Graph") in
         let directory = Filename.dirname opened.checkpoint_path in
         let* () = checked (Graph_backup.prepare
             ~active_path:(Filename.concat directory "graph.sqlite")
             ~projection_path:(Filename.concat directory "projection.sqlite")
             ~graph_id:opened.graph_id ~staging_path
             ~model:(!((!(host.session)).Types.state)).model) in
         Ok (Wire.success (`Assoc ["graphId", `String opened.graph_id; "name", `String name]))
     else
       let* () = checked (save_current_edit ()) in
       let* graph_id = checked (Wire.required_string fields "graphId") in
       let* original_graph_id = checked (Wire.required_string fields "originalGraphId") in
       let* name = checked (Wire.required_string fields "name") in
       let* () = checked (if Ref_text.is_uuid graph_id && not (String_kit.is_blank name)
         then Ok () else Error "Restore requires a new graph UUID and a name") in
       let* () = checked (Graph_backup.restore ~staging_path ~graph_id ~original_graph_id ~name) in
       Ok (Wire.success (`Assoc ["graphId", `String graph_id; "name", `String name])))

let call (host : mobile_session) request =
  match Payload.database_open_path request with
  | Some path ->
    let catalog = Database.open_catalog host.database path in
    let options = Types.host !(host.session) in
    let session = create_rpc_session ?show_journal_tasks:options.show_journal_tasks
      ?all_tasks_request:options.all_tasks_request ?task_lookback:options.task_lookback
      ?show_notifications:options.show_notifications host.database host.keyring (Some catalog) in
    session.Types.state :=
      { !(session.Types.state) with Types.sidebar_deferred = true };
    host.session := session;
    Rpc.call session snapshot_request
  | None ->
    let session = !(host.session) in
    Rpc_wire.call (fun () -> Rpc.snapshot_visible session)
      (fun action payload ->
        match action with
        | "shortcutGraphs" | "captureLocalShortcutText" | "captureLocalShortcutPhoto" ->
          shortcut_action host action payload
        | "prepareGraphBackup" | "restoreGraphBackup" -> backup_action host action payload
        | "saveGraphEditing" ->
          Rpc.dispatch session "outlinerEvent" (Some {|{"type":"saveEditing"}|})
        | _ -> Rpc.dispatch session action payload)
      request

let start ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications crypto_call =
  let host = create ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications crypto_call in
  Callback.register "logseq_mobile_call" (fun request -> call host request);
  host
