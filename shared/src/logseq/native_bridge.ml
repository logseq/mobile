open Lui_protocol

let patch_batches : patch_batch list ref = ref []

let take_patch () =
  match !patch_batches with
  | [] -> ""
  | [batch] -> patch_batches := []; Lui_wire.encode_batch batch
  | latest :: _ as batches ->
    (* Reentrant flushes can emit several batches. Preserve every operation
       in order while returning the final generation through the native ABI. *)
    patch_batches := [];
    let ops = List.fold_left (fun reversed batch -> List.rev_append batch.ops reversed)
      [] (List.rev batches) |> List.rev in
    Lui_wire.encode_batch {generation = latest.generation; ops}

let current_app :
    (Model.logseq_model, Model.logseq_action) Lui_app.reducer_app option ref =
  ref None

let operating_system platform_code =
  match platform_code with
  | 2 -> IOS
  | 3 -> AndroidOS
  | _ -> GenericOS

(* Matches the host-code table in lui's components_bridge.ml. *)
let host_kind = function
  | 1 -> WebHost
  | 2 -> SwiftUIHost
  | 4 -> KotlinHost
  | _ -> GenericHost

let app () =
  match !current_app with
  | Some value -> value
  | None -> invalid_arg "Logseq native runtime is not started"

let show_journal_tasks () =
  Option.exists (fun app ->
    let current = App.model app in
    View_base.tasks_destination_ current && View_base.node_navigation_inactive_ current) !current_app

let show_notifications () =
  Option.exists (fun app ->
    let current = App.model app in
    current.Model.destination = Model.NotificationsDestination && View_base.node_navigation_inactive_ current) !current_app

let task_lookback () =
  Option.fold ~none:Journal_task_dates.OneWeek
    ~some:(fun app -> (App.model app).Model.tasks_view.lookback) !current_app

let effect_deadlines = Hashtbl.create 8

let debounced_query = function
  | Model.SearchNodesEffect _ | Model.ChangeOutlinerTextEffect _ | Model.ComposeOutlinerTextEffect _
  | Model.MoveOutlinerCaretEffect _ -> true
  | _ -> false

let effect_delay_seconds eff = match eff with
  | Model.SaveOutlinerEditingEffect _ -> 1.
  | _ -> if debounced_query eff then 0.2 else 0.

let note_effect_deadlines () =
  let pending = (App.model (app ())).Model.pending_effects in
  let active = Hashtbl.create 8 in
  List.iter (fun eff ->
    if effect_delay_seconds eff > 0. then begin
      let id = Model.effect_id eff in
      Hashtbl.replace active id ();
      if not (Hashtbl.mem effect_deadlines id) then
        Hashtbl.add effect_deadlines id (Unix.gettimeofday () +. effect_delay_seconds eff)
    end) pending;
  Hashtbl.filter_map_inplace (fun id deadline ->
    if Hashtbl.mem active id then Some deadline else None) effect_deadlines

let flush_event event =
  patch_batches := [];
  ignore (Lui_app.dispatch_event (app ()) event);
  ignore (Lui_app.flush (app ()));
  note_effect_deadlines ();
  take_patch ()

let flush_action action =
  patch_batches := [];
  ignore (Lui_app.send (app ()) action);
  ignore (Lui_app.flush (app ()));
  note_effect_deadlines ();
  take_patch ()

let core_response_action encoded =
  try
    let json = Yojson.Basic.from_string encoded in
    let member name = function
      | `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields)
      | _ -> `Null in
    let result = member "result" json in
    let rows = member "resultRows" result in
    let values = member "propertyValues" result in
    match member "bots" result with
    | `Assoc _ as chat -> Model.BotsAction (Bot_chat.Receive chat)
    | _ ->
    match rows with
    | `Assoc fields when member "ok" json = `Bool true ->
      (match List.assoc_opt "key" fields, List.assoc_opt "view" fields with
       | Some (`String key), Some (`Assoc _ as view) ->
         (match Response_snapshot.decode_json_response json with
          | Ok projection -> Model.ReceiveResultRows (key, Yojson.Basic.to_string view, projection.node_icons)
          | Error message -> Model.SyncFailed message)
       | _ -> Model.SyncFailed "Invalid result rows response")
    | _ ->
    match values with
    | `Assoc fields when json |> member "ok" = `Bool true ->
      (match List.assoc_opt "key" fields, List.assoc_opt "column" fields with
       | Some (`String key), Some (`Assoc _ as column) -> Model.ReceivePropertyValues (key, Yojson.Basic.to_string column)
       | _ -> Model.SyncFailed "Invalid property values response")
    | _ -> (match Response_snapshot.decode_json_response json with
      | Ok projection -> Model.ApplyCoreSnapshot projection
      | Error message -> Model.SyncFailed message)
  with Yojson.Json_error message -> Model.SyncFailed ("Invalid core response: " ^ message)

let apply_response encoded = flush_action (core_response_action encoded)

let complete_effect_with_response id encoded =
  patch_batches := [];
  let app = app () in
  let action = core_response_action encoded in
  (* The editor must see the new focus and the acknowledgement in one patch. *)
  ignore (Lui_app.send app action);
  ignore (Lui_app.send app (Model.ResolveEffect (id, true, encoded)));
  ignore (Lui_app.flush app);
  note_effect_deadlines ();
  take_patch ()

let session_asset (asset : Host_update.host_composer_asset) :
    Model.composer_asset =
  { Model.uuid = asset.uuid;
    title = asset.title;
    local_path = asset.local_path;
    payload = asset.payload }

let decode_tasks_view options =
  let member key = Yojson.Safe.Util.member key options in
  let bool key default = match member key with `Bool value -> value | _ -> default in
  let defaults = Model.default_tasks_view in
  { defaults with
    group_by_page = bool "groupByPage" defaults.group_by_page;
    sort_tasks = (match member "taskSort" with
      | `String "deadline" -> Model.DeadlineDate
      | `String "page-order" -> Model.PageOrder
      | _ -> defaults.sort_tasks);
    sort_pages = (match member "pageSort" with
      | `String "name" -> Model.PageName
      | `String "created" -> Model.PageCreated
      | _ -> defaults.sort_pages);
    compact = bool "compact" defaults.compact;
    show_completed = bool "showCompleted" defaults.show_completed;
    show_past = bool "showPast" defaults.show_past;
    lookback = (match member "lookback" with
      | `String value -> Journal_task_dates.lookback_of_string value
      | _ -> defaults.lookback) }

let host_action (update : Host_update.host_update) =
  match update with
  | Settings settings ->
    Model.ApplySettingsSnapshot
      { Model.appearance = settings.appearance;
        dark_theme = settings.dark_theme;
        language = settings.language;
        system_language = settings.system_language;
        spell_check = settings.spell_check;
        auto_correction = settings.auto_correction;
        sidebar_tabs = settings.sidebar_tabs;
        base_url = settings.base_url;
        version = settings.version;
        revision = settings.revision }
  | Runtime_log (records, last_error) ->
    let convert (entry : Host_update.host_runtime_log_record) : Model.runtime_log_record =
      { Model.id = entry.id; level = entry.level; source = entry.source;
        timestamp = entry.timestamp; message = entry.message } in
    Model.ApplyRuntimeLog (List.map convert records, Option.map convert last_error)
  | Local_graph_ids ids -> Model.ApplyLocalGraphIds ids
  | Composer_asset asset -> Model.StageComposerAsset (session_asset asset)
  | Bot_attachment (route, asset) ->
    Model.BotsAction (Bot_chat.Stage_attachment (route, session_asset asset))
  | Save_ui_session -> Model.SaveUISession
  | Restore_ui_session session ->
    Model.RestoreUISession
      { Model.graph_id = session.graph_id;
        destination =
          (match session.destination with
           | "notifications" -> Model.NotificationsDestination
           | "bots" -> Model.BotsDestination
           | "tasks" -> Model.TasksDestination
           | "flashcards" -> Model.FlashcardsDestination
           | "graphs" -> Model.GraphsDestination
           | _ -> Model.JournalsDestination);
        assets = List.map session_asset session.assets;
        composer_tags = List.map (fun (uuid, title) ->
          {Model.uuid; title; page_journal_day = None}) session.composer_tags;
        composer_expanded = session.composer_expanded;
        search_open = session.search_open;
        query = session.query;
        app_path =
          List.map (fun uuid -> Model.NodeRoute uuid) session.app_path;
        search_path =
          List.map (fun uuid -> Model.NodeRoute uuid) session.search_path;
        selected_page_id = session.selected_page_id;
        settings_open = session.settings_open;
        recent_graph_ids = session.recent_graph_ids;
        tasks_view = Option.map decode_tasks_view session.tasks_view;
        notifications_recent_only = session.notifications_recent_only;
        read_notifications = session.read_notifications;
        recent_reactions = session.recent_reactions }
  | Composer_draft draft -> Model.ApplyComposerDraft draft
  | Graph_loading loading -> Model.ApplyGraphLoading loading
  | Authentication authentication ->
    Model.ApplyAuthentication
      (authentication.state, authentication.error_message)
  | Open_quick_action kind -> Model.OpenQuickAction kind
  | Confirm_outliner_delete -> Model.ConfirmOutlinerDelete
  | Open_capture -> Model.ExpandComposer
  | Resume_settings -> Model.ResumeSettings
  | Open_pushed_discussion (graph, id) -> Model.OpenPushedDiscussion (graph, id)
  | Push_preference (enabled, comments, reactions) ->
    Model.ApplyPushPreference {enabled; comments; reactions}
  | Open_node uuid -> Model.RequestAppNode uuid
  | Open_pdf (uuid, title, path) -> Model.OpenPdf (uuid, title, path)
  | Asset_preview_resolved (title, path) ->
    Model.ResolveAssetPreview (title, path)

let apply_host_update kind payload =
  if kind = "bots-changed" then
    (try
       let event = Yojson.Basic.from_string payload in
       let bot = Bot_store.string "botId" event and thread = Bot_store.string "sessionId" event in
       let reason = if Ref_text.is_uuid bot
         then Bot_store.Changed (bot, if Ref_text.is_uuid thread then Some thread else None)
         else Bot_store.Account in
       flush_action (Model.SyncBots reason)
     with Yojson.Json_error _ -> take_patch ())
  else if kind = "bots-preview" then
    (try flush_action (Model.BotsAction (Bot_chat.Preview (Yojson.Basic.from_string payload)))
     with Yojson.Json_error _ -> take_patch ())
  else if kind = "bots-thread-opened" then flush_action (Model.SyncBots (Bot_store.Open_thread payload))
  else if kind = "bots-time-zone" then flush_action (Model.BotsAction (Bot_chat.Time_zone payload))
  else if kind = "bots-sync-progress" then flush_action (Model.BotsSyncProgress payload)
  else if kind = "bots-foreground-tick" then
    (match Model.visible_devin_thread (App.model (app ())) with
     | Some route -> flush_action (Model.SyncBots (Bot_store.Foreground route))
     | None -> "")
  else flush_action
    (match Host_update.decode kind payload with
     | Ok update -> host_action update
     | Error message -> Model.SyncFailed message)

let encode_string_vector values =
  "[" ^ String.concat "," (List.map Lui_wire.quoted values) ^ "]"

let encode_option_string value =
  match value with
  | Some text -> Lui_wire.quoted text
  | None -> "null"

let encode_session_asset (asset : Model.composer_asset) =
  "{\"uuid\":" ^ Lui_wire.quoted asset.uuid ^ ",\"title\":"
  ^ Lui_wire.quoted asset.title ^ ",\"localPath\":"
  ^ Lui_wire.quoted asset.local_path ^ ",\"payload\":"
  ^ Lui_wire.quoted asset.payload ^ "}"

let encode_session_routes routes =
  encode_string_vector
    (List.map (fun (Model.NodeRoute uuid) -> uuid) routes)

let encode_tasks_view (options : Model.tasks_view) =
  let task_sort = match options.sort_tasks with
    | ScheduledDate -> "scheduled"
    | DeadlineDate -> "deadline"
    | PageOrder -> "page-order" in
  let page_sort = match options.sort_pages with
    | PageName -> "name"
    | PageUpdated -> "updated"
    | PageCreated -> "created" in
  `Assoc ["groupByPage", `Bool options.group_by_page; "taskSort", `String task_sort;
    "pageSort", `String page_sort; "compact", `Bool options.compact;
    "showCompleted", `Bool options.show_completed; "showPast", `Bool options.show_past;
    "lookback", `String (Journal_task_dates.lookback_to_string options.lookback)]

let encode_ui_session (session : Model.ui_session) =
  "{\"graphId\":" ^ encode_option_string session.graph_id
  ^ ",\"destination\":"
  ^ Lui_wire.quoted
      (match session.destination with
       | Model.NotificationsDestination -> "notifications"
       | Model.BotsDestination -> "bots"
       | Model.TasksDestination -> "tasks"
       | Model.FlashcardsDestination -> "flashcards"
       | Model.GraphsDestination -> "graphs"
       | Model.JournalsDestination -> "journals")
  ^ ",\"notificationsRecentOnly\":" ^ string_of_bool session.notifications_recent_only
  ^ ",\"readNotifications\":" ^ Yojson.Basic.to_string (`Assoc (List.map (fun (scope, ids) ->
    scope, `List (List.map (fun id -> `String id) ids)) session.read_notifications))
  ^ ",\"recentReactions\":" ^ Yojson.Basic.to_string (`Assoc (List.map (fun (account, ids) ->
    account, `List (List.map (fun id -> `String id) ids)) session.recent_reactions))
  ^ ",\"assets\":["
  ^ String.concat "," (List.map encode_session_asset session.assets)
  ^ "]" ^ ",\"composerTags\":"
  ^ Yojson.Basic.to_string (`List (List.map (fun (tag : Model.sidebar_page) ->
    `Assoc ["uuid", `String tag.uuid; "title", `String tag.title]) session.composer_tags))
  ^ ",\"composerExpanded\":"
  ^ string_of_bool session.composer_expanded
  ^ ",\"searchOpen\":" ^ string_of_bool session.search_open
  ^ ",\"query\":" ^ Lui_wire.quoted session.query ^ ",\"appPath\":"
  ^ encode_session_routes session.app_path
  ^ ",\"searchPath\":"
  ^ encode_session_routes session.search_path
  ^ ",\"selectedPageId\":"
  ^ encode_option_string session.selected_page_id
  ^ ",\"settingsOpen\":" ^ string_of_bool session.settings_open
  ^ ",\"recentGraphIds\":" ^ encode_string_vector session.recent_graph_ids
  ^ ",\"tasksView\":"
  ^ Yojson.Basic.to_string (Option.fold ~none:`Null ~some:encode_tasks_view session.tasks_view)
  ^ "}"

let encode_task_status (status : Model.task_status) =
  "{\"uuid\":" ^ Lui_wire.quoted status.uuid ^ ",\"ident\":"
  ^ encode_option_string status.ident
  ^ ",\"title\":" ^ Lui_wire.quoted status.title ^ ",\"iconType\":"
  ^ encode_option_string status.icon_type
  ^ ",\"iconId\":" ^ encode_option_string status.icon_id
  ^ ",\"iconColor\":" ^ encode_option_string status.icon_color ^ "}"

let encode_asset_presentation title asset_type local_path =
  "{\"title\":" ^ Lui_wire.quoted title ^ ",\"assetType\":"
  ^ Lui_wire.quoted asset_type ^ ",\"localPath\":"
  ^ Lui_wire.quoted local_path ^ "}"

let encode_settings (settings : Model.settings_projection) =
  "{\"appearance\":" ^ Lui_wire.quoted settings.appearance
  ^ ",\"darkTheme\":" ^ Lui_wire.quoted settings.dark_theme
  ^ ",\"language\":" ^ Lui_wire.quoted settings.language
  ^ ",\"spellCheck\":" ^ string_of_bool settings.spell_check
  ^ ",\"autoCorrection\":" ^ string_of_bool settings.auto_correction
  ^ ",\"sidebarTabs\":" ^ encode_string_vector settings.sidebar_tabs
  ^ ",\"baseURL\":" ^ Lui_wire.quoted settings.base_url ^ "}"

let encode_runtime_log_record (record : Model.runtime_log_record) =
  "{\"id\":" ^ Lui_wire.quoted record.id ^ ",\"level\":"
  ^ Lui_wire.quoted record.level ^ ",\"source\":"
  ^ Lui_wire.quoted record.source ^ ",\"timestamp\":"
  ^ Lui_wire.quoted record.timestamp ^ ",\"message\":"
  ^ Lui_wire.quoted record.message ^ "}"

let encode_runtime_log_records records =
  "[" ^ String.concat "," (List.map encode_runtime_log_record records)
  ^ "]"

let encode_effect ?(model : Model.logseq_model option) (eff : Model.logseq_effect) =
  match eff with
  | SendAssetEffect (id, asset, _, _) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"send-asset\",\"text\":"
    ^ Lui_wire.quoted asset.payload ^ "}"
  | LoadComposerTagsEffect (id, _) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"load-composer-tags\",\"text\":\"\"}"
  | LoadComposerReferencesEffect (id, query) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"load-composer-references\",\"text\":"
    ^ Lui_wire.quoted query ^ "}"
  | SendTaggedCaptureEffect (id, capture) ->
    let status = match capture.capture_status with None -> `Null
      | Some status -> Yojson.Basic.from_string (encode_task_status status) in
    let dates = List.map (fun (field, value) -> field, `Int value) capture.capture_dates in
    let payload = Yojson.Basic.to_string (`Assoc (["text", `String capture.capture_text;
      "tags", Model.composer_tag_selection capture.capture_tags; "status", status] @ dates)) in
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"send-tagged\",\"text\":" ^ Lui_wire.quoted payload ^ "}"
  | SendCaptureEffect (id, text) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"send-capture\",\"text\":" ^ Lui_wire.quoted text ^ "}"
  | SendTaskEffect (id, text, status) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"send-task\",\"text\":" ^ Lui_wire.quoted text
    ^ ",\"metadata\":" ^ Lui_wire.quoted (encode_task_status status) ^ "}"
  | PersistUISessionEffect (id, session) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"persist-ui-session\",\"text\":"
    ^ Lui_wire.quoted (encode_ui_session session) ^ "}"
  | PersistComposerDraftEffect (id, draft) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"persist-composer-draft\",\"text\":"
    ^ Lui_wire.quoted draft ^ "}"
  | PresentAccountProfileEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"present-account-profile\",\"text\":\"\"}"
  | PresentJournalCalendarEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"present-journal-calendar\",\"text\":\"\"}"
  | PresentAttachmentEffect (id, kind) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"present-attachment\",\"text\":" ^ Lui_wire.quoted kind
    ^ "}"
  | PresentBotAttachmentEffect (id, kind, route) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "present-bot-attachment";
      "text", `String kind; "metadata", `String route])
  | PresentAssetEffect (id, title, asset_type, local_path) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"present-asset\",\"text\":\"\",\"metadata\":"
    ^ Lui_wire.quoted
        (encode_asset_presentation title asset_type local_path)
    ^ "}"
  | PresentPageShareEffect (id, text, paths) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"present-page-share\",\"text\":" ^ Lui_wire.quoted text
    ^ ",\"metadata\":"
    ^ Lui_wire.quoted (encode_string_vector paths)
    ^ "}"
  | SetPageFavoriteEffect (id, uuid, favorite) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"set-page-favorite\",\"text\":" ^ Lui_wire.quoted uuid
    ^ ",\"value\":" ^ (if favorite then "1" else "0") ^ "}"
  | DeletePageEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"delete-page\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | DeleteBlockEffect (id, uuid, cursor) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "delete-block";
      "text", `String uuid; "value", `Int cursor])
  | PushPreferenceEffect (id, preferences) ->
    let payload = Yojson.Basic.to_string (`Assoc ["enabled", `Bool preferences.enabled;
      "comments", `Bool preferences.comments; "reactions", `Bool preferences.reactions]) in
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "push-preference";
      "text", `String payload])
  | BotsEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "bots"; "text", `String payload;
      "metadata", `String (Option.fold ~none:"" ~some:Model.visible_bot_route model)])
  | PersistBotDraftEffect (id, route, draft) ->
    let command = Yojson.Basic.to_string (`Assoc ["route", `String route; "path", `String route;
      "method", `String "DRAFT"; "body", draft]) in
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "persist-bot-draft"; "text", `String command])
  | BotsSyncEffect (id, reason) ->
    let fields = match reason with
      | Bot_store.Account -> []
      | Bot_store.Open_thread route -> ["route", `String route; "openThread", `Bool true]
      | Bot_store.Foreground route -> ["route", `String route; "follow", `Bool true]
      | Bot_store.Agents route -> ["route", `String route; "agents", `Bool true]
      | Bot_store.Session_page (route, needs, query, cursor) ->
        ["route", `String route; "sessionQuery", `String query; "sessionNeeds", `Bool needs;
          "cursor", Option.fold ~none:`Null ~some:(fun id -> `String id) cursor]
      | Bot_store.Attachment (route, id, name) ->
        ["route", `String route; "attachmentId", `String id; "attachmentName", `String name]
      | Bot_store.Changed (bot, thread) ->
        ["botId", `String bot; "sessionId", Option.fold ~none:`Null ~some:(fun id -> `String id) thread]
      | Bot_store.History (route, cursor) -> ["route", `String route; "before", Bot_store.seq_json cursor] in
    let route = Option.fold ~none:"" ~some:Model.visible_bot_route model in
    let payload = Yojson.Basic.to_string (`Assoc (["id", `Int id; "directRoute", `String route] @ fields)) in
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "bots-sync"; "text", `String payload])
  | CollaborationEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "collaboration"; "text", `String payload])
  | PdfAnnotationEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "pdf-annotation"; "text", `String payload])
  | ResultViewEffect (id, _, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "result-view"; "text", `String payload])
  | FlashcardDeckEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "flashcard-deck"; "text", `String payload])
  | SetJournalTitleFormatEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "set-journal-title-format"; "text", `String payload])
  | LoadPropertyValuesEffect (id, _, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "load-property-values"; "text", `String payload])
  | LoadResultRowsEffect (id, _, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "load-result-rows"; "text", `String payload])
  | NodePropertyEffect (id, _, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "node-property"; "text", `String payload])
  | SyncNowEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"sync-now\",\"text\":\"\"}"
  | SyncPendingEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"sync-pending\",\"text\":\"\"}"
  | SetOutlinerTaskStatusEffect (id, block_id, status) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"set-outliner-task-status\",\"text\":"
    ^ Lui_wire.quoted block_id ^ ",\"metadata\":"
    ^ Lui_wire.quoted (encode_task_status status)
    ^ "}"
  | SetOutlinerTaskPriorityEffect (id, block_id, priority) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "set-outliner-task-priority";
      "text", `String block_id; "metadata", `String (Option.fold ~none:"null" ~some:encode_task_status priority)])
  | LoadPageReferencesEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"load-page-references\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | HydrateOutlinerRowsEffect (id, ids) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"hydrate-outliner-rows\",\"text\":"
    ^ Lui_wire.quoted (Yojson.Basic.to_string (`List (List.map (fun id -> `String id) ids))) ^ "}"
  | LoadSearchPageEffect (id, query, offset) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "load-search-page";
      "text", `String query; "value", `Int offset])
  | MaintainSearchIndexEffect (id, graph_id) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"maintain-search-index\",\"text\":"
    ^ Lui_wire.quoted graph_id ^ "}"
  | SearchNodesEffect (id, query) ->
    let day = Option.bind model (fun current ->
      if current.journal_title_format <> Journal.default_format then None else
      let current_year = Cache_model.journal_day_for_ms (Session_types.now_ms ()) / 10000 in
      Localization.journal_day_of_title ~language:current.language ~system_language:current.system_language ~current_year query) in
    Yojson.Basic.to_string (`Assoc (["id", `Int id; "kind", `String "search-nodes"; "text", `String query]
      @ Option.fold ~none:[] ~some:(fun day -> ["value", `Int day]) day))
  | TapOutlinerBlockEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"tap-outliner-block\",\"text\":" ^ Lui_wire.quoted uuid
    ^ "}"
  | EditorOutlinerEventEffect (id, payload) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "editor-outliner-event"; "text", `String payload])
  | PasteOutlinerTextEffect (id, uuid, title, caret) ->
    Yojson.Basic.to_string (`Assoc ["id", `Int id; "kind", `String "paste-outliner-text";
      "text", `String title; "uuid", `String uuid; "value", `Int caret])
  | (ChangeOutlinerTextEffect (id, uuid, title, caret)
    | ComposeOutlinerTextEffect (id, uuid, title, caret)) as input ->
    let kind = match input with
      | ComposeOutlinerTextEffect _ -> "compose-outliner-text"
      | _ -> "change-outliner-text" in
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":" ^ Lui_wire.quoted kind ^ ",\"text\":"
    ^ Lui_wire.quoted title ^ ",\"uuid\":" ^ Lui_wire.quoted uuid
    ^ ",\"value\":" ^ string_of_int caret ^ "}"
  | ReturnOutlinerEditorEffect (id, uuid, title, caret) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"return-outliner-editor\",\"text\":"
    ^ Lui_wire.quoted title ^ ",\"uuid\":" ^ Lui_wire.quoted uuid
    ^ ",\"value\":" ^ string_of_int caret ^ "}"
  | BackspaceOutlinerEditorEffect (id, uuid, title, selection_length) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"backspace-outliner-editor\",\"text\":"
    ^ Lui_wire.quoted title ^ ",\"uuid\":" ^ Lui_wire.quoted uuid
    ^ ",\"value\":" ^ string_of_int selection_length ^ "}"
  | MoveOutlinerCaretEffect (id, uuid, caret) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"move-outliner-caret\",\"text\":\"\",\"uuid\":"
    ^ Lui_wire.quoted uuid ^ ",\"value\":" ^ string_of_int caret ^ "}"
  | ToggleOutlinerCollapsedEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"toggle-outliner-collapsed\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | LongPressOutlinerBlockEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"long-press-outliner-block\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | DropOutlinerBlocksEffect (id, target_uuid, placement) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"drop-outliner-blocks\",\"text\":"
    ^ Lui_wire.quoted target_uuid ^ ",\"metadata\":"
    ^ Lui_wire.quoted placement ^ "}"
  | OutlinerToolbarEffect (id, action) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"outliner-toolbar\",\"text\":" ^ Lui_wire.quoted action
    ^ "}"
  | ChooseOutlinerAutocompleteEffect (id, value) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"choose-outliner-autocomplete\",\"text\":"
    ^ Lui_wire.quoted value ^ "}"
  | ConfirmOutlinerDeleteEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"confirm-outliner-delete\",\"text\":\"\"}"
  | SaveOutlinerEditingEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"save-outliner-editing\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | CancelOutlinerEditingEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"cancel-outliner-editing\",\"text\":\"\"}"
  | OpenSearchResultEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"open-search-result\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | OpenAppNodeEffect (id, uuid) | OpenSearchNodeEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"open-node\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | CloseAppNodeEffect (id, uuid) | CloseSearchNodeEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"close-node\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | AddRootBlockEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"add-root-block\",\"text\":"
    ^ Lui_wire.quoted uuid ^ "}"
  | SelectSidebarPageEffect (id, uuid) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"select-sidebar-page\",\"text\":" ^ Lui_wire.quoted uuid
    ^ "}"
  | ClearSelectedPageEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"clear-selected-page\",\"text\":\"\"}"
  | LoadOlderJournalsEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"load-older-journals\",\"text\":\"\"}"
  | LoadFlashcardsEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"load-flashcards\",\"text\":\"\"}"
  | ReviewFlashcardEffect (id, uuid, rating) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"review-flashcard\",\"text\":" ^ Lui_wire.quoted rating
    ^ ",\"uuid\":" ^ Lui_wire.quoted uuid ^ "}"
  | RefreshGraphsEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"refresh-graphs\",\"text\":\"\"}"
  | OpenGraphEffect (id, graph_id) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"open-graph\",\"text\":"
    ^ Lui_wire.quoted graph_id ^ "}"
  | UnlockGraphEffect (id, password) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"unlock-graph\",\"text\":"
    ^ Lui_wire.quoted password ^ "}"
  | CreateGraphEffect (id, name, is_encrypted, password) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"create-graph\",\"text\":"
    ^ Lui_wire.quoted name ^ ",\"value\":"
    ^ (if is_encrypted then "1" else "0")
    ^ ",\"metadata\":" ^ Lui_wire.quoted password ^ "}"
  | DeleteLocalGraphEffect (id, graph_id) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"delete-local-graph\",\"text\":"
    ^ Lui_wire.quoted graph_id ^ "}"
  | SaveSettingsEffect (id, settings) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"save-settings\",\"text\":"
    ^ Lui_wire.quoted (encode_settings settings) ^ "}"
  | ExportGraphDatabaseEffect id ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"export-graph-database\",\"text\":\"\"}"
  | OpenExternalURLEffect (id, url) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"open-external-url\",\"text\":" ^ Lui_wire.quoted url
    ^ "}"
  | RefreshRuntimeLogEffect (id, source, errors_only, newest_first) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"refresh-runtime-log\",\"text\":"
    ^ Lui_wire.quoted source ^ ",\"value\":"
    ^ string_of_int
        ((if errors_only then 1 else 0) + if newest_first then 2 else 0)
    ^ "}"
  | CopyRuntimeLogEffect (id, records) ->
    "{\"id\":" ^ string_of_int id
    ^ ",\"kind\":\"copy-runtime-log\",\"text\":"
    ^ Lui_wire.quoted (encode_runtime_log_records records) ^ "}"
  | ReportErrorEffect (id, message) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"report-error\",\"text\":" ^ Lui_wire.quoted message ^ "}"
  | SignInEffect (id, payload) ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"sign-in\",\"text\":" ^ Lui_wire.quoted payload ^ "}"
  | SignOutEffect id ->
    "{\"id\":" ^ string_of_int id ^ ",\"kind\":\"sign-out\",\"text\":\"\"}"

