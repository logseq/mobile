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

type bot_sync =
  { id : int
  ; scope : string
  ; db : Sqlite.session
  ; changed : string list ref
  ; direct_route : string
  ; resume : Api.api_response option -> Yojson.Basic.t Bot_store.step
  }

type mobile_session =
  { database : Database.mobile_database
  ; keyring : Keyring.e2ee_keyring
  ; session : Types.session ref
  ; bot_sync : bot_sync option ref
  ; bot_account : string option ref
  }

let graph_catalog_address = "logseq/graph-catalog/v1"

let snapshot_request =
  {|{"apiVersion":1,"method":"snapshot","params":{}}|}

let discard_value result =
  match result with
  | Ok _ -> Ok ()
  | Error message -> Error message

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
    load_collapsed_nodes = Option.map (fun catalog graph_id ->
      match Sqlite.restore_string catalog ("logseq/collapsed-nodes/v1/" ^ graph_id) with
      | None -> []
      | Some body ->
        (try match Yojson.Basic.from_string body with
         | `List values -> List.filter_map (function `String uuid -> Some uuid | _ -> None) values
         | _ -> []
         with Yojson.Json_error _ -> [])) catalog;
    save_collapsed_nodes = Option.map (fun catalog graph_id uuids ->
      Sqlite.store_string catalog ("logseq/collapsed-nodes/v1/" ^ graph_id)
        (Yojson.Basic.to_string (`List (List.map (fun uuid -> `String uuid) uuids)))) catalog;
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
    sync_cursor = Some (fun () -> Graph.sync_cursor graph);
    graph_blocks = Some (fun () -> Graph.blocks graph);
    empty_journals = Some (fun () -> Graph.empty_journals graph);
    graph_db = Some (fun () -> Graph.projected_db graph);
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

let create_rpc_session ?show_journal_tasks ?task_lookback ?show_notifications database ring catalog =
  let journal_tasks = Journal_task_dates.create_cache () in
  let options = host_options ~journal_tasks ?show_journal_tasks database ring catalog in
  Rpc.create_session ~journal_tasks {options with task_lookback; show_notifications}

let create ?show_journal_tasks ?task_lookback ?show_notifications crypto_call =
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
  let session = create_rpc_session ?show_journal_tasks ?task_lookback ?show_notifications database ring None in
  session.Types.state :=
    { !(session.Types.state) with Types.sidebar_deferred = true };
  { database; keyring = ring; session = ref session; bot_sync = ref None; bot_account = ref None }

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
         let* () = checked
           (if List.for_all Sys.file_exists [path; active_path; checkpoint_path] then Ok ()
            else Error "The selected graph is not downloaded") in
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

let bot_sync_response host db scope id changed direct_route step =
  let routes = `List (List.rev_map (fun route -> `String route) !changed) in
  changed := [];
  match step with
  | Bot_store.Done result ->
    host.bot_sync := None;
    Rpc_wire.success (`Assoc (("changedRoutes", routes) :: Bot_store.object_fields result))
  | Bot_store.Send (request, file, resume) ->
    host.bot_sync := Some {id; scope; db; changed; direct_route; resume};
    let content_type = if file = None then "application/json" else "application/octet-stream" in
    let headers =
      let url, query = match String.index_opt request.Api.url '?' with
        | None -> request.url, ""
        | Some at -> String.sub request.url 0 at,
          String.sub request.url (at + 1) (String.length request.url - at - 1) in
      match Bot_store.parse_route direct_route, request.method_ with
      | Some (Bot_store.Main _ | Bot_store.Thread _), "POST"
        when String.ends_with ~suffix:(direct_route ^ "/messages") url -> ["x-logseq-bot-direct", "1"]
      | Some (Bot_store.Main _ | Bot_store.Thread _), "GET" when String.ends_with ~suffix:direct_route url
          && not (String.starts_with ~prefix:"before=" query) -> ["x-logseq-bot-direct", "1"]
      | _ -> [] in
    Rpc_wire.success (`Assoc ["changedRoutes", routes;
      "request", Rpc_wire.request_json id request file content_type headers])

