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

let lstat_kind path =
  try Some (Unix.lstat path).Unix.st_kind
  with
  | Unix.Unix_error (Unix.ENOENT, _, _) | Unix.Unix_error (Unix.ENOTDIR, _, _) -> None
  | Unix.Unix_error (error, _, _) ->
    failwith ("Could not inspect local graph storage: " ^ Unix.error_message error)

let downloaded_graph_ids_from_catalog catalog_path =
  let graphs_root = Filename.concat (Filename.dirname catalog_path) "graphs" in
  if lstat_kind graphs_root <> Some Unix.S_DIR then []
  else
    let entries =
      try Sys.readdir graphs_root
      with Sys_error message ->
        failwith ("Could not read local graph storage: " ^ message) in
    let seen = Hashtbl.create 8 in
    let ids = ref [] in
    Array.iter
      (fun name ->
        if name <> "." && name <> ".." then begin
          let directory = Filename.concat graphs_root name in
          if lstat_kind directory = Some Unix.S_DIR then begin
            let active = Filename.concat directory "graph.sqlite" in
            let checkpoint = Filename.concat directory "sync.checkpoint" in
            if lstat_kind active = Some Unix.S_REG then begin
              let sqlite_id =
                match Sync_checkpoint_store.read_path active with
                | Ok (Some saved)
                  when not (String_kit.is_blank saved.Sync_checkpoint.graph_id) ->
                  Some saved.graph_id
                | Ok (Some _) -> Some ""
                | Ok None | Error _ -> None
              in
              let graph_id =
                match sqlite_id with
                | Some _ as found -> found
                | None when lstat_kind checkpoint = Some Unix.S_REG ->
                  (match Sync_checkpoint.load_checkpoint checkpoint with
                   | Ok (Some saved)
                     when not (String_kit.is_blank saved.Sync_checkpoint.graph_id) ->
                     Some saved.graph_id
                   | Error message
                     when String_kit.starts_with ~prefix:"read checkpoint " message ->
                     failwith
                       ("Could not read local graph checkpoint: " ^ message)
                   | _ -> None)
                | None -> None
              in
              match graph_id with
              | Some graph_id when graph_id <> "" ->
                if not (Hashtbl.mem seen graph_id) then begin
                  Hashtbl.replace seen graph_id ();
                  ids := graph_id :: !ids
                end
              | _ -> ()
            end
          end
        end)
      entries;
    List.rev !ids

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
    Types.downloaded_graph_ids =
      (match catalog, !(database.catalog_path) with
       | Some _, Some path -> Some (fun () -> downloaded_graph_ids_from_catalog path)
       | _ -> None);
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
    open_graph = Some (fun body -> Graph.open_graph graph body);
    close_graph = Some (Database.close_graph database);
    import_snapshot = Some (fun body -> Graph.import_snapshot graph body);
    model_for_graph =
      Some (fun graph_id -> Database.model_for_graph database graph_id);
    apply_sync_event =
      Some (fun body -> Graph.apply_sync_event ?journal_tasks:(visible_agenda ()) graph body);
    pending_titles = Graph.pending_titles graph;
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
    encrypt_title =
      Some (fun graph_id title -> Keyring.encrypt_title ring graph_id title);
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

let ensure_installation_migrations catalog_path =
  App_migrations.run
    ~application_support_directory:(Filename.dirname catalog_path)

let shortcut_graphs catalog =
  match Sqlite.restore_string catalog graph_catalog_address with
  | Some body -> Api.graphs_from_graphs_body body
  | None -> []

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
         Rpc.dispatch session action payload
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
         let checkpoint_ready =
           Sys.file_exists active_path
           &&
           match Sync_checkpoint_store.read_path active_path with
           | Ok (Some saved) -> saved.Sync_checkpoint.graph_id = graph_id
           | Ok None | Error _ -> Sys.file_exists checkpoint_path
         in
         let* () = checked
           (if Sys.file_exists path && checkpoint_ready then Ok ()
            else Error "The selected graph is not downloaded") in
         let* () = checked (ensure_installation_migrations path) in
         (* The foreground host may be editing or syncing another graph. *)
         let database = Database.create (Graph.create host.database.graph.crypto) in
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

let call (host : mobile_session) request =
  match Payload.database_open_path request with
  | Some path ->
    (match ensure_installation_migrations path with
     | Error message ->
       Rpc_wire.failure "app_migrations_failed" message
     | Ok () ->
       let catalog = Database.open_catalog host.database path in
       let options = Types.host !(host.session) in
       let session = create_rpc_session ?show_journal_tasks:options.show_journal_tasks
         ?all_tasks_request:options.all_tasks_request ?task_lookback:options.task_lookback
         ?show_notifications:options.show_notifications host.database host.keyring (Some catalog) in
       session.Types.state :=
         { !(session.Types.state) with Types.sidebar_deferred = true };
       host.session := session;
       Rpc.call session snapshot_request)
  | None ->
    let session = !(host.session) in
    Rpc_wire.call (fun () -> Rpc.snapshot_visible session)
      (fun action payload ->
        match action with
        | "shortcutGraphs" | "captureLocalShortcutText" | "captureLocalShortcutPhoto" ->
          shortcut_action host action payload
        | _ -> Rpc.dispatch session action payload)
      request

let start ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications crypto_call =
  let host = create ?show_journal_tasks ?all_tasks_request ?task_lookback ?show_notifications crypto_call in
  Callback.register "logseq_mobile_call" (fun request -> call host request);
  host