let encode_effect_dispatch ?model eff patch =
  "{\"effect\":" ^ encode_effect ?model eff ^ ",\"patch\":"
  ^ Lui_wire.quoted patch ^ "}"

let search_index_source = ref (fun () -> None)
let set_search_index_source source = search_index_source := source

let take_effect () =
  let current = App.model (app ()) in
  let () =
    if current.pending_effects = [] && current.in_flight_effects = [] then
      match !search_index_source () with
      | Some graph_id when current.selected_graph_id = Some graph_id ->
        ignore (flush_action (Model.RequestSearchIndexMaintenance graph_id))
      | _ -> () in
  let effects = (App.model (app ())).pending_effects in
  let independent = function
    | Model.HydrateOutlinerRowsEffect _ | Model.PersistUISessionEffect _ | Model.BotsSyncEffect _ -> true
    | _ -> false in
  let urgent = List.exists (fun eff ->
    not (independent eff) && not (debounced_query eff)
    && (match eff with Model.SaveOutlinerEditingEffect _ -> false | _ -> true)) effects in
  let now = Unix.gettimeofday () in
  let remaining eff =
    let waits = match eff with Model.SaveOutlinerEditingEffect _ -> true | _ -> debounced_query eff && not urgent in
    if waits then max 0. (Option.value ~default:now
      (Hashtbl.find_opt effect_deadlines (Model.effect_id eff)) -. now)
    else 0. in
  let background = function
    | Model.SyncPendingEffect _ | Model.BotsSyncEffect _ -> true
    | _ -> false in
  let ready eff = remaining eff <= 0. in
  match effects with
  | [] -> ""
  | _ ->
    let picked =
      match List.find_opt (fun eff -> not (background eff) && ready eff) effects with
      | Some _ as found -> found
      | None -> List.find_opt ready effects in
    match picked with
    | Some eff ->
      let patch = flush_action (Model.DequeueEffect (Model.effect_id eff)) in
      encode_effect_dispatch ~model:current eff patch
    | None ->
      let delay = List.fold_left (fun delay eff -> min delay (remaining eff)) 0.2 effects in
      Printf.sprintf "{\"waitMs\":%d}" (max 1 (int_of_float (ceil (delay *. 1000.))))

