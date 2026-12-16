let tr (current : Model.logseq_model) value =
  Localization.translate ~language:current.language ~system_language:current.system_language value

let tr_named current source name =
  String_kit.replace (tr current source) ~match_:"{1}" ~replacement:name

let journal_display_title (current : Model.logseq_model) day title =
  match day with
  | Some day when Journal.valid_day day ->
    Journal.int_to_journal_title day current.journal_title_format
  | _ -> title

let journal_heading_label current title = tr_named current "Open {1}" title

let property_title current ~attr ~title =
  if attr = "block/title" || (attr = "block/tags" && title = "Set tags") then tr current title
  else title

open Lui_protocol

let dark_background = function "black" -> "#000000" | _ -> "#002D38"
let main_background theme = Lui_ui.Adaptive { light = "#FCFCFC"; dark = dark_background theme }
let grouped_row_background = Lui_ui.Adaptive { light = "#FFFFFF"; dark = "#FFFFFF14" }
let dark_accent = "#9BD3D4"

let sheet ~model_source ?height ?style_class ?detents ?detents_signal ?accessibility_identifier
    ?on_dismiss ~title ?title_signal children : Lui_elements.t =
  let content = Lui_elements.sheet ?height ?style_class ?detents ?detents_signal
    ?accessibility_identifier ?on_dismiss ~title ?title_signal children in
  Lui_elements.custom (fun context parent ->
    match Lui_ui.profile context with
    | { profile_os = IOS; profile_host = SwiftUIHost } ->
      (* The Apple modal host reads theme tokens from the sheet's ancestors. *)
      let accent = Lui_ui.Fixed "#037DBA" in
      let list_sheet = Option.fold ~none:false
        ~some:(fun style -> List.mem "navigation-list" (String.split_on_char ' ' style)) style_class in
      let theme = Signal.map (fun (model : Model.logseq_model) -> model.dark_theme) model_source in
      let tokens = Signal.map (fun theme ->
        let background = Lui_ui.Adaptive
          { light = "#F2F2F7"; dark = if theme = "black" then "#1C1C1E" else dark_background theme } in
        [
          "background", background;
          "surface", (if list_sheet then grouped_row_background else background);
          "card", grouped_row_background;
          "input", grouped_row_background;
          "primary", accent;
          "input-focus", accent;
        ]) theme in
      Lui_elements.mount context ?parent
        (Lui_elements.themed ~tokens_signal:tokens (Lui_elements.stack [content]))
    | { profile_os = AndroidOS; profile_host = KotlinHost } ->
      let tokens = Signal.map (fun (model : Model.logseq_model) ->
        if model.dark_theme = "black" then [
          "background", Lui_ui.Adaptive { light = "#FCFCFC"; dark = "#1C1C1E" };
          "surface", Lui_ui.Adaptive { light = "#FFFFFF"; dark = "#2E2E30" };
          "card", Lui_ui.Adaptive { light = "#FFFFFF"; dark = "#2E2E30" };
        ] else []) model_source in
      Lui_elements.mount context ?parent
        (Lui_elements.themed ~tokens_signal:tokens (Lui_elements.stack [content]))
    | _ -> Lui_elements.mount context ?parent content)

let node_icon (current : Model.logseq_model) uuid =
  Option.value ~default:"" (String_map.find_opt uuid current.node_icons)

let outliner_node_icon current (row : Model.outline_row) =
  if row.row_is_embed then {|{"type":"tabler-icon","id":"arrow-narrow-right"}|}
  else node_icon current row.row_uuid

let node_icon_view ?(muted = false) ~size source : Lui_elements.t =
  Lui_elements.if_ ~test:(Signal.map (fun value -> value <> "") source)
    (Lui_elements.custom (fun context parent ->
      let node = Lui_ui.extension context "node-icon" in
      Lui_elements.attach context parent node;
      Lui_ui.extension_property_signal context node "payload" (Signal.map (fun value -> StringValue value) source);
      Lui_ui.extension_property context node "size" (IntValue size);
      Lui_ui.extension_property context node "muted" (BoolValue muted);
      node))

let string_wire_value value = StringValue value
let int_wire_value value = IntValue value
let bool_wire_value value = BoolValue value
let outliner_row_completed_ (row : Model.outline_row) =
  match row.row_status with
  | Some status ->
    (match status.ident with
     | Some ident ->
       String.ends_with ~suffix:".done" ident
       || String.ends_with ~suffix:".canceled" ident
     | None -> false)
  | None -> false

let outliner_row_id_wire_value (row : Model.outline_row) =
  StringValue row.row_uuid

let outliner_row_completed_wire_value row =
  BoolValue (outliner_row_completed_ row)

let extension_string values name =
  match String_map.find_opt name values with
  | Some (StringValue value) -> value
  | _ -> ""

let filter_search_field ~model_source ?grow ?padding_horizontal ?container_relative_frame
    ?(autofocus = false) ?disabled_signal ~text_signal ~placeholder ~label:field_label
    ~accessibility_identifier ~on_input:change () : Lui_elements.t =
  let open Lui_elements in
  custom (fun context parent ->
    match Lui_ui.profile context with
    | { profile_os = AndroidOS; profile_host = KotlinHost } ->
      let field = custom (fun context parent ->
        let node = Lui_ui.extension context "filter-search-field" in
        attach context parent node;
        Lui_ui.extension_property context node "autofocus" (BoolValue autofocus);
        (match disabled_signal with
         | Some source -> Lui_ui.extension_property_signal context node "disabled"
             (Signal.map (fun value -> BoolValue value) source)
         | None -> Lui_ui.extension_property context node "disabled" (BoolValue false));
        List.iter (fun (name, value) -> Lui_ui.extension_property context node name (StringValue value))
          ["clear-title", tr (sample model_source) "Clear"; "identifier", accessibility_identifier;
           "label", field_label; "placeholder", placeholder];
        Lui_ui.extension_property_signal context node "query" (Signal.map (fun value -> StringValue value) text_signal);
        Lui_ui.on_event context node (function
          | ExtensionEvent (_, _, "query-changed", values) -> change (extension_string values "query")
          | _ -> ());
        node) in
      mount context ?parent (box ?grow ?padding_horizontal ?container_relative_frame [field])
    | _ ->
      mount context ?parent (search_field ?grow ?padding_horizontal ?container_relative_frame
        ~autofocus ?disabled_signal ~text_signal ~placeholder ~label:field_label
        ~accessibility_identifier ~on_input:change []))

let extension_int values name =
  match String_map.find_opt name values with
  | Some (IntValue value) -> value
  | _ -> 0

let navigation_path_depth path = List.length path

let handle_native_navigation_event input_event send =
  match input_event with
  | ExtensionEvent (_node, _identifier, "back", values) ->
    send (Model.BackAppNavigation (extension_int values "count"))
  | ExtensionEvent (_node, _identifier, "viewport-changed", values) ->
    send (Model.ApplyViewportWidth (extension_int values "width"))
  | ExtensionEvent (_node, _identifier, "dismiss-composer", _values) ->
    send Model.DismissComposer
  | _ -> true

let handle_native_search_event input_event send =
  match input_event with
  | ExtensionEvent (_node, _identifier, "present", _values) ->
    send Model.OpenSearch
  | ExtensionEvent (_node, _identifier, "back", values) ->
    send (Model.BackSearchNavigation (extension_int values "count"))
  | ExtensionEvent (_node, _identifier, "dismiss", _values) ->
    send Model.CloseSearch
  | ExtensionEvent (_node, _identifier, "query-changed", values) ->
    send (Model.ChangeSearchQuery (extension_string values "query"))
  | _ -> true


let handle_outliner_editor_event input_event block_id_source model_source send =
  match input_event with
  | ExtensionEvent (_node, _identifier, name, values) ->
    let uuid = Signal.sample block_id_source in
    if name = "paste-content" then
      send (Model.PasteOutlinerContent (uuid, extension_string values "value"))
    else if name = "paste" then
      send (Model.PasteOutlinerText (uuid, extension_string values "title", extension_int values "caret-utf16-offset"))
    else if name = "start-numbered-list" then
      send (Model.StartNumberedList (uuid, extension_string values "title", extension_int values "caret-utf16-offset"))
    else if name = "text-change" || name = "composing-text-change" then
      let title = extension_string values "title" in
      let caret = extension_int values "caret-utf16-offset" in
      send (if name = "composing-text-change" then Model.ComposeOutlinerText (uuid, title, caret)
            else Model.ChangeOutlinerText (uuid, title, caret))
    else if name = "toolbar-action" then
      let action = extension_string values "action" in
      if action = "indent" || action = "outdent" then (
        let title = extension_string values "title" in
        let caret = extension_int values "caret-utf16-offset" in
        let composing = String_map.find_opt "composing" values = Some (BoolValue true) in
        (match (Signal.sample model_source).Model.outliner_editing with
         | Some editing when editing.editing_uuid = uuid && editing.editing_title = title ->
           if editing.caret_utf16_offset <> caret then
             ignore (send (Model.MoveOutlinerCaret (uuid, caret)))
         | _ ->
           ignore (send (if composing then Model.ComposeOutlinerText (uuid, title, caret)
                         else Model.ChangeOutlinerText (uuid, title, caret))));
        send (Model.PerformOutlinerToolbarAction action))
      else true
    else if name = "return" then
      send
        (Model.ReturnOutlinerEditor
           ( uuid
           , extension_string values "title"
           , extension_int values "caret-utf16-offset" ))
    else if name = "backspace" then
      send
        (Model.BackspaceOutlinerEditor
           ( uuid
           , extension_string values "title"
           , extension_int values "selection-length" ))
    else if name = "caret-change" then
      send
        (Model.MoveOutlinerCaret
           (uuid, extension_int values "caret-utf16-offset"))
    else if name = "ime-dismissed" then
      send (Model.PerformOutlinerToolbarAction "hideKeyboard")
    else true
  | _ -> true

let optional_string value =
  match value with
  | Some current -> current
  | None -> ""

let outliner_row_youtube_target (row : Model.outline_row) =
  optional_string row.youtube_target_url

let outliner_row_asset_type (row : Model.outline_row) =
  optional_string row.asset_type

let outliner_row_local_path (row : Model.outline_row) =
  optional_string row.local_path


let outliner_row_uuid (row : Model.outline_row) = row.row_uuid

let request_node_action (current : Model.logseq_model) uuid =
  if current.search_open then Model.RequestSearchNode uuid
  else Model.RequestAppNode uuid

let handle_outliner_block_content_event input_event model_source send =
  match input_event with
  | ExtensionEvent (_node, _identifier, name, values) ->
    if name = "open-node" then begin
      let uuid = extension_string values "uuid" in
      let current = Signal.sample model_source in
      send (request_node_action current uuid)
    end
    else if name = "drag-start" then
      send (Model.BeginOutlinerDrag (extension_string values "uuid"))
    else if name = "toggle-selection" then
      send (Model.ToggleOutlinerSelection (extension_string values "uuid"))
    else if name = "drop" then
      send
        (Model.DropOutlinerBlocks
           ( extension_string values "uuid"
           , extension_string values "placement" ))
    else if name = "edit" then
      let uuid = extension_string values "uuid" in
      (match String_map.find_opt "caret-utf16-offset" values with
       | Some (IntValue caret) -> send (Model.BeginOutlinerEditAt (uuid, caret))
       | _ -> send (Model.BeginOutlinerEdit uuid))
    else true
  | _ -> true

let graph_label (current : Model.logseq_model) =
  match current.selected_graph with
  | Some graph_name -> graph_name
  | None -> tr current "No graph selected"

let displayed_sync_state (current : Model.logseq_model) : Model.sync_state =
  match current.pending_sync_error, current.sync_state with
  | Some detail, _ | None, FailedState detail ->
    if Model.sync_error_is_offline detail then OfflineState else FailedState detail
  | None, state -> state

let sync_work_pending (current : Model.logseq_model) =
  let is_capture = function
    | Model.SendCaptureEffect _ | SendTaggedCaptureEffect _ | SendTaskEffect _ | SendAssetEffect _ -> true
    | _ -> false in
  current.has_pending_semantic_operations || current.has_pending_sync_request
  || List.exists is_capture current.pending_effects
  || List.exists is_capture current.in_flight_effects

let sync_label (current : Model.logseq_model) =
  let source =
    match displayed_sync_state current with
    | OfflineState -> "Offline"
    | FailedState _ -> "Sync failed"
    | _ ->
      if sync_work_pending current then "Syncing"
      else
        (match current.sync_state with
         | SyncedState -> "Up to date"
         | _ -> "Syncing")
  in
  tr current source

let sync_indicator_label (current : Model.logseq_model) =
  let source =
    match displayed_sync_state current with
    | OfflineState -> "Not connected"
    | FailedState _ -> "Sync failed"
    | _ ->
      if sync_work_pending current then "Syncing"
      else
        (match current.sync_state with
         | SyncedState -> "Synced"
         | SyncingState -> "Syncing"
         | _ -> "Not connected")
  in
  tr current source

let sync_accessibility_identifier (current : Model.logseq_model) =
  match displayed_sync_state current with
  | FailedState _ -> "sync.failed"
  | OfflineState -> "sync.disconnected"
  | _ -> "sync.connected"

let sync_indicator_synced (current : Model.logseq_model) =
  current.authentication_state = "signedIn"
  && current.sync_state = SyncedState
  && not (sync_work_pending current)
  && current.pending_sync_error = None

let sync_indicator_foreground (current : Model.logseq_model) =
  if current.authentication_state <> "signedIn" then "muted-foreground"
  else if sync_indicator_synced current then "success-foreground"
  else "warning-foreground"

let sync_connection_label (current : Model.logseq_model) =
  tr current
    (match displayed_sync_state current with
     | OfflineState | FailedState _ -> "Disconnected"
     | _ -> "Connected")

let sync_pending_label (current : Model.logseq_model) =
  tr current
    (match displayed_sync_state current with
     | FailedState _ when current.pending_sync_error <> None -> "Not saved"
     | _ when sync_work_pending current -> "Waiting to save"
     | _ -> "Saved")

let sync_cursor_label (current : Model.logseq_model) =
  match current.applied_server_t with
  | Some cursor -> string_of_int cursor
  | None -> tr current "Unavailable"

let active_page_actions_visible_ (current : Model.logseq_model) =
  match Model.active_page current with
  | Some _ -> true
  | None -> false

let connection_settings_visible_ (current : Model.logseq_model) =
  not (active_page_actions_visible_ current)

let active_page_favorite_label (current : Model.logseq_model) =
  match Model.active_page current with
  | Some page ->
    if Model.page_is_favorite_ current page.uuid then "Unfavorite"
    else "Favorite"
  | None -> "Favorite"

let node_deletion_pending_ (current : Model.logseq_model) =
  current.pending_node_deletion <> None

let sign_out_pending_ (current : Model.logseq_model) =
  current.pending_sign_out

let sidebar_page_identifier (page : Model.sidebar_page) =
  "link.sidebar.page." ^ page.uuid

let sidebar_page_title current (page : Model.sidebar_page) =
  journal_display_title current page.page_journal_day page.title
let sidebar_graph_identifier (graph : Model.graph) = "menu.graph." ^ graph.id
let graph_title (graph : Model.graph) = graph.name

let sidebar_graph_selected_ (current : Model.logseq_model)
    (graph : Model.graph) =
  match current.selected_graph_id with
  | Some graph_id -> graph_id = graph.id
  | None -> false

let sidebar_graph_disabled_ (graph : Model.graph) = not graph.is_ready
let favorites_empty_ (current : Model.logseq_model) = current.favorites = []

let recent_pages_empty_ (current : Model.logseq_model) =
  current.recent_pages = []

let sidebar_favorites (current : Model.logseq_model) = current.favorites
let sidebar_recent_pages (current : Model.logseq_model) = current.recent_pages
let model_task_statuses (current : Model.logseq_model) = current.task_statuses

let model_outliner_autocomplete_candidates (current : Model.logseq_model) =
  current.outliner_autocomplete_candidates

let model_composer_assets (current : Model.logseq_model) =
  current.composer_assets

let model_language_choices (current : Model.logseq_model) =
  current.language_choices

let model_community_links (current : Model.logseq_model) =
  current.community_links

let model_graph_menu_open_ (current : Model.logseq_model) =
  current.graph_menu_open

let model_task_status_picker_open_ (current : Model.logseq_model) =
  current.task_status_picker_open

let model_attachment_picker_open_ (current : Model.logseq_model) =
  current.attachment_picker_open

let model_new_graph_name (current : Model.logseq_model) = current.new_graph_name

let model_new_graph_encrypted_ (current : Model.logseq_model) =
  current.new_graph_encrypted

let model_graph_password (current : Model.logseq_model) =
  current.graph_password

let model_graphs (current : Model.logseq_model) =
  let recent = Hashtbl.create 16 in
  List.iteri (fun index id -> Hashtbl.replace recent id index) current.recent_graph_ids;
  let local = Hashtbl.create 16 in
  List.iter (fun id -> Hashtbl.replace local id ()) current.local_graph_ids;
  let rank (graph : Model.graph) =
    (if Hashtbl.mem local graph.id then 0 else 1),
    Option.value ~default:max_int (Hashtbl.find_opt recent graph.id) in
  List.stable_sort (fun a b -> compare (rank a) (rank b)) current.graphs

let model_settings_language_menu_open_ (current : Model.logseq_model) =
  current.settings_language_menu_open

let model_settings_appearance_menu_open_ (current : Model.logseq_model) =
  current.settings_appearance_menu_open

let model_search_loading_ (current : Model.logseq_model) =
  current.search_loading

let model_search_query (current : Model.logseq_model) = current.search_query
let model_search_open_ (current : Model.logseq_model) = current.search_open
let model_settings_open_ (current : Model.logseq_model) = current.settings_open

let model_create_graph_open_ (current : Model.logseq_model) =
  current.create_graph_open

let model_graph_password_open_ (current : Model.logseq_model) =
  current.graph_password_open

let model_sync_details_open_ (current : Model.logseq_model) =
  current.sync_details_open

let journals_sidebar_selected_ (current : Model.logseq_model) =
  current.destination = JournalsDestination
  && current.selected_page = None

let flashcards_sidebar_selected_ (current : Model.logseq_model) =
  current.destination = FlashcardsDestination

let graphs_sidebar_selected_ (current : Model.logseq_model) =
  current.destination = GraphsDestination

let sidebar_page_selected_ (current : Model.logseq_model)
    (page : Model.sidebar_page) =
  current.destination = JournalsDestination
  && (match current.selected_page with
      | Some selected -> selected.uuid = page.uuid
      | None -> false)

let composer_collapsed_ (current : Model.logseq_model) =
  not current.composer_expanded

let composer_send_disabled_ (current : Model.logseq_model) =
  String_kit.is_blank current.composer_draft
  && current.composer_assets = []

let task_status_identifier (status : Model.task_status) =
  "button.task-status.option." ^ status.uuid

let task_status_title (status : Model.task_status) = status.title

let task_status_style (status : Model.task_status) =
  Task_status_style.style ~ident:status.ident ~icon_id:status.icon_id ~title:status.title

let task_status_icon_name status = Task_status_style.icon (task_status_style status)

let task_priority_icon_name (priority : Model.task_status) =
  let level = match priority.ident, priority.icon_id with
    | Some "logseq.property/priority.urgent", _ | _, Some "priorityLvlUrgent" -> "urgent"
    | Some "logseq.property/priority.high", _ | _, Some "priorityLvlHigh" -> "high"
    | Some "logseq.property/priority.medium", _ | _, Some "priorityLvlMedium" -> "medium"
    | _ -> "low" in
  "app:priority-" ^ level

let task_status_foreground (status : Model.task_status) =
  match status.icon_color with
  | Some color -> color
  | None -> "task-" ^ task_status_style status

let task_status_selected_ (current : Model.logseq_model) =
  current.selected_task_status <> None

let search_result_identifier (hit : Model.search_hit) =
  "search.result." ^ hit.hit_uuid

let search_result_title current (hit : Model.search_hit) =
  journal_display_title current hit.hit_journal_day hit.hit_title

let search_result_breadcrumb current (hit : Model.search_hit) =
  match hit.breadcrumbs with
  | [] -> hit.breadcrumb
  | pages -> String.concat " › " (List.map (sidebar_page_title current) pages)

let loaded_search_results (current : Model.logseq_model) =
  List.concat_map Fun.id (List.rev current.search_result_pages)

let page_search_results (current : Model.logseq_model) =
  List.filter (fun (hit : Model.search_hit) -> hit.is_page)
    (loaded_search_results current)

let block_search_results (current : Model.logseq_model) =
  List.filter (fun (hit : Model.search_hit) -> not hit.is_page)
    (loaded_search_results current)

let page_search_results_present_ (current : Model.logseq_model) =
  page_search_results current <> []

let block_search_results_present_ (current : Model.logseq_model) =
  block_search_results current <> []

let search_empty_state_present_ (current : Model.logseq_model) =
  (not current.search_loading) && current.search_result_count = 0

let search_results_present_ (current : Model.logseq_model) =
  current.search_result_count > 0

let search_result_status (current : Model.logseq_model) =
  if current.search_loading then "Searching…"
  else if current.effect_error <> None && current.search_result_count = 0 then ""
  else if not (Model.search_query_ready current.search_query) then ""
  else begin
    let total = current.search_result_count in
    string_of_int total ^ (if current.search_has_more then "+" else "")
    ^ (if total = 1 then " result" else " results")
  end

let search_result_context_present_ (hit : Model.search_hit) =
  not (String_kit.is_blank hit.breadcrumb)

let search_empty_message (current : Model.logseq_model) =
  if not (Model.search_query_ready current.search_query) then "Search your graph"
  else "No results"

let search_empty_supporting_message query =
  if not (Model.search_query_ready query) then
    "Find pages and blocks by title or content."
  else "Try a different keyword."

let outliner_row_identifier (row : Model.outline_row) =
  "outliner.block." ^ row.row_uuid

let outliner_row_breadcrumbs (row : Model.outline_row) = row.row_breadcrumbs
let outliner_row_tags (row : Model.outline_row) = row.tags

let outliner_row_action_identifier (row : Model.outline_row) =
  "outliner.block-action." ^ row.row_uuid

let outliner_row_title (row : Model.outline_row) = row.row_title
let outliner_row_indent (row : Model.outline_row) = row.depth * 22
let outliner_row_has_children (row : Model.outline_row) = row.has_children

let outliner_row_label_title (current : Model.logseq_model) (row : Model.outline_row) =
  if row.row_title = "" then tr current "Untitled block" else row.row_title

let outliner_row_zoom_label (current : Model.logseq_model) (row : Model.outline_row) =
  tr_named current "Zoom into {1}" (outliner_row_label_title current row)

let outliner_row_zoom_identifier (row : Model.outline_row) =
  "button.outliner.zoom." ^ row.row_uuid ^ "."
  ^ (if row.row_title = "" then "Untitled block" else row.row_title)

let outliner_row_action_label (current : Model.logseq_model)
    (row : Model.outline_row) =
  let template =
    if current.outliner_selected_block_ids = [] then "Edit block {1}"
    else "Select block {1}"
  in
  tr_named current template (outliner_row_label_title current row)

let outliner_row_collapse_label (current : Model.logseq_model)
    (row : Model.outline_row) =
  let template = if row.is_collapsed then "Expand {1}" else "Collapse {1}" in
  tr_named current template (outliner_row_label_title current row)

let outliner_row_collapse_glyph (row : Model.outline_row) =
  if row.is_collapsed then "›" else "⌄"

let outliner_collapse_icon_name collapsed =
  if collapsed then "app:chevron-right" else "app:chevron-down"

let outliner_collapse_identifier (row : Model.outline_row) =
  "button.outliner.collapse." ^ row.row_uuid

let row_editing_ (current : Model.logseq_model) (row : Model.outline_row) =
  match current.outliner_editing with
  | Some editing -> editing.editing_uuid = row.row_uuid
  | None -> false

let row_not_editing_ current row = not (row_editing_ current row)

let string_vector_contains_ values target =
  List.exists (fun (value : string) -> value = target) values

let row_selected_ (current : Model.logseq_model) (row : Model.outline_row) =
  string_vector_contains_ current.outliner_selected_block_ids row.row_uuid

let outliner_selection_active_ (current : Model.logseq_model) =
  current.outliner_selected_block_ids <> []
  || (current.destination = TasksDestination && current.tasks_selection_mode)

let outliner_selection_inactive_ (current : Model.logseq_model) =
  not (outliner_selection_active_ current)

let outliner_editor_active_ (current : Model.logseq_model) =
  outliner_selection_inactive_ current && current.outliner_editing <> None

let outliner_autocomplete_active_ (current : Model.logseq_model) =
  outliner_editor_active_ current
  &&
  (match current.outliner_autocomplete with
   | Some _ -> true
   | None -> false)

let outliner_autocomplete_identifier
    (candidate : Model.outliner_autocomplete_candidate) =
  "button.outliner.autocomplete." ^ string_of_int candidate.candidate_index

let outliner_autocomplete_label
    (candidate : Model.outliner_autocomplete_candidate) =
  candidate.candidate_label

let node_navigation_active_ (current : Model.logseq_model) =
  current.app_navigation_path <> []

let node_navigation_inactive_ (current : Model.logseq_model) =
  current.app_navigation_path = []

let journals_destination_ (current : Model.logseq_model) =
  current.destination = JournalsDestination

let tasks_destination_ (current : Model.logseq_model) =
  current.destination = TasksDestination

let flashcards_destination_ (current : Model.logseq_model) =
  current.destination = FlashcardsDestination

let graphs_destination_ (current : Model.logseq_model) =
  current.destination = GraphsDestination

let graph_selected_ (current : Model.logseq_model) =
  current.selected_graph_id <> None || current.selected_graph <> None

let graph_picker_visible_ (current : Model.logseq_model) =
  journals_destination_ current
  && (not current.graph_loading)
  && not (graph_selected_ current)

let graph_loading_visible_ (current : Model.logseq_model) =
  journals_destination_ current && current.graph_loading
  && current.outliner_rows = []

let graph_loading_message (current : Model.logseq_model) =
  if graph_selected_ current then "Loading journals" else "Loading graphs"

let selected_graph_local_ (current : Model.logseq_model) =
  match current.selected_graph_id with
  | Some graph_id -> Model.graph_local_ current graph_id
  | None -> false

let journal_route_active_ (current : Model.logseq_model) =
  journals_destination_ current && graph_selected_ current
  && ((not current.graph_loading) || current.outliner_rows <> [])
  && node_navigation_inactive_ current

let journal_root_visible_ (current : Model.logseq_model) =
  journal_route_active_ current && not current.search_open

let selected_page_present_ (current : Model.logseq_model) =
  current.selected_page <> None

let selected_page_absent_ (current : Model.logseq_model) =
  not (selected_page_present_ current)

let journal_home_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current && selected_page_absent_ current

let selected_page_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current && selected_page_present_ current

let selected_page_models (current : Model.logseq_model) =
  if selected_page_visible_ current then [ current ] else []

let selected_page_model_key (current : Model.logseq_model) =
  match current.selected_page with
  | Some page -> page.uuid
  | None -> ""

let journal_tree_retained_ (current : Model.logseq_model) =
  graph_selected_ current
  && ((not current.graph_loading) || current.outliner_rows <> [])

let older_journals_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current && current.has_older_journals
  && current.selected_page = None
  && not current.graph_loading
  && not (Model.load_older_journals_active_ current)

let journal_section_marker_for markers block_id =
  List.find_opt
    (fun (marker : Model.journal_section_marker) ->
      marker.block_id = block_id)
    markers

let outliner_journal_marker (current : Model.logseq_model)
    (row : Model.outline_row) =
  journal_section_marker_for current.outliner_section_markers row.row_uuid

let outliner_journal_heading_visible_ (current : Model.logseq_model) row =
  journal_root_visible_ current
  &&
  (match current.selected_page with
   | None -> outliner_journal_marker current row <> None
   | Some _ -> false)

let outliner_journal_divider_visible_ (current : Model.logseq_model) row =
  match outliner_journal_marker current row with
  | Some marker -> marker.has_divider
  | None -> false

let outliner_journal_title (current : Model.logseq_model) row =
  match outliner_journal_marker current row with
  | Some marker -> journal_display_title current row.Model.journal_day marker.section_title
  | None -> ""

let outliner_journal_page_id (current : Model.logseq_model) row =
  match outliner_journal_marker current row with
  | Some marker -> marker.page_id
  | None -> ""

let outliner_journal_button_identifier current row =
  "button.journal." ^ outliner_journal_page_id current row

let node_screen_visible_ (current : Model.logseq_model) =
  node_navigation_active_ current

let local_only_mode_ (current : Model.logseq_model) =
  current.authentication_state = "localOnly"

let selected_graph_local_only_ (current : Model.logseq_model) =
  match current.selected_graph_id with
  | Some id ->
    (match Model.graph_by_id current.graphs id with
     | Some graph -> graph.is_local_only
     | None -> false)
  | None -> false

let authentication_required_ (current : Model.logseq_model) =
  current.authentication_state = "signedOut"
  || current.authentication_state = "signingIn"

let authentication_screen_visible_ (current : Model.logseq_model) =
  authentication_required_ current && current.local_graph_ids = []

let primary_sidebar_button_visible_ (current : Model.logseq_model) =
  current.pdf_workspace = None
  && (not (node_screen_visible_ current))
  && (not (graph_loading_visible_ current))
  && (not (graph_picker_visible_ current))
  && (not current.search_open)
  && not (authentication_screen_visible_ current)

let sidebar_button_disabled_ ~allow_during_editing (current : Model.logseq_model) =
  (not current.sidebar_open)
  && ((not (primary_sidebar_button_visible_ current))
      || current.app_navigation_path <> []
      || (not allow_during_editing && outliner_editor_active_ current)
      || outliner_selection_active_ current)

let sidebar_drag_disabled_ current =
  sidebar_button_disabled_ ~allow_during_editing:false current

let connection_control_visible_ (current : Model.logseq_model) =
  (not current.search_open || current.search_navigation_path <> [])
  && (not (graph_picker_visible_ current))
  && not (authentication_screen_visible_ current)

let search_query_present_ (current : Model.logseq_model) =
  current.search_query <> ""

let bottom_chrome_presentation ?(primary_tabs = false) (current : Model.logseq_model) =
  if current.discussion_composition <> None then "comment-composer"
  else if current.search_open && current.search_navigation_path = [] then "hidden"
  else if outliner_selection_active_ current then "outliner-selection"
  else if outliner_editor_active_ current then "outliner-editor"
  else if
    (journals_destination_ current || (primary_tabs && graph_selected_ current))
    && (not current.search_open)
    && (not (graph_loading_visible_ current))
    && not (graph_picker_visible_ current)
  then
    if current.composer_expanded then "expanded-composer"
    else "capture-and-search"
  else "hidden"

let bottom_chrome_selection_ (current : Model.logseq_model) =
  bottom_chrome_presentation current = "outliner-selection"

let search_editor_active_ (current : Model.logseq_model) =
  current.search_open && current.search_navigation_path <> []
  && outliner_editor_active_ current

let bottom_chrome_editor_ (current : Model.logseq_model) =
  bottom_chrome_presentation current = "outliner-editor"

let composer_reference_active_ (current : Model.logseq_model) =
  current.composer_reference_query <> None

let bottom_chrome_expanded_composer_ ?primary_tabs (current : Model.logseq_model) =
  bottom_chrome_presentation ?primary_tabs current = "expanded-composer"

let bottom_chrome_capture_and_search_ ?primary_tabs (current : Model.logseq_model) =
  bottom_chrome_presentation ?primary_tabs current = "capture-and-search"

let bottom_chrome_occupies_layout_space_ (current : Model.logseq_model) =
  bottom_chrome_editor_ current

let active_node_projection (current : Model.logseq_model) =
  Model.last_opt current.node_routes

let node_projection_identifier (route : Model.node_projection) =
  route.node_uuid

let active_node_uuid (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_uuid
  | None -> ""

let active_node_breadcrumbs (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route when route.node_breadcrumbs <> [] -> route.node_breadcrumbs
  | Some route ->
    (match List.find_opt (fun (row : Model.outline_row) -> row.row_uuid = route.node_uuid) route.node_outliner_rows with
     | Some row -> row.row_breadcrumbs | None -> [])
  | None -> []

let active_node_has_breadcrumbs_ (current : Model.logseq_model) =
  active_node_breadcrumbs current <> []

let active_node_title (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> journal_display_title current route.node_journal_day route.node_title
  | None -> tr current "Untitled"

let selected_page_journal_day (current : Model.logseq_model) =
  match current.selected_page with
  | Some page ->
    (match current.selected_page_journal_day, page.page_journal_day with
      | (Some _ as day), _ | None, (Some _ as day) -> day
      | None, None ->
        match List.find_map (fun (row : Model.outline_row) ->
          if row.page_id = page.uuid then row.journal_day else None) current.outliner_rows with
        | Some _ as day -> day
        | None -> List.find_map (fun ((journal : Model.sidebar_page), day) ->
            if journal.uuid = page.uuid then Some day else None) current.empty_journals)
  | None -> None

let selected_page_title (current : Model.logseq_model) =
  match current.selected_page with
  | Some page -> journal_display_title current (selected_page_journal_day current) page.title
  | None -> ""

let outliner_scroll_identity (current : Model.logseq_model) =
  let graph = Option.value ~default:"local" current.selected_graph_id in
  let destination = match active_node_projection current, current.selected_page with
    | Some route, _ -> "node:" ^ route.node_uuid
    | None, Some page -> "page:" ^ page.uuid
    | None, None -> "journals" in
  graph ^ ":" ^ destination

let main_title (current : Model.logseq_model) =
  if tasks_destination_ current then tr current "Tasks"
  else if current.destination = NotificationsDestination && current.app_navigation_path = [] then tr current "Notifications"
  else if current.destination = FlashcardsDestination then tr current "Flashcards"
  else if current.destination = GraphsDestination then tr current "Graphs"
  else match Model.active_page current with
    | Some page when current.selected_page = Some page -> selected_page_title current
    | Some page -> sidebar_page_title current page
    | None -> ""

let current_content_active_ (current : Model.logseq_model) =
  match active_node_projection current with
  | Some _ -> true
  | None -> current.selected_page <> None

let current_content_is_tag_ (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_is_tag
  | None -> current.selected_page_is_tag

let current_content_is_property_ (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_is_property
  | None -> current.selected_page_is_property

let active_node_page_uuid (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_page_uuid
  | None ->
    (match current.selected_page with
     | Some page -> page.uuid
     | None -> "")

let active_node_related_rows (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_related_rows
  | None -> current.related_rows

let active_node_linked_reference_rows (current : Model.logseq_model) =
  match active_node_projection current with
  | Some route -> route.node_linked_reference_rows
  | None -> current.linked_reference_rows

let node_related_section_visible_ (current : Model.logseq_model) =
  current_content_active_ current
  && (not (current_content_is_tag_ current))
  && active_node_related_rows current <> []

let active_node_result_views (current : Model.logseq_model) =
  match active_node_projection current with
  | Some node -> node.node_result_views_json
  | None -> current.result_views_json

let node_tag_section_visible_ (current : Model.logseq_model) =
  current_content_active_ current && current_content_is_tag_ current

let node_tag_section_empty_ (current : Model.logseq_model) =
  node_tag_section_visible_ current && active_node_related_rows current = []

let node_linked_reference_section_visible_ (current : Model.logseq_model) =
  current_content_active_ current && active_node_linked_reference_rows current <> []

let page_content_ready_ (current : Model.logseq_model) =
  active_node_projection current <> None || current.selected_page_ready

let page_loading_visible_ (current : Model.logseq_model) =
  current_content_active_ current && not (page_content_ready_ current)
  && current.outliner_rows = [] && current.effect_error = None

let node_can_add_first_block_ (current : Model.logseq_model) =
  current_content_active_ current && page_content_ready_ current
  && current.outliner_rows = []
  && (not (current_content_is_tag_ current))
  && not (current_content_is_property_ current)
  && (match Model.active_page current with
      | Some page -> String.lowercase_ascii page.title <> "library"
      | None -> true)

let node_outliner_visible_ (current : Model.logseq_model) =
  current.outliner_rows <> []

let node_title_visible_ (current : Model.logseq_model) =
  page_content_ready_ current
  && (not (current_content_is_tag_ current))
  && (not
        (active_node_uuid current <> active_node_page_uuid current))

let main_can_add_first_block_ (current : Model.logseq_model) =
  journal_root_visible_ current && node_can_add_first_block_ current

let main_related_section_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current && node_related_section_visible_ current

let main_tag_section_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current && node_tag_section_visible_ current

let main_linked_reference_section_visible_ (current : Model.logseq_model) =
  journal_root_visible_ current
  && node_linked_reference_section_visible_ current

let outliner_row_has_breadcrumb_ (row : Model.outline_row) =
  row.row_breadcrumb <> ""

let outliner_row_breadcrumb (row : Model.outline_row) = row.row_breadcrumb

let outliner_row_structured_breadcrumb_ (row : Model.outline_row) =
  row.row_breadcrumbs <> []

let outliner_row_fallback_breadcrumb_ (row : Model.outline_row) =
  row.row_breadcrumbs = [] && outliner_row_has_breadcrumb_ row

let breadcrumb_identifier (breadcrumb : Model.sidebar_page) =
  "button.breadcrumb." ^ breadcrumb.uuid

let editing_title (current : Model.logseq_model) =
  match current.outliner_editing with
  | Some editing -> editing.editing_title
  | None -> ""

let editing_caret (current : Model.logseq_model) =
  match current.outliner_editing with
  | Some editing -> editing.caret_utf16_offset
  | None -> 0

let outliner_row_has_status_ (row : Model.outline_row) =
  row.row_status <> None

let outliner_row_status_title (row : Model.outline_row) =
  match row.row_status with
  | Some status -> status.title
  | None -> ""

let outliner_task_status_icon (row : Model.outline_row) =
  match row.row_status with
  | Some status -> task_status_icon_name status
  | None -> "app:task-todo"

let outliner_task_status_style_is_ (row : Model.outline_row) expected =
  match row.row_status with
  | Some status -> task_status_style status = expected
  | None -> expected = "todo"

let outliner_task_status_backlog_ row =
  outliner_task_status_style_is_ row "backlog"

let outliner_task_status_todo_ row =
  outliner_task_status_style_is_ row "todo"

let outliner_task_status_doing_ row =
  outliner_task_status_style_is_ row "doing"

let outliner_task_status_review_ row =
  outliner_task_status_style_is_ row "in-review"

let outliner_task_status_done_ row =
  outliner_task_status_style_is_ row "done"

let outliner_task_status_canceled_ row =
  outliner_task_status_style_is_ row "canceled"

let outliner_editor_task_label (current : Model.logseq_model) =
  let status =
    match current.outliner_editing with
    | Some editing ->
      (match Model.row_index current.outliner_rows editing.editing_uuid with
       | Some index -> (List.nth current.outliner_rows index).row_status
       | None -> None)
    | None -> None
  in
  match status with
  | Some status -> tr_named current "Task: {1}" status.title
  | None -> tr current "Task: None"

let outliner_row_has_tags_ (row : Model.outline_row) = row.tags <> []

let outliner_row_sync_failed_ (row : Model.outline_row) =
  row.sync_status = Some "failed"

let outliner_row_list_item_press_enabled_ host (row : Model.outline_row) =
  let uses_inline_pdf_button =
    row.is_asset
    && (List.mem (String.lowercase_ascii (outliner_row_asset_type row)) ["pdf"; "application/pdf"]
        || String.ends_with ~suffix:".pdf" (String.lowercase_ascii (outliner_row_local_path row))) in
  host <> KotlinHost || (not uses_inline_pdf_button && (row.is_asset || row.opens_as_page))

let outliner_tag_identifier (tag : Model.sidebar_page) =
  "button.block-tag." ^ tag.uuid

let outliner_tag_title (tag : Model.sidebar_page) = "#" ^ tag.title

let outliner_row_journal_ (current : Model.logseq_model) row =
  journal_root_visible_ current
  && outliner_journal_marker current row <> None

let composer_asset_title (asset : Model.composer_asset) = asset.title
let composer_asset_path (asset : Model.composer_asset) = asset.local_path

let composer_asset_identifier (asset : Model.composer_asset) =
  "composer.asset." ^ asset.uuid

let composer_assets_present_ (current : Model.logseq_model) =
  current.composer_assets <> []

(* Matches the platform image-asset policy: extensions the Apple backend can
   thumbnail through CGImageSource (including PDF and TIFF first pages). The
   Kotlin image codec cannot decode PDF or TIFF, so those fall back to the
   document tile there. *)
let composer_asset_is_image (context : Lui_ui.ui_context)
    (asset : Model.composer_asset) =
  let extension =
    match String.rindex_opt asset.local_path '.' with
    | Some index when index < String.length asset.local_path - 1 ->
      String.lowercase_ascii
        (String.sub asset.local_path (index + 1)
           (String.length asset.local_path - index - 1))
    | _ -> ""
  in
  let kotlin_image_codecs =
    Lui_ui.host context = Lui_protocol.KotlinHost
  in
  List.mem extension
    (if kotlin_image_codecs then
       [ "png"; "jpg"; "jpeg"; "gif"; "webp"; "bmp"; "wbmp"; "heic"; "heif"
       ; "avif" ]
     else
       [ "png"; "jpg"; "jpeg"; "gif"; "webp"; "bmp"; "wbmp"; "heic"; "heif"
       ; "avif"; "tif"; "tiff"; "pdf" ])

let asset_preview_ (current : Model.logseq_model) =
  current.asset_preview <> None

let asset_preview_path (current : Model.logseq_model) =
  match current.asset_preview with
  | Some preview -> preview.preview_path
  | None -> ""

let composer_expanded_ (current : Model.logseq_model) = current.composer_expanded
let composer_draft (current : Model.logseq_model) = current.composer_draft
let composer_autofocus_ (current : Model.logseq_model) = current.composer_autofocus

let outliner_task_status_option_identifier (status : Model.task_status) =
  "button.block-task-status-option."
  ^ (match status.ident with
      | Some ident -> ident
      | None -> status.uuid)

let first_flashcard (current : Model.logseq_model) =
  match current.flashcards with
  | card :: _ -> Some card
  | [] -> None

let flashcards_empty_ (current : Model.logseq_model) = current.flashcards = []
let flashcards_present_ (current : Model.logseq_model) = current.flashcards <> []

let flashcard_question (current : Model.logseq_model) =
  match first_flashcard current with
  | Some card ->
    if current.flashcard_cloze_revealed then card.question_revealed
    else card.question_hidden
  | None -> ""

let flashcard_remaining_label (current : Model.logseq_model) =
  string_of_int (List.length current.flashcards) ^ " remaining"

let flashcard_show_cloze_ (current : Model.logseq_model) =
  match first_flashcard current with
  | Some card -> card.has_cloze && not current.flashcard_cloze_revealed
  | None -> false

let flashcard_show_answer_ (current : Model.logseq_model) =
  match first_flashcard current with
  | Some card ->
    ((not card.has_cloze) || current.flashcard_cloze_revealed)
    && not current.flashcard_answer_revealed
  | None -> false

let flashcard_show_ratings_ (current : Model.logseq_model) =
  flashcards_present_ current && current.flashcard_answer_revealed

let visible_flashcard_answer_rows (current : Model.logseq_model) =
  if current.flashcard_answer_revealed then
    match first_flashcard current with
    | Some card -> card.answer_rows
    | None -> []
  else []

let flashcard_answer_rows_visible_ (current : Model.logseq_model) =
  visible_flashcard_answer_rows current <> []

let flashcard_answer_identifier (answer : Model.flashcard_answer_row) =
  "flashcard.answer." ^ string_of_int answer.answer_index

let flashcard_answer_text (answer : Model.flashcard_answer_row) =
  answer.answer_text

let graph_identifier (graph : Model.graph) = "graph." ^ graph.id
let graph_delete_identifier (graph : Model.graph) =
  "button.graph.delete." ^ graph.id

let graph_status_identifier (graph : Model.graph) =
  "graph.status." ^ graph.id

let graph_status_visible_ (graph : Model.graph) =
  graph.is_encrypted || not graph.is_ready

let graph_status_title (graph : Model.graph) =
  if graph.is_encrypted then "Encrypted"
  else "Graph is not ready for sync."

let graph_not_ready_ (graph : Model.graph) = not graph.is_ready

let graph_row_disabled_ (current : Model.logseq_model) (graph : Model.graph) =
  graph_not_ready_ graph || Model.graph_delete_active_ current graph.id

let graph_delete_active_ (current : Model.logseq_model) (graph : Model.graph) =
  Model.graph_delete_active_ current graph.id

let graph_row_local_ (current : Model.logseq_model) (graph : Model.graph) =
  Model.graph_local_ current graph.id

let graph_icon_name local (graph : Model.graph) =
  if local then "app:graph-local" else "app:graph-remote"

let sidebar_graph_icon_name (current : Model.logseq_model) (graph : Model.graph) =
  if graph.is_encrypted then "app:graph-locked"
  else graph_icon_name (Model.graph_local_ current graph.id) graph

let graph_shared_ (graph : Model.graph) =
  match graph.role with
  | Some role -> role <> "" && role <> "manager"
  | None -> false

let local_graphs (current : Model.logseq_model) =
  List.filter (fun (graph : Model.graph) ->
    (* Signed-out and local-only views hide the shared section, so downloaded
       shared graphs must surface under Local to stay openable/removable. *)
    (current.authentication_state = "signedOut" || local_only_mode_ current
     || not (graph_shared_ graph))
    && Model.graph_local_ current graph.id)
    (model_graphs current)

let remote_graphs (current : Model.logseq_model) =
  (* Remote and shared entries are unreachable while signed out or local-only;
     listing them only leads to unauthenticated open attempts. *)
  if current.authentication_state = "signedOut" || local_only_mode_ current then []
  else
    List.filter (fun (graph : Model.graph) ->
      not (graph_shared_ graph) && not (Model.graph_local_ current graph.id))
      (model_graphs current)

let shared_graphs (current : Model.logseq_model) =
  if current.authentication_state = "signedOut" || local_only_mode_ current then []
  else List.filter graph_shared_ (model_graphs current)

let utf8_length (value : string) =
  let rec loop index count =
    if index >= String.length value then count
    else
      loop (index + String_kit.utf8_sequence_length (Char.code value.[index]))
        (count + 1)
  in
  loop 0 0

let utf8_byte_index (value : string) chars =
  let rec loop index count =
    if count >= chars || index >= String.length value then index
    else
      loop (index + String_kit.utf8_sequence_length (Char.code value.[index]))
        (count + 1)
  in
  loop 0 0

(* Long titles must keep their differentiating suffix visible; tail
   truncation hides it. Middle-elide down to a fixed character budget. *)
let ellipsize_middle (title : string) (max_chars : int) =
  let length = utf8_length title in
  if length <= max_chars || max_chars < 10 then title
  else
    let head = utf8_byte_index title (max_chars - 9) in
    let tail = utf8_byte_index title (length - 8) in
    String.sub title 0 head ^ "…"
    ^ String.sub title tail (String.length title - tail)

let picker_graphs (current : Model.logseq_model) =
  List.filter (fun (graph : Model.graph) ->
    (current.authentication_state <> "signedOut" && not (local_only_mode_ current))
    || Model.graph_local_ current graph.id)
    (model_graphs current)

let shared_graphs_present_ current = shared_graphs current <> []

let local_graphs_empty_ (current : Model.logseq_model) =
  local_graphs current = []

let graphs_empty_ (current : Model.logseq_model) =
  if local_only_mode_ current then picker_graphs current = []
  else current.graphs = []
let graphs_present_ (current : Model.logseq_model) = not (graphs_empty_ current)

let remote_graphs_present_ (current : Model.logseq_model) =
  remote_graphs current <> []

let new_graph_name_empty_ (current : Model.logseq_model) =
  String_kit.is_blank current.new_graph_name

let graph_create_disabled_ (current : Model.logseq_model) =
  new_graph_name_empty_ current || Model.graph_create_active_ current
  || (not (local_only_mode_ current) && Model.graph_creation_password_invalid_ current)

let empty_graphs_loading_ (current : Model.logseq_model) =
  graphs_empty_ current && Model.graph_refresh_active_ current

let empty_graphs_refreshable_ (current : Model.logseq_model) =
  graphs_empty_ current && not (Model.graph_refresh_active_ current)

let graph_deletion_pending_ (current : Model.logseq_model) =
  current.pending_graph_deletion <> None

let graph_deletion_message (current : Model.logseq_model) =
  match current.pending_graph_deletion with
  | Some graph ->
    if graph.is_local_only then
      tr_named current "Delete \"{1}\" from this device?" graph.name
    else
      tr_named current "Delete the local copy of \"{1}\" from this device?" graph.name
  | None -> ""

let graph_deletion_detail (current : Model.logseq_model) =
  match current.pending_graph_deletion with
  | Some graph when graph.is_local_only ->
    tr current "This graph is stored only on this device. Deleting it permanently removes all pages and blocks."
  | _ ->
    tr current "Cloud copies are not deleted. Unsynced changes on this device will be lost."

let graph_password_empty_ (current : Model.logseq_model) =
  String_kit.is_blank current.graph_password

let graph_unlock_disabled_ (current : Model.logseq_model) =
  graph_password_empty_ current || Model.graph_unlock_active_ current

let effect_error_present_ (current : Model.logseq_model) =
  match current.effect_error with
  | Some message -> message <> ""
  | None -> false

let effect_error_message (current : Model.logseq_model) =
  match current.effect_error with
  | Some "network_unavailable" -> tr current "Offline"
  | Some message -> message
  | None -> ""

let graph_unlock_error_present_ (current : Model.logseq_model) =
  effect_error_present_ current

let graph_unlock_error_message (current : Model.logseq_model) =
  match effect_error_message current with
  | "authenticationFailure" -> tr current "Incorrect password."
  | _ -> tr current "Could not unlock the graph."

let global_effect_error_present_ (current : Model.logseq_model) =
  effect_error_present_ current
  && (not current.graph_password_open)
  && not (authentication_screen_visible_ current)
  &&
  (match current.sync_state with
   | FailedState _ -> false
   | _ -> true)

let graph_picker_error_reason (current : Model.logseq_model) =
  match current.effect_error with
  | Some reason -> Some reason
  | None ->
    (match current.sync_state with
     | FailedState reason -> Some reason
     | _ -> None)

let graph_picker_error_present_ (current : Model.logseq_model) =
  graph_picker_error_reason current <> None

let graphs_screen_error_visible_ (current : Model.logseq_model) =
  graph_picker_error_present_ current
  && not (global_effect_error_present_ current)

let error_separator reason =
  match String_kit.index_of ~sub:"\n" reason with
  | Some index -> index
  | None -> -1

let graph_picker_error_code (current : Model.logseq_model) =
  match graph_picker_error_reason current with
  | Some reason ->
    let separator = error_separator reason in
    if separator < 0 then "sync_failed" else String.sub reason 0 separator
  | None -> ""

let graph_picker_error_title (current : Model.logseq_model) =
  match graph_picker_error_code current with
  | "graph_discovery_failed" -> "Couldn't load graphs"
  | "graph_create_failed" -> "Couldn't create graph"
  | "graph_open_failed" -> "Couldn't open graph"
  | "graph_unlock_failed" -> "Couldn't unlock graph"
  | "graph_initial_upload_failed" -> "Couldn't upload graph"
  | "graph_key_provision_failed" -> "Couldn't prepare encryption"
  | "sync_failed" -> "Sync failed"
  | _ -> "Something went wrong"

let graph_picker_error_message (current : Model.logseq_model) =
  match graph_picker_error_reason current with
  | Some reason ->
    let separator = error_separator reason in
    if separator < 0 then reason
    else String.sub reason (separator + 1) (String.length reason - separator - 1)
  | None -> ""

let settings_main_visible_ (current : Model.logseq_model) =
  not current.runtime_log_open

let settings_spell_check (current : Model.logseq_model) = current.spell_check

let settings_auto_correction (current : Model.logseq_model) =
  current.auto_correction

let settings_base_url (current : Model.logseq_model) = current.base_url_draft

let settings_base_url_invalid_ (current : Model.logseq_model) =
  String.trim current.base_url_draft <> ""
  && not (Model.valid_base_url_ current.base_url_draft)

let settings_apply_disabled_ (current : Model.logseq_model) =
  not (Model.valid_base_url_ current.base_url_draft)

let settings_version (current : Model.logseq_model) = current.version
let settings_revision (current : Model.logseq_model) = current.revision

let settings_language_title (current : Model.logseq_model) =
  match
    Model.settings_language_by_id current.language_choices current.language
  with
  | Some choice -> tr current choice.title
  | None -> tr current "System"

let settings_language_choice_title (current : Model.logseq_model)
    (choice : Model.settings_language_choice) =
  tr current choice.title

let settings_language_choice_identifier
    (choice : Model.settings_language_choice) =
  "button.settings.language." ^ choice.id

let settings_community_link_title (current : Model.logseq_model)
    (link : Model.settings_community_link) =
  tr current link.title

let settings_community_link_identifier
    (link : Model.settings_community_link) =
  "link.settings.community." ^ link.id

let settings_community_link_needs_separator_ (current : Model.logseq_model)
    (link : Model.settings_community_link) =
  match Model.last_opt current.community_links with
  | Some final_link -> link.id <> final_link.id
  | None -> false

let runtime_log_visible_ (current : Model.logseq_model) =
  current.runtime_log_open

let runtime_log_level (record : Model.runtime_log_record) = record.level

let runtime_log_timestamp (record : Model.runtime_log_record) =
  record.timestamp

let runtime_log_message (record : Model.runtime_log_record) = record.message
let runtime_log_error_ (record : Model.runtime_log_record) =
  record.level = "ERROR"

let runtime_log_empty_ (current : Model.logseq_model) =
  current.runtime_log_records = []

let runtime_log_records (current : Model.logseq_model) =
  current.runtime_log_records

let runtime_log_record_identifier (record : Model.runtime_log_record) =
  record.id

let runtime_log_errors_label (current : Model.logseq_model) =
  if current.runtime_log_errors_only then "All" else "Errors only"

let runtime_log_order_label (current : Model.logseq_model) =
  tr current
    (if current.runtime_log_newest_first then "Oldest first" else "Newest first")

let runtime_log_source_label (current : Model.logseq_model) =
  tr current (if current.runtime_log_source = "ui" then "Core log" else "UI log")

let sync_error_present_ (current : Model.logseq_model) =
  if current.pending_sync_error <> None then true else
  match current.sync_state with
  | FailedState _ -> true
  | _ -> false

let sync_error_message (current : Model.logseq_model) =
  let message = match current.pending_sync_error with Some message -> message | None ->
    match current.sync_state with
    | FailedState reason -> reason
    | _ -> "" in
  if Model.sync_error_is_offline message then tr current "Offline" else message

let selected_page_content_title_visible_ (current : Model.logseq_model) =
  selected_page_present_ current
  && (not current.selected_page_is_tag)
  && page_content_ready_ current

let without_outliner_interaction (current : Model.logseq_model) =
  { current with
    outliner_selected_block_ids = [];
    outliner_selected_task_block_ids = [];
    outliner_editing = None;
    outliner_autocomplete = None;
    outliner_autocomplete_candidates = [];
  }

let navigation_root_model (current : Model.logseq_model) =
  (* Decide ownership before projecting away the active navigation path. *)
  let current =
    if journal_root_visible_ current
       || (tasks_destination_ current && node_navigation_inactive_ current && not current.search_open)
    then current
    else without_outliner_interaction current
  in
  { current with
    outliner_rows = (if current.node_routes = [] then current.outliner_rows else current.navigation_root_rows);
    node_routes = [];
    app_navigation_path = [];
    search_open = false;
    search_navigation_path = [];
  }

let cached_journal_section_markers =
  let last_rows = ref [] in
  let last_markers = ref [] in
  fun rows ->
    if rows == !last_rows then !last_markers
    else begin
      let markers = Model.journal_section_markers rows in
      last_rows := rows;
      last_markers := markers;
      markers
    end

let journal_navigation_model (current : Model.logseq_model) =
  let rows = current.journal_outliner_rows in
  let root =
    {
      current with
      destination = JournalsDestination;
      selected_page = None;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
      related_rows = [];
      linked_reference_rows = [];
      node_routes = [];
      app_navigation_path = [];
      search_open = false;
      search_navigation_path = [];
      outliner_rows = rows;
      outliner_section_markers = cached_journal_section_markers rows;
    }
  in
  if journal_home_visible_ current then root
  else without_outliner_interaction root

let node_route_model ~active (current : Model.logseq_model)
    (route : Model.node_projection) =
  let projected =
  {
    current with
    node_routes = [ route ];
    outliner_rows = route.node_outliner_rows;
    outliner_section_markers = [];
    outliner_selected_block_ids = route.node_outliner_selected_block_ids;
    outliner_selected_task_block_ids = route.node_outliner_selected_task_block_ids;
    outliner_editing = route.node_outliner_editing;
    outliner_autocomplete = route.node_outliner_autocomplete;
    outliner_autocomplete_candidates =
      route.node_outliner_autocomplete_candidates;
  }
  in
  let visible = active
    && (not current.search_open || current.search_navigation_path <> [])
    && Option.fold ~none:false
         ~some:(fun (last : Model.node_projection) -> last.node_uuid = route.node_uuid)
         (Model.last_opt current.node_routes)
  in
  if visible then projected else without_outliner_interaction projected

let app_navigation_depth (current : Model.logseq_model) =
  navigation_path_depth current.app_navigation_path

(* Navigation levels platform back should settle: pushed routes plus one
   extra for editing, selection, or a non-journal pane so shell-edge back
   reaches BackAppNavigation instead of leaving the app. *)
let app_back_depth (current : Model.logseq_model) =
  let depth = app_navigation_depth current in
  if (depth = 0 && current.destination <> JournalsDestination)
     || current.outliner_selected_block_ids <> []
     || current.outliner_editing <> None
  then depth + 1 else depth

let search_navigation_depth (current : Model.logseq_model) =
  navigation_path_depth current.search_navigation_path

let search_node_routes (current : Model.logseq_model) =
  if not current.search_open then []
  else begin
    let routes = current.node_routes in
    let start = min (app_navigation_depth current) (List.length routes) in
    Model.sub_list start (List.length routes) routes
  end

let active_route_only routes =
  match Model.last_opt routes with
  | Some route -> [ route ]
  | None -> []

let active_app_node_routes (current : Model.logseq_model) =
  active_route_only (Model.app_node_routes current)

let active_search_node_routes (current : Model.logseq_model) =
  active_route_only (search_node_routes current)

let kotlin_app_root_visible_ (current : Model.logseq_model) =
  (not current.search_open) && active_app_node_routes current = []

let kotlin_search_root_visible_ (current : Model.logseq_model) =
  current.search_open && active_search_node_routes current = []

let graph_picker_screen_visible_ (current : Model.logseq_model) =
  graph_picker_visible_ current
  && not (authentication_screen_visible_ current)

let authentication_signing_in_ (current : Model.logseq_model) =
  current.authentication_state = "signingIn" || Model.sign_in_active_ current

let authentication_error_present_ (current : Model.logseq_model) =
  match current.authentication_error with
  | Some message -> message <> ""
  | None -> false

let authentication_error_message (current : Model.logseq_model) =
  match current.authentication_error with
  | Some message -> message
  | None -> ""

let graph_picker_hidden_ (current : Model.logseq_model) =
  not (graph_picker_visible_ current)

let main_screen_visible_ (current : Model.logseq_model) =
  graph_picker_hidden_ current
  && not (authentication_screen_visible_ current)

let application_shell_visible_ (current : Model.logseq_model) =
  not (authentication_screen_visible_ current)

let drawer_selected_ (current : Model.logseq_model) =
  current.sidebar_open && graph_picker_hidden_ current
  && not (authentication_screen_visible_ current)

let drawer_disabled_ (current : Model.logseq_model) =
  graph_picker_visible_ current
  || authentication_screen_visible_ current
  || sidebar_drag_disabled_ current

let with_label label (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.string_property context node AccessibilityLabel label;
   node)

let with_label_signal label (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.string_property_signal context node AccessibilityLabel label;
   node)

let with_selected_signal selected (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.bool_property_signal context node Selected selected;
   node)

let with_string_prop prop value (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.string_property context node prop value;
   node)

let with_string_prop_signal prop signal_ (elem : Lui_elements.t)
    : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.string_property_signal context node prop signal_;
   node)

let with_bool_prop_signal prop signal_ (elem : Lui_elements.t)
    : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.bool_property_signal context node prop signal_;
   node)

let with_int_prop_signal prop signal_ (elem : Lui_elements.t)
    : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.int_property_signal context node prop signal_;
   node)

let with_float_prop_signal prop signal_ (elem : Lui_elements.t)
    : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   let node = Lui_elements.mount context ?parent elem in
   Lui_ui.float_property_signal context node prop signal_;
   node)

let with_liquid_glass shape (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   match Lui_ui.profile context with
   | { Lui_protocol.profile_os = Lui_protocol.IOS;
       profile_host = Lui_protocol.SwiftUIHost;
     } ->
     let tweak = Lui_ui.platform_tweak context "liquid-glass" in
     Lui_ui.extension_property context tweak "shape"
       (StringValue shape);
     ignore (Lui_elements.mount context ~parent:tweak elem);
     Lui_elements.attach context parent tweak;
     tweak
   | _ -> Lui_elements.mount context ?parent elem)

let with_native_liquid_glass shape (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   match Lui_ui.profile context with
   | { Lui_protocol.profile_os = Lui_protocol.IOS;
       profile_host = Lui_protocol.SwiftUIHost;
     }
   | { Lui_protocol.profile_os = Lui_protocol.AndroidOS;
       profile_host = Lui_protocol.KotlinHost;
     } ->
     let tweak = Lui_ui.platform_tweak context "liquid-glass" in
     Lui_ui.extension_property context tweak "shape"
       (StringValue shape);
     ignore (Lui_elements.mount context ~parent:tweak elem);
     Lui_elements.attach context parent tweak;
     tweak
   | _ -> Lui_elements.mount context ?parent elem)

let rich_block_content ?(show_code_language = true) ?interaction ?row_actions row_source ~on_event : Lui_elements.t =
  Lui_elements.custom (fun context parent ->
    let node = Lui_ui.extension context "outliner-block-content" in
    Lui_elements.attach context parent node;
    let string name get = Lui_ui.extension_property_signal context node name
      (Signal.map (fun row -> StringValue (get row)) row_source) in
    let flag name get = Lui_ui.extension_property_signal context node name
      (Signal.map (fun row -> BoolValue (get row)) row_source) in
    string "block-id" outliner_row_uuid;
    string "title" outliner_row_title;
    string "markup-json" (fun (row : Model.outline_row) -> row.markup_json);
    string "youtube-target-url" outliner_row_youtube_target;
    string "asset-type" outliner_row_asset_type;
    string "local-path" outliner_row_local_path;
    flag "is-asset" (fun (row : Model.outline_row) -> row.is_asset);
    flag "is-completed" outliner_row_completed_;
    Lui_ui.extension_property context node "show-code-language" (BoolValue show_code_language);
    Option.iter (fun value -> Lui_ui.extension_property context node "interaction" (StringValue value)) interaction;
    Option.iter (Lui_ui.extension_property_signal context node "row-actions") row_actions;
    Lui_ui.on_event context node on_event;
    node)

let with_reading_insets (elem : Lui_elements.t) : Lui_elements.t =
 Lui_elements.custom (fun context parent ->
   match Lui_ui.profile context with
   | { profile_os = IOS; profile_host = SwiftUIHost }
   | { profile_os = AndroidOS; profile_host = KotlinHost } ->
     let tweak = Lui_ui.platform_tweak context "native-adaptive-insets" in
     Lui_ui.extension_property context tweak "breakpoint" (IntValue Model.wide_content_breakpoint);
     Lui_ui.extension_property context tweak "wide-inset" (IntValue 16);
     ignore (Lui_elements.mount context ~parent:tweak elem);
     Lui_elements.attach context parent tweak;
     tweak
   | _ -> Lui_elements.mount context ?parent elem)

let icon_of_wire_name (name : string) : Lui_elements.icon =
  if String_kit.starts_with ~prefix:"app:" name then
    `app (String.sub name 4 (String.length name - 4))
  else `app name