let start_bot_sync host session payload =
  let json = Yojson.Basic.from_string (Option.value ~default:"{}" payload) in
  match !(host.database.catalog), (Types.state session).config, Bot_store.field "id" json with
  | Some db, Some config, `Int id ->
    (match Bot_store.scope config with
     | None -> Rpc_wire.success (`Assoc [])
     | Some scope ->
       let reason =
         let bot = Bot_store.string "botId" json and thread = Bot_store.string "sessionId" json in
         let route = Bot_store.string "route" json in
         match Bot_store.parse_route route, Bot_store.seq "before" json with
         | Some (Bot_store.Main _), None when Bot_store.field "sessionQuery" json <> `Null ->
           let cursor = Bot_store.string "cursor" json in
           Bot_store.Session_page (route, Bot_store.field "sessionNeeds" json = `Bool true,
             Bot_store.string "sessionQuery" json, if Ref_text.is_uuid cursor then Some cursor else None)
         | Some (Bot_store.Main _ | Bot_store.Thread _), None
             when Ref_text.is_uuid (Bot_store.string "attachmentId" json) ->
           Bot_store.Attachment (route, Bot_store.string "attachmentId" json, Bot_store.string "attachmentName" json)
         | Some (Bot_store.Main _), None when Bot_store.field "agents" json = `Bool true ->
           Bot_store.Agents route
         | Some (Bot_store.Main _ | Bot_store.Thread _), None when Bot_store.field "openThread" json = `Bool true ->
           Bot_store.Open_thread route
         | Some (Bot_store.Thread _), None when Bot_store.field "follow" json = `Bool true ->
           Bot_store.Foreground route
         | Some (Bot_store.Main _ | Bot_store.Thread _), Some cursor -> Bot_store.History (route, cursor)
         | _ when Ref_text.is_uuid bot ->
           Bot_store.Changed (bot, if Ref_text.is_uuid thread then Some thread else None)
         | _ -> Bot_store.Account in
       host.bot_sync := None;
       let changed = ref [] in
       let notify route = match reason with
         | Bot_store.History _ -> ()
         | _ -> if not (List.mem route !changed) then changed := route :: !changed in
       let direct_route = Bot_store.string "directRoute" json in
       bot_sync_response host db scope id changed direct_route (Bot_store.sync db ~config scope reason ~changed:notify))
  | _ -> Rpc_wire.success (`Assoc [])

let continue_bot_sync host session payload =
  let json = Yojson.Basic.from_string (Option.value ~default:"{}" payload) in
  match !(host.bot_sync), Bot_store.field "id" json with
  | Some {id; scope; db; changed; direct_route; resume}, `Int response_id when id = response_id ->
    host.bot_sync := None;
    let active_config = (Types.state session).config in
    if Option.bind active_config Bot_store.scope <> Some scope
       || not (Option.exists (fun current -> current == db) !(host.database.catalog))
    then Rpc_wire.success (`Assoc [])
    else
      let reply = match Bot_store.field "status" json with
        | `Int status when status > 0 -> Some (Api.response status (Bot_store.string "body" json))
        | _ -> None in
      bot_sync_response host db scope id changed direct_route (resume reply)
  | _ -> Rpc_wire.success (`Assoc [])

let call (host : mobile_session) request =
  match Payload.database_open_path request with
  | Some path ->
    host.bot_sync := None;
    host.bot_account := None;
    let catalog = Database.open_catalog host.database path in
    let options = Types.host !(host.session) in
    let session = create_rpc_session ?show_journal_tasks:options.show_journal_tasks
      ?task_lookback:options.task_lookback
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
        | "setBotAccount" ->
          (* The authenticated native host restores the subject from secure storage. *)
          host.bot_account := (match payload with
            | Some id when Ref_text.is_uuid id -> Some (String.lowercase_ascii id)
            | _ -> None);
          Rpc_wire.success (`Assoc [])
        | "startBotSync" -> start_bot_sync host session payload
        | "continueBotSync" -> continue_bot_sync host session payload
        | "executeEffect" ->
          (match Core_effect.request ~now:Api.epoch_ms ~fresh_id:Types.fresh_squuid payload with
          | Ok ("bots", Some command) ->
            (match !(host.database.catalog), (Types.state session).config with
            | Some db, Some config ->
              let args = Yojson.Basic.from_string command in
              (match Bot_store.run ?account:!(host.bot_account) db ~config ~fresh_id:Types.fresh_squuid args with
              | Ok view -> Rpc_wire.success (`Assoc ["bots", view])
              | Error error -> Rpc_wire.success (`Assoc ["bots", `Assoc
                  ["route", `String (Bot_store.string "route" args); "feedback", `String error]]))
            | _ -> Rpc_wire.failure "not_configured" "Open Logseq before using Bots")
          | Ok (action, payload) -> Rpc.dispatch session action payload
          | Error message -> Rpc_wire.failure "invalid_effect" message)
        | "shortcutGraphs" | "captureLocalShortcutText" | "captureLocalShortcutPhoto" ->
          shortcut_action host action payload
        | _ -> Rpc.dispatch session action payload)
      request

let start ?show_journal_tasks ?task_lookback ?show_notifications crypto_call =
  let host = create ?show_journal_tasks ?task_lookback ?show_notifications crypto_call in
  Callback.register "logseq_mobile_call" (fun request -> call host request);
  host