let resolve_effect id succeeded message =
  flush_action (Model.ResolveEffect (id, succeeded, message))

let initial_authentication_state authentication_code =
  match authentication_code with
  | 1 -> "signedOut"
  | 2 -> "signingIn"
  | 3 -> "signedIn"
  | 4 -> "signingOut"
  | _ -> "restoring"

let backend host_profile =
  {
    backend_profile = host_profile;
    apply_batch =
      (fun batch ->
         patch_batches := batch :: !patch_batches;
         true);
  }

let start_application application =
  Hashtbl.clear effect_deadlines;
  current_app := Some application;
  ignore (Lui_app.start application);
  ignore (Lui_app.flush application);
  take_patch ()

let initialize platform_code host_code authentication_code =
  patch_batches := [];
  let authentication_state =
    initial_authentication_state authentication_code
  in
  start_application
    (App.create_with_authentication
       (backend
          (profile (operating_system platform_code) (host_kind host_code)))
       authentication_state)

let linked () = true

let press node = flush_event (Press node)

let appear node = flush_event (Appear node)

let long_press node = flush_event (LongPress node)

let text_changed node text = flush_event (TextChanged (node, text))

let submit node = flush_event (Submit node)

let toggle_changed node checked = flush_event (ToggleChanged (node, checked))

let change node = flush_event (Change node)

let value_changed node value = flush_event (ValueChanged (node, value))

let dismiss node = flush_event (Dismiss node)

let double_press node = flush_event (DoublePress node)

let picked node payload = flush_event (Picked (node, payload))

let visible_range node first last =
  flush_event (VisibleRange (node, first, last))

let scroll_completed node token outcome =
  flush_event (ScrollCompleted (node, token, outcome))

let extension_event node identifier name text value =
  let open Lui_protocol in
  let values =
    match identifier, name with
    | "bottom-tab-strip", "select" -> ["index", IntValue value]
    | "native-pdf-workspace", "event" -> ["payload", StringValue text]
    | "outliner-block-row", "set-priority" -> ["priority", StringValue text]
    | ("outliner-block-row" | "outliner-block-content"), "set-status" -> ["uuid", StringValue text; "count", IntValue value]
    | "outliner-block-row", "drop" -> ["uuid", StringValue text; "placement", StringValue
        (match value with 0 -> "before" | 1 -> "inside" | _ -> "after")]
    | "outliner-block-row", "edit" when value >= 0 ->
      ["uuid", StringValue text; "caret-utf16-offset", IntValue value]
    | ("outliner-block-row" | "outliner-block-content"), "menu-action" -> ["payload", StringValue text]
    | "native-outliner-selection-toolbar", ("perform-action" | "select-status") -> ["value", StringValue text]
    | "outliner-block-row", _ -> ["uuid", StringValue text]
    | "outliner-block-content", "open-node"
    | "outliner-block-content", "drag-start"
    | ("outliner-block-content" | "outliner-row-swipe"), "toggle-selection"
    | "outliner-block-content", "edit" ->
      [ "uuid", StringValue text ]
    | "outliner-block-content", "drop" ->
      [
        "uuid", StringValue text;
        ( "placement",
          StringValue
            (match value with
             | 0 -> "before"
             | 1 -> "inside"
             | _ -> "after") );
      ]
    | _, "paste-content" -> ["value", StringValue text]
    | _, ("text-change" | "composing-text-change" | "paste" | "return") ->
      [
        "title", StringValue text;
        "caret-utf16-offset", IntValue value;
      ]
    | _, "backspace" ->
      [ "title", StringValue text; "selection-length", IntValue value ]
    | _, "caret-change" -> [ "caret-utf16-offset", IntValue value ]
    | "native-bot-composer", "caret" ->
      ["offset", IntValue (Option.value ~default:0 (int_of_string_opt text))]
    | "bot-time-picker", "choose" ->
      ["hour", IntValue (Option.value ~default:0 (int_of_string_opt text)); "minute", IntValue value]
    | "native-bot-composer", "change" -> ["value", StringValue text; "offset", IntValue value]
    | "native-property-date", "change"
    | "native-task-date-sheet", ("choose" | "submit") -> ["value", StringValue text]
    | _, "query-changed" -> [ "query", StringValue text ]
    | "native-table-viewport", "viewport-changed" ->
      ["offset", IntValue (Option.value ~default:0 (int_of_string_opt text)); "width", IntValue value]
    | "native-navigation-stack", "viewport-changed" -> [ "width", IntValue value ]
    | _, "back" -> [ "count", IntValue value ]
    | _ -> []
  in
  let value_map =
    List.fold_left
      (fun acc (key, value) -> Lui_protocol.String_map.add key value acc)
      Lui_protocol.String_map.empty values
  in
  flush_event (ExtensionEvent (node, identifier, name, value_map))

let dispose () =
  patch_batches := [];
  ignore (Lui_app.dispose (app ()));
  current_app := None;
  take_patch ()

let root_node () = Lui_app.root_node (app ())

let resync () =
  Lui_wire.encode_batch (Lui_runtime.resync_batch (Lui_app.runtime (app ())))

let () =
  Callback.register "logseq_lui_init" initialize;
  Callback.register "logseq_lui_appear" appear;
  Callback.register "logseq_lui_press" press;
  Callback.register "logseq_lui_long_press" long_press;
  Callback.register "logseq_lui_text_changed" text_changed;
  Callback.register "logseq_lui_submit" submit;
  Callback.register "logseq_lui_toggle_changed" toggle_changed;
  Callback.register "logseq_lui_change" change;
  Callback.register "logseq_lui_value_changed" value_changed;
  Callback.register "logseq_lui_dismiss" dismiss;
  Callback.register "logseq_lui_double_press" double_press;
  Callback.register "logseq_lui_picked" picked;
  Callback.register "logseq_lui_visible_range" visible_range;
  Callback.register "logseq_lui_scroll_completed" scroll_completed;
  Callback.register "logseq_lui_extension_event" extension_event;
  Callback.register "logseq_lui_dispose" dispose;
  Callback.register "logseq_lui_resync" resync;
  Callback.register "logseq_lui_root_node" root_node;
  Callback.register "logseq_lui_take_effect" take_effect;
  Callback.register "logseq_lui_resolve_effect" resolve_effect;
  Callback.register "logseq_lui_apply_snapshot" apply_response;
  Callback.register "logseq_lui_complete_effect_with_response" complete_effect_with_response;
  Callback.register "logseq_lui_apply_host_update" apply_host_update
