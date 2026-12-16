let reported_errors (model : Model.logseq_model) = List.filter_map (function
  | Model.ReportErrorEffect (_, message) -> Some message | _ -> None) model.pending_effects

open Test_util

let property (runtime : Lui_runtime.application) node property_key =
  match Hashtbl.find_opt runtime.Lui_runtime.runtime_properties node with
  | Some properties -> Lui_protocol.Property_map.find_opt property_key properties
  | None -> None

let node (runtime : Lui_runtime.application) node_id =
  Hashtbl.find_opt runtime.Lui_runtime.mounted_nodes node_id

let children (runtime : Lui_runtime.application) node =
  match Hashtbl.find_opt runtime.Lui_runtime.runtime_children node with
  | Some children -> Lui_sequence.to_list children
  | None -> []

let property_string runtime node key =
  match property runtime node key with
  | Some (Lui_protocol.StringValue value) -> value
  | _ -> "<missing>"

let property_int runtime node key =
  match property runtime node key with
  | Some (Lui_protocol.IntValue value) -> value
  | _ -> -1

let property_bool runtime node key =
  match property runtime node key with
  | Some (Lui_protocol.BoolValue value) -> value
  | _ -> false

let property_float runtime node key =
  match property runtime node key with
  | Some (Lui_protocol.FloatValue value) -> value
  | _ -> -1.0

let extension_property_in_runtime (runtime : Lui_runtime.application) node property =
  match
    Hashtbl.find_opt runtime.Lui_runtime.runtime_extension_properties node
  with
  | Some properties -> Lui_protocol.String_map.find_opt property properties
  | None -> None

let extension_property application =
  extension_property_in_runtime (Lui_app.runtime application)

let is_filter_search (runtime : Lui_runtime.application) node =
  Hashtbl.find_opt runtime.Lui_runtime.runtime_extension_nodes node = Some "filter-search-field"

let has_accessibility_identifier runtime node identifier =
  if is_filter_search runtime node then
    extension_property_in_runtime runtime node "identifier" = Some (Lui_protocol.StringValue identifier)
  else property_string runtime node Lui_protocol.AccessibilityIdentifier = identifier

let extension_node application identifier =
  let runtime = Lui_app.runtime application in
  let nodes = runtime.Lui_runtime.runtime_extension_nodes in
  let limit = !(runtime.Lui_runtime.next_node_id) in
  let rec loop node =
    if node > limit then -1
    else if Hashtbl.find_opt nodes node = Some identifier then node
    else loop (node + 1)
  in
  loop 1

let rec descendant_with_node_kind runtime parent kind =
  if node runtime parent = Some kind then parent
  else
    let children = children runtime parent in
    let rec loop index =
      if index = List.length children then -1
      else
        let found =
          descendant_with_node_kind runtime (List.nth children index) kind
        in
        if found = -1 then loop (index + 1) else found
    in
    loop 0

let menu_item_with_text runtime menu_trigger text =
  let menu =
    descendant_with_node_kind runtime menu_trigger
      Lui_protocol.DropdownMenu
  in
  if menu = -1 then -1
  else
    let items = children runtime menu in
    let rec find items =
      match items with
      | [] -> -1
      | item :: rest ->
        if property_string runtime item Lui_protocol.TextValue = text then
          item
        else find rest
    in
    find items

let rec descendant_count_with_node_kind runtime parent kind =
  let children = children runtime parent in
  let own = if node runtime parent = Some kind then 1 else 0 in
  let rec loop index total =
    if index = List.length children then total
    else
      loop (index + 1)
        (total
        + descendant_count_with_node_kind runtime (List.nth children index)
            kind)
  in
  loop 0 own

let rec descendant_count_with_property_string runtime parent property expected
    =
  let children = children runtime parent in
  let own =
    if expected = property_string runtime parent property then 1 else 0
  in
  let rec loop index total =
    if index = List.length children then total
    else
      loop (index + 1)
        (total
        + descendant_count_with_property_string runtime
            (List.nth children index) property expected)
  in
  loop 0 own

let rec descendant_with_extension runtime application parent identifier =
  let extensions =
    (Lui_app.runtime application).Lui_runtime.runtime_extension_nodes
  in
  if Hashtbl.find_opt extensions parent = Some identifier then parent
  else
    let children = children runtime parent in
    let rec loop index =
      if index = List.length children then -1
      else
        let found =
          descendant_with_extension runtime application
            (List.nth children index) identifier
        in
        if found = -1 then loop (index + 1) else found
    in
    loop 0

let native_row application parent =
  descendant_with_extension (Lui_app.runtime application) application parent
    "outliner-block-row"

let native_row_payload application parent =
  match extension_property application (native_row application parent) "payload" with
  | Some (Lui_protocol.StringValue value) -> Yojson.Basic.from_string value
  | _ -> failwith "Native row payload missing"

let child_with_identifier runtime parent identifier =
  let children = children runtime parent in
  let rec loop index =
    if index = List.length children then -1
    else
      let child = List.nth children index in
      if has_accessibility_identifier runtime child identifier
      then child
      else loop (index + 1)
  in
  loop 0

let rec descendant_with_identifier runtime parent identifier =
  let direct = child_with_identifier runtime parent identifier in
  if direct <> -1 then direct
  else
    let children = children runtime parent in
    let rec loop index =
      if index = List.length children then -1
      else
        let found =
          descendant_with_identifier runtime (List.nth children index)
            identifier
        in
        if found = -1 then loop (index + 1) else found
    in
    loop 0

let rec descendant_extension_containing_identifier runtime application parent
    extension_identifier descendant_identifier =
  let extensions =
    (Lui_app.runtime application).Lui_runtime.runtime_extension_nodes
  in
  let is_matching_extension =
    Hashtbl.find_opt extensions parent = Some extension_identifier
  in
  if
    is_matching_extension
    && descendant_with_identifier runtime parent descendant_identifier <> -1
  then parent
  else
    let children = children runtime parent in
    let rec loop index =
      if index = List.length children then -1
      else
        let found =
          descendant_extension_containing_identifier runtime application
            (List.nth children index) extension_identifier
            descendant_identifier
        in
        if found = -1 then loop (index + 1) else found
    in
    loop 0

let rec parent_with_child_identifier runtime parent identifier =
  if child_with_identifier runtime parent identifier <> -1 then parent
  else
    let children = children runtime parent in
    let rec loop index =
      if index = List.length children then -1
      else
        let found =
          parent_with_child_identifier runtime (List.nth children index)
            identifier
        in
        if found = -1 then loop (index + 1) else found
    in
    loop 0

let rec descendant_count_with_identifier runtime parent identifier =
  let own =
    if identifier
       = property_string runtime parent
           Lui_protocol.AccessibilityIdentifier
    then 1
    else 0
  in
  let children = children runtime parent in
  let rec loop index total =
    if index = List.length children then total
    else
      loop (index + 1)
        (total
        + descendant_count_with_identifier runtime (List.nth children index)
            identifier)
  in
  loop 0 own

let descendant_enabled runtime parent identifier =
  let node = descendant_with_identifier runtime parent identifier in
  if node = -1 then None
  else
    match property runtime node Lui_protocol.Enabled with
    | Some (Lui_protocol.BoolValue enabled) -> Some enabled
    | _ -> None

let application_shell_root runtime application =
  let runtime_root = Lui_app.root_node application in
  let shell =
    descendant_with_identifier runtime runtime_root "application.shell"
  in
  if shell = -1 then runtime_root else shell

let main_root runtime application =
  let runtime_root = Lui_app.root_node application in
  let shell_root = application_shell_root runtime application in
  let picker_parent =
    parent_with_child_identifier runtime shell_root "screen.graph-picker"
  in
  let stack = List.nth (children runtime shell_root) 0 in
  let stack =
    if node runtime stack = Some Lui_protocol.Overlay then
      List.hd (children runtime stack)
    else stack in
  let stack_children = children runtime stack in
  let container =
    List.nth stack_children (List.length stack_children - 1)
  in
  let extensions =
    (Lui_app.runtime application).Lui_runtime.runtime_extension_nodes
  in
  if picker_parent <> -1 then picker_parent
  else if Hashtbl.find_opt extensions container = Some "native-search-presentation"
  then
    if extension_property application container "presented" = Some (Lui_protocol.BoolValue true)
    then List.nth (children runtime container) 1
    else
      let base = List.hd (children runtime container) in
      let navigation = List.hd (children runtime base) in
      let wrapper = List.hd (children runtime navigation) in
      List.hd (children runtime wrapper)
  else if Hashtbl.find_opt extensions container = Some "native-navigation-stack"
  then begin
    let wrapper = List.nth (children runtime container) 0 in
    let search = List.nth (children runtime wrapper) 0 in
    if Hashtbl.find_opt extensions search = Some "native-search-presentation"
    then begin
      let presented =
        extension_property application search "presented"
        = Some (Lui_protocol.BoolValue true)
      in
      List.nth (children runtime search) (if presented then 1 else 0)
    end
    else wrapper
  end
  else runtime_root

let native_bottom_chrome runtime application =
  let navigation = extension_node application "native-navigation-stack" in
  List.nth (children runtime navigation) 5

let empty_sidebar_projection () =
  {
    Model.favorites = [];
    recent_pages = [];
    selected_page = None;
    selected_page_journal_day = None;
    selected_page_is_tag = false;
    selected_page_is_property = false;
    result_views_json = "";
    properties_json = "";
    related_rows = [];
    linked_reference_rows = [];
  }

let node_projection uuid page_uuid title related_rows linked_reference_rows =
  {
    Model.node_uuid = uuid;
    node_page_uuid = page_uuid;
    node_journal_day = None;
    node_title = title;
    node_breadcrumbs = []; node_scroll_target = None;
    node_is_tag = false;
    node_is_property = false;
    node_outliner_rows = [];
    node_result_views_json = "";
    node_properties_json = "";
    node_related_rows = related_rows;
    node_linked_reference_rows = linked_reference_rows;
    node_outliner_editing = None;
    node_outliner_autocomplete = None;
    node_outliner_autocomplete_candidates = [];
    node_outliner_selected_block_ids = [];
    node_outliner_selected_task_block_ids = [];
  }

let empty_core_projection () =
  {
    Model.tag_choices_update = None;
    reference_candidates_update = None;
    graph_name = None;
    selected_graph_id = None;
    journal_title_format = None;
    graphs = [];
    is_graph_encrypted = false;
    is_graph_unlocked = false;
    sidebar = empty_sidebar_projection ();
    task_statuses = [];
    task_priorities = [];
    flashcards = [];
    flashcard_decks_json = "";
    sync_connected = false;
    applied_server_t = None;
    has_pending_semantic_operations = false;
    has_pending_sync_request = false;
    node_icons = Lui_protocol.String_map.empty;
    pending_sync_error = None;
    is_pending_sync_patch = false;
    is_pending_sync_projection = false;
    is_graph_snapshot_recovery = false;
    is_graph_catalog_patch = false;
    projection_search_query = "";
    search_offset = 0;
    search_has_more = false;
    search_results = [];
    node_routes = [];
    empty_journals = [];
    journal_tasks = `Null;
    journal_outliner_rows = [];
    projection_outliner_editing = None;
    projection_outliner_autocomplete = None;
    projection_outliner_autocomplete_candidates = [];
    projection_outliner_selected_block_ids = [];
    projection_outliner_selected_task_block_ids = [];
    outliner_rows = [];
    has_older_journals = false;
    is_outliner_patch = false;
    is_outliner_content_patch = false;
    reference_update = None;
    collaboration_update = None; is_collaboration_patch = false;
    pdf_update = None; is_pdf_patch = false; widget_block_uuid = None; query_update = None;
    pending_reference_uuid = None;
    document_result = None;
    hydrated_rows = [];
    is_search_patch = false;
    outliner_row_splices = [];
  }

let apply_core_snapshot graph_name sidebar flashcards sync_connected
    search_query search_results node_routes outliner_editing
    outliner_autocomplete outliner_autocomplete_candidates
    outliner_selected_block_ids outliner_rows is_outliner_patch
    outliner_row_splices =
  Model.ApplyCoreSnapshot
    {
      (empty_core_projection ()) with
      graph_name;
      selected_graph_id = Some "test-graph";
      sidebar;
      flashcards;
      sync_connected;
      projection_search_query = search_query;
      search_results;
      node_routes;
      projection_outliner_editing = outliner_editing;
      projection_outliner_autocomplete = outliner_autocomplete;
      projection_outliner_autocomplete_candidates =
        outliner_autocomplete_candidates;
      projection_outliner_selected_block_ids = outliner_selected_block_ids;
      outliner_rows;
      is_outliner_patch;
      outliner_row_splices;
    }

let flashcard_answer uuid index text =
  {
    Model.answer_uuid = uuid;
    answer_index = index;
    answer_text = text;
  }

let flashcard uuid question_hidden question_revealed answer_rows has_cloze =
  {
    Model.flashcard_uuid = uuid;
    question_hidden;
    question_revealed;
    card_categories = [];
    answer_rows;
    has_cloze;
  }

let graph id name encrypted ready =
  {
    Model.id;
    name;
    is_encrypted = encrypted;
    is_ready = ready;
    is_local_only = false;
    role = None;
  }

let journal_outline_row uuid page_id title journal_title journal_day depth =
  {
    Model.row_uuid = uuid;
    row_loaded = true;
    row_cached = false;
    row_metadata_json = "{}"; row_task_dates_json = ""; row_list_number = None; row_list_marker = None;
    row_display_type = None;
    row_is_embed = false;
    row_embed_source_uuid = None;
    row_embed_children = [];
    row_title = title;
    markup_json = "[]"; query_json = "";
    youtube_target_url = None;
    row_breadcrumb = "";
    row_breadcrumbs = [];
    opens_as_page = false;
    depth;
    has_children = false;
    is_collapsed = false;
    is_asset = false;
    asset_type = None;
    local_path = None;
    row_priority = None;
    row_status = None;
    tags = [];
    sync_status = None;
    page_id;
    journal_title = Some journal_title;
    journal_day = Some journal_day;
  }

let task_status uuid ident title icon_type icon_id icon_color =
  {
    Model.uuid;
    ident;
    title;
    icon_type;
    icon_id;
    icon_color;
  }

let settings tabs =
  {
    Model.appearance = "system";
    dark_theme = "black";
    language = "system";
    system_language = None;
    spell_check = true;
    auto_correction = true;
    automatic_task_reminders = false;
    sidebar_tabs = tabs;
    base_url = "https://api.logseq.com";
    version = "1.0";
    revision = "abc123";
  }

let runtime_record id level source message =
  {
    Model.id;
    level;
    source;
    timestamp = "12:00";
    message;
  }

let ios_backend () =
  Native_bridge.backend
    (Lui_protocol.profile Lui_protocol.IOS Lui_protocol.SwiftUIHost)

let kotlin_backend () =
  Native_bridge.backend
    (Lui_protocol.profile Lui_protocol.AndroidOS Lui_protocol.KotlinHost)

let start application = ignore (Lui_app.start application)
let send application action = ignore (Lui_app.send application action)
let flush application = ignore (Lui_app.flush application)
let dispatch application event =
  let event = match event with
    | Lui_protocol.TextChanged (node, query) when is_filter_search (Lui_app.runtime application) node ->
      let values = Lui_protocol.String_map.singleton "query" (Lui_protocol.StringValue query) in
      Lui_protocol.ExtensionEvent (node, "filter-search-field", "query-changed", values)
    | event -> event in
  ignore (Lui_app.dispatch_event application event)

(* TESTS *)

let contains sub s =
  let sub_len = String.length sub in
  let rec loop index =
    if index + sub_len > String.length s then false
    else if String.sub s index sub_len = sub then true
    else loop (index + 1)
  in
  loop 0

let sync_checkpoint_encoding_is_lg_owned () =
  let checkpoint = Sync_checkpoint.create "graph-1" "65.33" 48192 in
  let restored =
    Sync_checkpoint.decode (Sync_checkpoint.encode checkpoint)
  in
  check_eq ~msg:"LG sync checkpoint codec should round-trip" restored
    (Ok checkpoint);
  check_eq ~msg:"LG sync checkpoint codec should reject negative cursors"
    (Sync_checkpoint.decode
       (Sync_checkpoint.encode
          (Sync_checkpoint.create "graph-1" "65.33" (-1))))
    (Error "invalid graph sync checkpoint");
  check_eq ~msg:"LG sync checkpoint codec should reject non-map payloads"
    (Sync_checkpoint.decode "[]")
    (Error "graph sync checkpoint must be a Transit map")

let flashcard_state_codec_is_lg_owned () =
  check_eq ~msg:"flashcard ratings should use LG keywords"
    (Flashcards.rating_name Flashcards.Good)
    "good";
  check_eq ~msg:"flashcard rating names should stay JSON-friendly"
    (Flashcards.rating_name Flashcards.Good)
    "good";
  check_eq ~msg:"flashcard state parsing should use LG keywords"
    (Flashcards.state_of_keyword "review")
    (Some Flashcards.Review);
  check_eq ~msg:"flashcard state names should stay JSON-friendly"
    (Flashcards.state_name Flashcards.Review)
    "review";
  let now = 1776000000000 in
  let original =
    {
      Flashcards.due = now - 86400000;
      stability = 4.2;
      difficulty = 5.1;
      elapsed_days = 2;
      scheduled_days = 2;
      reps = 7;
      lapses = 1;
      state = Flashcards.Review;
      last_repeat = now - 172800000;
      last_rating = Some Flashcards.Good;
    }
  in
  let decoded =
    Flashcards.card_of_values (now - 864000000) (Some original.due)
      (Some (Flashcards.state_value original))
  in
  check_eq ~msg:"LG flashcard state codec should round-trip" decoded original;
  check_eq ~msg:"missing FSRS properties should fall back to a new card"
    (Flashcards.card_of_values 42 None None)
    (Flashcards.new_card 42)

let edn_codec_is_lg_owned () =
  match Edn.decode "{:block/tags #{:logseq.class/Task}}" with
  | Ok value ->
    check_eq ~msg:"LG EDN codec should round-trip a Logseq property map"
      (contains ":block/tags" (Edn.encode value))
      true
  | Error message -> fail message

let datascript_value_ref_conversion_is_lg_owned () =
  check_eq ~msg:"LG should recognize built-in Logseq ref attrs"
    (Datascript_value.built_in_ref_attr "block/page")
    true;
  check_eq ~msg:"LG should reject scalar attrs as built-in refs"
    (Datascript_value.built_in_ref_attr "block/title")
    false

let ref_text_converts_between_editor_and_storage_forms () =
  let page_uuid = "018f7850-c6aa-7da0-8b3f-6dbb64aa4ec8" in
  let tag_uuid = "018f7850-c6aa-7da0-8b3f-6dbb64aa4ec9" in
  let title_for_uuid uuid =
    if uuid = page_uuid then Some "Roadmap"
    else if uuid = tag_uuid then Some "favorite book"
    else None
  in
  let resolve_ref title =
    if title = "Roadmap" then Some page_uuid else None
  in
  let resolve_tag title =
    if String.lowercase_ascii title = "project" then Some tag_uuid
    else if title = "favorite book" then Some tag_uuid
    else None
  in
  check_eq ~msg:"canonical UUIDs should be detected"
    (Ref_text.is_uuid page_uuid)
    true;
  check_eq ~msg:"short values should not be UUIDs"
    (Ref_text.is_uuid "018f7850-c6aa")
    false;
  check_eq ~msg:"single-token tags can render as hashtags"
    (Ref_text.plain_tag_label "Project")
    true;
  check_eq ~msg:"multi-word tags should keep bracket syntax"
    (Ref_text.plain_tag_label "favorite book")
    false;
  check_eq ~msg:"tab-separated tags should keep bracket syntax"
    (Ref_text.plain_tag_label "Pro\tject")
    false;
  check_eq ~msg:"stored uuid refs should render with known labels"
    (Ref_text.to_text title_for_uuid title_for_uuid
       ("Ship [[" ^ page_uuid ^ "]] with #[[" ^ tag_uuid
      ^ "]] and #[[missing]]"))
    "Ship [[Roadmap]] with #[[favorite book]] and #[[missing]]";
  check_eq ~msg:"editor refs should resolve back to stored UUID refs"
    (Ref_text.to_ids resolve_ref resolve_tag
       "Ship [[Roadmap]] as #project and #[[favorite book]].")
    ("Ship [[" ^ page_uuid ^ "]] as #[[" ^ tag_uuid ^ "]] and #[[" ^ tag_uuid
   ^ "]].");
  check_eq ~msg:"hashtags can start after tabs"
    (Ref_text.to_ids resolve_ref resolve_tag "todo\t#project")
    ("todo\t#[[" ^ tag_uuid ^ "]]")

let ref_text_respects_markdown_context () =
  let uuid = "018f7850-c6aa-7da0-8b3f-6dbb64aa4ec8" in
  let ignored =
    [
      "[PR #90](https://github.com/logseq/logseq_journal/pull/90)";
      "[#project [[Roadmap]]](https://example.com/#anchor)";
      "![#project [[Roadmap]]](https://example.com/image.png)";
      "[label](https://example.com/[[Roadmap]]#project \"#title\")";
      "https://example.com/#project";
      "`#project [[Roadmap]]`";
      "`` #project ` [[Roadmap]] ``";
      "```md\n#project [[Roadmap]]\n```";
      "before\n~~~md\n#project [[Roadmap]]\n~~~\nafter";
      "\\#project \\[[Roadmap]]";
      "{{unknown #project [[Roadmap]]}}";
      "$#project [[Roadmap]]$";
    ]
  in
  List.iter
    (fun source ->
      let called = ref [] in
      let resolve name = called := name :: !called; Some uuid in
      check_eq ~msg:source (Ref_text.to_ids resolve resolve source) source;
      check_eq ~msg:"literal Markdown must not resolve or create entities" !called [];
      let stored =
        Str.global_replace (Str.regexp_string "Roadmap") uuid source
      in
      check_eq ~msg:"editor display must preserve literal UUID examples"
        (Ref_text.to_text (fun _ -> Some "Project") (fun _ -> Some "Roadmap") stored)
        stored)
    ignored;
  let resolve _ = Some uuid in
  List.iter
    (fun (source, expected) ->
      check_eq ~msg:source (Ref_text.to_ids resolve resolve source) expected)
    [
      ("😀 #project, [[Roadmap]]!", "😀 #[[" ^ uuid ^ "]], [[" ^ uuid ^ "]]!");
      ("#project! #project? #project; #project:",
       "#project! #project? #project; #project:");
      ("**[[Roadmap]]**", "**[[" ^ uuid ^ "]]**");
      ("[alias]([[Roadmap]])", "[alias]([[" ^ uuid ^ "]])");
      ("[[nested [[Roadmap]]]]", "[[" ^ uuid ^ "]]");
      ("#[[favorite book]]", "#[[" ^ uuid ^ "]]");
      ("`#fake [[fake]]` #project [[Roadmap]]",
       "`#fake [[fake]]` #[[" ^ uuid ^ "]] [[" ^ uuid ^ "]]");
      ("```md\n#fake [[fake]]\n```\n#project [[Roadmap]]",
       "```md\n#fake [[fake]]\n```\n#[[" ^ uuid ^ "]] [[" ^ uuid ^ "]]");
    ];
  let many = String.concat " " (List.init 2000 (fun _ -> "[[Roadmap]]")) in
  check_eq ~msg:"large titles rewrite each reference once"
    (Ref_text.to_ids resolve resolve many)
    (String.concat " " (List.init 2000 (fun _ -> "[[" ^ uuid ^ "]]")))

let ref_text_tag_labels_round_trip_punctuation () =
  let uuid = "018f7850-c6aa-7da0-8b3f-6dbb64aa4ec8" in
  List.iter (fun label ->
    check_eq ~msg:"punctuation in tag titles requires brackets"
      (Ref_text.plain_tag_label label) false;
    let editor = Ref_text.to_text (fun _ -> Some label) (fun _ -> None)
      ("#[[" ^ uuid ^ "]]") in
    check_eq editor ("#[[" ^ label ^ "]]");
    check_eq (Ref_text.to_ids (fun _ -> None)
      (fun name -> if name = label then Some uuid else None) editor)
      ("#[[" ^ uuid ^ "]]"))
    [ "Project!"; "Project?"; "Project;"; "Project:"; "Project's"; "Project\"" ];
  check_eq ~msg:"unfinished bracketed tags stay editable without creating entities"
    (Ref_text.to_ids (fun _ -> Some uuid) (fun _ -> Some uuid)
      "#[[]] #[[unfinished") "#[[]] #[[unfinished"

let fractional_order_generates_logseq_compatible_keys () =
  check_eq ~msg:"LG fractional ordering should generate midpoint keys"
    (Fractional_order.between (Some "a0") (Some "a1"))
    (Ok "a0V");
  check_eq ~msg:"LG fractional ordering should generate batch keys"
    (Fractional_order.n_between (Some "a0") (Some "a1") 3)
    (Ok [ "a0G"; "a0V"; "a0l" ]);
  check_eq ~msg:"LG fractional ordering should preserve integer width growth"
    (Fractional_order.increment "az")
    (Ok (Some "b00"));
  check_eq ~msg:"LG fractional ordering should reject reversed bounds"
    (Fractional_order.between (Some "a1") (Some "a0"))
    (Error "invalid order bounds")

let empty_outliner_rows_use_the_main_untitled_accessibility_title () =
  let row =
    journal_outline_row "empty" "journal" "" "Aug 28th, 2026" 20260828 0
  in
  check_eq ~msg:"empty blocks retain main's editable Untitled accessibility label"
    (View_base.outliner_row_action_label (Model.initial ()) row)
    "Edit block Untitled block"

let synced_header_control_uses_the_main_accessibility_label () =
  let current = { (Model.initial ()) with Model.sync_state = SyncedState } in
  check_eq ~msg:"the compact header control matches main's spoken status"
    (View_base.sync_indicator_label current)
    "Synced";
  check_eq ~msg:"the detailed status sheet keeps its descriptive summary"
    (View_base.sync_label current)
    "Up to date"

let sync_indicator_prioritizes_connectivity_before_pending_work () =
  let offline_pending =
    {
      (Model.initial ()) with
      Model.sync_state = OfflineState;
      authentication_state = "signedIn";
      has_pending_semantic_operations = true;
    }
  in
  let connected_pending =
    {
      (Model.initial ()) with
      Model.sync_state = SyncingState;
      authentication_state = "signedIn";
      has_pending_semantic_operations = true;
    }
  in
  check_eq ~msg:"the status sheet agrees with the disconnected indicator"
    (View_base.sync_label offline_pending)
    "Offline";
  check_eq ~msg:"pending work does not hide an offline connection"
    (View_base.sync_indicator_label offline_pending)
    "Not connected";
  check_eq ~msg:"offline status uses the yellow indicator"
    (View_base.sync_indicator_foreground offline_pending)
    "warning-foreground";
  check_eq ~msg:"offline pending work remains addressable as disconnected"
    (View_base.sync_accessibility_identifier offline_pending)
    "sync.disconnected";
  check_eq ~msg:"connected pending work keeps the syncing state"
    (View_base.sync_indicator_label connected_pending)
    "Syncing";
  check_eq ~msg:"connected pending work uses an opaque warning foreground"
    (View_base.sync_indicator_foreground connected_pending)
    "warning-foreground";
  check_eq ~msg:"editing offline does not invent a live sync connection"
    (View_base.sync_indicator_label
       (Model.update offline_pending
          (Model.ChangeOutlinerText ("offline-block", "Draft", 5))))
    "Not connected"

let capture_and_offline_transport_show_pending_sync () =
  let ready = { (Model.initial ()) with Model.sync_state = SyncedState;
    authentication_state = "signedIn"; composer_draft = "Keep this note" } in
  let submitted = Model.update ready Model.SendComposer in
  check_eq (View_base.sync_indicator_label submitted) "Syncing";
  check_eq (View_base.sync_pending_label submitted) "Waiting to save";
  check_eq (View_base.sync_indicator_foreground submitted) "warning-foreground";
  let capture_id = List.find_map (function Model.SendCaptureEffect (id, _) -> Some id
    | _ -> None) submitted.pending_effects |> Option.get in
  let in_flight = Model.update submitted (Model.DequeueEffect capture_id) in
  check_eq (View_base.sync_indicator_label in_flight) "Syncing";
  let waiting = { submitted with has_pending_semantic_operations = true;
    pending_sync_error = Some "Upload asset: network_unavailable\n\nnetwork_unavailable" } in
  check_eq (View_base.sync_indicator_label waiting) "Not connected";
  check_eq (View_base.sync_pending_label waiting) "Waiting to save";
  let rejected = { waiting with pending_sync_error = Some "Server rejected the change\n\nnetwork_unavailable" } in
  check_eq (View_base.sync_indicator_label rejected) "Sync failed";
  let app = App.create (ios_backend ()) in
  start app;
  send app (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    pending_sync_error = waiting.pending_sync_error });
  check_eq ~msg:"temporary offline sync does not raise a diagnostic alert" (reported_errors (App.model app)) [];
  send app (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    pending_sync_error = rejected.pending_sync_error });
  check_eq ~msg:"a rejected change still raises a diagnostic alert"
    (reported_errors (App.model app)) (Option.to_list rejected.pending_sync_error);
  List.iter (fun message ->
    check ~msg:"server responses retain their failure state when they quote the offline marker"
      (not (Model.sync_error_is_offline message)))
    ["Sync server returned HTTP 503: network_unavailable";
     "Upload asset (block-id): Sync server returned HTTP 503: network_unavailable";
     "Sync server rejected the change: network_unavailable"]

let authenticated_sync_indicator_uses_only_yellow_or_green () =
  List.iter
    (fun sync_state ->
      List.iter
        (fun has_pending_semantic_operations ->
          List.iter
            (fun has_pending_sync_request ->
              let current =
                { (Model.initial ()) with Model.sync_state;
                  authentication_state = "signedIn";
                  has_pending_semantic_operations; has_pending_sync_request }
              in
              let expected =
                match sync_state with
                | SyncedState when not has_pending_semantic_operations && not has_pending_sync_request ->
                  "success-foreground"
                | _ -> "warning-foreground"
              in
              check_eq ~msg:"only a fully synced connection is green; all other states are yellow"
                (View_base.sync_indicator_foreground current) expected)
            [false; true])
        [false; true])
    [OfflineState; FailedState "Connection failed"; SyncingState; SyncedState]

let sync_indicator_is_neutral_without_authentication () =
  List.iter (fun authentication_state ->
    List.iter (fun sync_state ->
      List.iter (fun pending_sync_error ->
        List.iter (fun has_pending_semantic_operations ->
          List.iter (fun has_pending_sync_request ->
            let current = { (Model.initial ()) with Model.authentication_state;
              sync_state; pending_sync_error; has_pending_semantic_operations;
              has_pending_sync_request } in
            check_eq ~msg:"unauthenticated sessions stay gray even with stale sync state or pending work"
              (View_base.sync_indicator_foreground current) "muted-foreground")
            [false; true]) [false; true]) [None; Some "Previous sync failed"])
      [OfflineState; FailedState "Connection failed"; SyncingState; SyncedState])
    ["restoring"; "signedOut"; "signingIn"; "signingOut"]

let settings_navigation_and_diagnostics_are_lg_owned () =
  let initial =
    Model.update (Model.initial ())
      (Model.ApplySettingsSnapshot
         (settings [ "journals"; "flashcards"; "graphs" ]))
  in
  let menu = Model.update initial Model.OpenConnectionMenu in
  let opened = Model.update menu Model.OpenSettings in
  let logs = Model.update opened Model.OpenRuntimeLog in
  let filtered = Model.update logs Model.ToggleRuntimeLogErrors in
  let refreshed = filtered in
  check ~msg:"the connection menu is model-owned" menu.connection_menu_open;
  check ~msg:"settings presentation is model-owned" opened.settings_open;
  check ~msg:"opening settings dismisses its source menu"
    (not opened.connection_menu_open);
  check ~msg:"runtime diagnostics are model-owned" logs.runtime_log_open;
  check ~msg:"log filtering is model-owned" filtered.runtime_log_errors_only;
  check_eq
    ~msg:"opening diagnostics loads records before later filter changes"
    refreshed.pending_effects
    [
      Model.RefreshRuntimeLogEffect (1, "ui", false, false);
      Model.RefreshRuntimeLogEffect (2, "ui", true, false);
    ]

let settings_preferences_persist_without_dismissing_the_sheet () =
  let opened =
    Model.update
      (Model.update (Model.initial ())
         (Model.ApplySettingsSnapshot
            (settings [ "journals"; "flashcards"; "graphs" ])))
      Model.OpenSettings
  in
  let themed = Model.update opened (Model.ChangeAppearance "dark") in
  let theme_saved =
    Model.update
      (Model.update themed (Model.DequeueEffect 1))
      (Model.ResolveEffect (1, true, ""))
  in
  let language_opened =
    Model.update theme_saved Model.OpenSettingsLanguageMenu
  in
  let localized =
    Model.update language_opened (Model.ChooseSettingsLanguage "zh-CN")
  in
  let language_saved =
    Model.update
      (Model.update localized (Model.DequeueEffect 2))
      (Model.ResolveEffect (2, true, ""))
  in
  let spell_check_disabled =
    Model.update language_saved (Model.ToggleSpellCheck false)
  in
  let spell_check_saved =
    Model.update
      (Model.update spell_check_disabled (Model.DequeueEffect 3))
      (Model.ResolveEffect (3, true, ""))
  in
  let auto_correction_disabled =
    Model.update spell_check_saved (Model.ToggleAutoCorrection false)
  in
  check_eq ~msg:"theme changes persist immediately like main's AppStorage picker"
    themed.pending_effects
    [ Model.SaveSettingsEffect (1, Model.current_settings themed) ];
  check ~msg:"persisting a preference does not dismiss settings"
    themed.settings_open;
  check_eq
    ~msg:"language changes persist immediately like main's AppStorage picker"
    localized.pending_effects
    [ Model.SaveSettingsEffect (2, Model.current_settings localized) ];
  check ~msg:"language persistence keeps settings visible"
    localized.settings_open;
  check_eq ~msg:"spell check changes persist immediately"
    spell_check_disabled.pending_effects
    [
      Model.SaveSettingsEffect (3, Model.current_settings spell_check_disabled);
    ];
  check_eq ~msg:"auto-correction changes persist immediately"
    auto_correction_disabled.pending_effects
    [
      Model.SaveSettingsEffect
        (4, Model.current_settings auto_correction_disabled);
    ]

let settings_dark_theme_persists_independently_of_appearance () =
  let initial = Model.initial () in
  check_eq initial.dark_theme "black";
  let opened = Model.update initial Model.OpenSettings in
  let choosing = Model.update opened Model.OpenSettingsDarkThemeMenu in
  let solarized = Model.update choosing (Model.ChangeDarkTheme "solarized") in
  check solarized.settings_open;
  check (not solarized.settings_dark_theme_menu_open);
  check_eq solarized.appearance "system";
  check_eq solarized.dark_theme "solarized";
  let saved = Model.current_settings solarized in
  check_eq solarized.pending_effects [ Model.SaveSettingsEffect (1, saved) ];
  let restored = Model.update initial (Model.ApplySettingsSnapshot saved) in
  let light = Model.update restored (Model.ChangeAppearance "light") in
  let dark = Model.update light (Model.ChangeAppearance "dark") in
  check_eq dark.dark_theme "solarized";
  let fallback = Model.update initial
    (Model.ApplySettingsSnapshot { saved with dark_theme = "unknown" }) in
  check_eq fallback.dark_theme "black"

let settings_reject_invalid_connections () =
  let opened =
    {
      (Model.initial ()) with
      Model.settings_open = true;
      base_url_draft = "not a server";
    }
  in
  let invalid = Model.update opened Model.ApplySettings in
  check_eq ~msg:"invalid connection URLs do not leave LG"
    invalid.pending_effects [];
  check ~msg:"invalid connection URLs keep settings open for correction"
    invalid.settings_open;
  check ~msg:"HTTPS URLs require a host"
    (not (Model.valid_base_url_ "https:///missing-host"));
  check ~msg:"HTTP URLs cannot substitute a query for the host"
    (not (Model.valid_base_url_ "http://?query-only"));
  check ~msg:"connection hosts cannot contain whitespace"
    (not (Model.valid_base_url_ "https://bad host.example"));
  check ~msg:"local development servers remain valid after trimming"
    (Model.valid_base_url_ " http://127.0.0.1:8787/path ")

let settings_ignore_legacy_sidebar_preferences () =
  let legacy = Model.ApplySettingsSnapshot (settings [ "journals"; "graphs" ]) in
  let current = Model.update (Model.initial ()) legacy in
  let flashcards = Model.update current Model.ShowFlashcards in
  check_eq ~msg:"previously hidden Flashcards remains reachable"
    flashcards.destination Model.FlashcardsDestination;
  let reloaded = Model.update flashcards legacy in
  check_eq ~msg:"a settings reload keeps the current destination"
    reloaded.destination Model.FlashcardsDestination;
  check_eq ~msg:"older hosts save the fixed sidebar destinations"
    (Model.current_settings reloaded).sidebar_tabs
    [ "journals"; "graphs"; "flashcards" ]

let runtime_log_filters_refresh_and_successful_results_enter_lg_state () =
  let filtered =
    Model.update (Model.initial ()) Model.ToggleRuntimeLogErrors
  in
  let in_flight = Model.update filtered (Model.DequeueEffect 1) in
  let resolved = Model.update in_flight (Model.ResolveEffect (1, true, "")) in
  let expected = [ runtime_record "1" "INFO" "ui" "Started" ] in
  let applied = Model.update resolved (Model.ApplyRuntimeLog (expected, None)) in
  check_eq
    ~msg:"changing a log filter refreshes the visible result immediately"
    filtered.pending_effects
    [ Model.RefreshRuntimeLogEffect (1, "ui", true, false) ];
  check_eq ~msg:"typed host log updates enter retained LG state"
    applied.runtime_log_records expected

let graph_effect_success_owns_selection_and_selected_deletion_cleanup () =
  let local = graph "local" "Local" false true in
  let other = graph "other" "Other" false true in
  let projected =
    Model.update (Model.initial ())
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           graphs = [ local; other ];
           selected_graph_id = None;
         })
  in
  let known_local =
    Model.update projected (Model.ApplyLocalGraphIds [ "local"; "other" ])
  in
  let requested =
    Model.update known_local (Model.RequestOpenGraph "local")
  in
  let opened =
    Model.update
      (Model.update requested (Model.DequeueEffect 1))
      (Model.ResolveEffect (1, true, "ok"))
  in
  let deletion_requested =
    Model.update opened (Model.RequestDeleteGraph "local")
  in
  let deleting =
    Model.update
      (Model.update deletion_requested Model.ConfirmDeleteGraph)
      (Model.DequeueEffect 2)
  in
  let next_deletion_requested =
    Model.update deleting (Model.RequestDeleteGraph "other")
  in
  let deleted =
    Model.update next_deletion_requested (Model.ResolveEffect (2, true, "ok"))
  in
  check_eq
    ~msg:"opening a graph updates LG selection after platform success"
    opened.selected_graph_id (Some "local");
  check_eq
    ~msg:"opening a graph projects its title without waiting for a refresh"
    opened.selected_graph (Some "Local");
  check ~msg:"opening a graph enters the retained loading state"
    requested.graph_loading;
  check ~msg:"platform completion exits the retained loading state"
    (not opened.graph_loading);
  check_eq ~msg:"deleting the selected local graph clears its identifier"
    deleted.selected_graph_id None;
  check_eq ~msg:"deleting the selected local graph clears its title"
    deleted.selected_graph None;
  check_eq ~msg:"deleting a local graph removes it from local storage state"
    deleted.local_graph_ids [ "other" ];
  check_eq ~msg:"completing a deletion preserves another graph's confirmation"
    deleted.pending_graph_deletion (Some other);
  let confirmed = Model.update deleted Model.ConfirmDeleteGraph in
  check_eq ~msg:"the retained confirmation deletes the second graph only"
    confirmed.pending_effects [ Model.DeleteLocalGraphEffect (3, "other") ]

let graph_refresh_failure_enters_the_picker_error_state () =
  let requested = Model.update (Model.initial ()) Model.RefreshGraphs in
  let in_flight = Model.update requested (Model.DequeueEffect 1) in
  let failed =
    Model.update in_flight
      (Model.ResolveEffect
         (1, false, "graph_discovery_failed\nConnection refused"))
  in
  check_eq
    ~msg:"a failed catalog refresh renders the picker-specific error state"
    failed.sync_state
    (Model.FailedState "graph_discovery_failed\nConnection refused");
  check ~msg:"the picker error does not also render the global effect error"
    (not (View_base.global_effect_error_present_ failed))

let encrypted_graph_unlock_is_owned_by_lg () =
  let encrypted = graph "encrypted" "Encrypted" true true in
  let catalog_projection =
    { (empty_core_projection ()) with graphs = [ encrypted ] }
  in
  let locked_projection =
    {
      (empty_core_projection ()) with
      graphs = [ encrypted ];
      selected_graph_id = Some "encrypted";
      graph_name = Some "Encrypted";
      is_graph_encrypted = true;
      is_graph_unlocked = false;
    }
  in
  let requested =
    Model.update
      (Model.update (Model.initial ())
         (Model.ApplyCoreSnapshot catalog_projection))
      (Model.RequestOpenGraph "encrypted")
  in
  let opened =
    Model.update
      (Model.update
         (Model.update requested (Model.DequeueEffect 1))
         (Model.ApplyCoreSnapshot locked_projection))
      (Model.ResolveEffect (1, true, ""))
  in
  let blank = Model.update opened Model.SubmitGraphPassword in
  let wrong =
    Model.update
      (Model.update opened (Model.ChangeGraphPassword "wrong"))
      Model.SubmitGraphPassword
  in
  let failed =
    Model.update
      (Model.update wrong (Model.DequeueEffect 2))
      (Model.ResolveEffect (2, false, "Wrong password"))
  in
  let correct =
    Model.update
      (Model.update failed (Model.ChangeGraphPassword "correct"))
      Model.SubmitGraphPassword
  in
  let unlocked_projection =
    { locked_projection with Model.is_graph_unlocked = true }
  in
  let succeeded =
    Model.update
      (Model.update
         (Model.update correct (Model.DequeueEffect 3))
         (Model.ApplyCoreSnapshot unlocked_projection))
      (Model.ResolveEffect (3, true, ""))
  in
  let cancelled =
    Model.update
      (Model.update opened (Model.ChangeGraphPassword "cancel me"))
      Model.CancelGraphUnlock
  in
  check ~msg:"opening a locked encrypted graph presents the password sheet"
    opened.graph_password_open;
  check_eq ~msg:"an empty password never crosses the platform boundary"
    blank.pending_effects [];
  check_eq ~msg:"unlock publishes one typed platform effect"
    wrong.pending_effects
    [ Model.UnlockGraphEffect (2, "wrong") ];
  check ~msg:"an unlock failure keeps the password sheet visible"
    failed.graph_password_open;
  check_eq ~msg:"an unlock failure preserves the entered password"
    failed.graph_password "wrong";
  check_eq ~msg:"an unlock failure remains visible in LG state"
    failed.effect_error (Some "Wrong password");
  check ~msg:"a successful unlock dismisses the password sheet"
    (not succeeded.graph_password_open);
  check_eq ~msg:"a successful unlock clears the password"
    succeeded.graph_password "";
  check ~msg:"cancelling unlock dismisses the password sheet"
    (not cancelled.graph_password_open);
  check_eq ~msg:"cancelling unlock clears the password"
    cancelled.graph_password ""

let encrypted_graph_snapshot_prompts_once_per_selection () =
  let encrypted = graph "encrypted" "Encrypted" true true in
  let catalog =
    { (empty_core_projection ()) with graphs = [ encrypted ] }
  in
  let locked =
    {
      catalog with
      selected_graph_id = Some "encrypted";
      graph_name = Some "Encrypted";
      is_graph_encrypted = true;
      is_graph_unlocked = false;
    }
  in
  let selected =
    Model.update (Model.initial ()) (Model.ApplyCoreSnapshot locked)
  in
  let cancelled = Model.update selected Model.CancelGraphUnlock in
  let refreshed =
    Model.update cancelled (Model.ApplyCoreSnapshot locked)
  in
  let catalogued =
    Model.update refreshed (Model.ApplyCoreSnapshot catalog)
  in
  let selected_again =
    Model.update catalogued (Model.ApplyCoreSnapshot locked)
  in
  check ~msg:"cold-start restoration prompts for a locked selected graph"
    selected.graph_password_open;
  check ~msg:"refreshing the same graph does not reopen a cancelled prompt"
    (not refreshed.graph_password_open);
  check ~msg:"selecting the locked graph again presents a fresh prompt"
    selected_again.graph_password_open

let encrypted_graph_unlock_renders_the_secure_field_contract () =
  let application = App.create (ios_backend ()) in
  let encrypted = graph "encrypted" "Encrypted" true true in
  let catalog_projection =
    { (empty_core_projection ()) with graphs = [ encrypted ] }
  in
  let locked_projection =
    {
      (empty_core_projection ()) with
      graphs = [ encrypted ];
      selected_graph_id = Some "encrypted";
      graph_name = Some "Encrypted";
      is_graph_encrypted = true;
      is_graph_unlocked = false;
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot catalog_projection);
  send application (Model.RequestOpenGraph "encrypted");
  send application (Model.DequeueEffect 1);
  send application (Model.ApplyCoreSnapshot locked_projection);
  send application (Model.ResolveEffect (1, true, ""));
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let field =
    descendant_with_identifier renderer root "field.graph-password"
  in
  let unlock =
    descendant_with_identifier renderer root "button.graph-unlock"
  in
  let cancel =
    descendant_with_identifier renderer root "button.graph-unlock.cancel"
  in
  check ~msg:"the unlock sheet renders a secure password field"
    (field <> -1);
  check ~msg:"the unlock sheet renders its confirm action" (unlock <> -1);
  check ~msg:"the unlock sheet renders its cancel action" (cancel <> -1);
  check_eq ~msg:"the secure field preserves the existing placeholder"
    (property_string renderer field Lui_protocol.PlaceholderValue)
    "E2EE password";
  dispatch application (Lui_protocol.TextChanged (field, "secret"));
  flush application;
  check_eq ~msg:"secure-field input is retained by LG"
    (App.model application).graph_password "secret";
  dispatch application (Lui_protocol.Press unlock);
  flush application;
  check_eq ~msg:"the unlock button submits the retained password"
    (App.model application).pending_effects
    [ Model.UnlockGraphEffect (2, "secret") ];
  send application (Model.DequeueEffect 2);
  send application (Model.ResolveEffect (2, false, "Wrong password"));
  flush application;
  let error =
    descendant_with_identifier renderer root "text.graph-unlock-error"
  in
  check_eq ~msg:"unlock diagnostics do not render in the sheet" error (-1);
  check ~msg:"unlock diagnostics enter the host log"
    (List.mem "Wrong password" (reported_errors (App.model application)));
  check_eq
    ~msg:"the password sheet does not duplicate its error globally"
    (descendant_count_with_identifier renderer root "error.banner")
    0

let encrypted_graph_unlock_has_a_stable_native_effect_payload () =
  check_eq ~msg:"the native bridge escapes passwords in a typed unlock effect"
    (Native_bridge.encode_effect
       (Model.UnlockGraphEffect (9, "secret \"phrase\"")))
    "{\"id\":9,\"kind\":\"unlock-graph\",\"text\":\"secret \\\"phrase\\\"\"}"

let graph_database_export_has_a_stable_native_effect_payload () =
  check_eq ~msg:"database export leaves file resolution at the platform boundary"
    (Native_bridge.encode_effect (Model.ExportGraphDatabaseEffect 9))
    "{\"id\":9,\"kind\":\"export-graph-database\",\"text\":\"\"}"

let cancel_outliner_editing_has_a_stable_native_effect_payload () =
  check_eq
    ~msg:"destination changes preserve the typed cancel-editing boundary"
    (Native_bridge.encode_effect (Model.CancelOutlinerEditingEffect 9))
    "{\"id\":9,\"kind\":\"cancel-outliner-editing\",\"text\":\"\"}"

let returning_from_profile_preserves_the_sync_server_draft () =
  let opened = Model.update (Model.initial ()) Model.OpenSettings in
  let edited = Model.update opened (Model.ChangeBaseURL "https://other.example.com") in
  let profile = Model.update edited Model.OpenAccountProfile in
  check (not profile.settings_open);
  let resumed = Model.update {profile with runtime_log_open = true} Model.ResumeSettings in
  check resumed.settings_open;
  check (not resumed.runtime_log_open);
  check_eq "https://other.example.com" resumed.base_url_draft

let settings_render_the_main_branch_navigation_contract () =
  let application = App.create (ios_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "local";
         graph_name = Some "Local graph";
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application
    (Model.ApplySettingsSnapshot
       (settings [ "journals"; "flashcards"; "graphs" ]));
  send application Model.OpenConnectionMenu;
  send application Model.OpenSettings;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let settings_sheet =
    descendant_with_identifier renderer root "sheet.settings"
  in
  let settings_screen =
    descendant_with_identifier renderer root "screen.settings"
  in
  check_eq ~msg:"the settings root owns the native sheet title"
    (property_string renderer settings_sheet Lui_protocol.TextValue)
    "Settings";
  check_eq ~msg:"the settings form keeps its title in the native top header"
    (property_string renderer settings_sheet Lui_protocol.StyleClass)
    "navigation-form navigation-inline-title";
  check ~msg:"settings retain their baseline screen identifier"
    (settings_screen <> -1);
  check_eq ~msg:"the settings content uses the native form layout"
    (property_string renderer settings_screen Lui_protocol.StyleClass)
    "form";
  check_eq ~msg:"Settings omits sidebar customization"
    (descendant_with_identifier renderer root "link.settings.tabs") (-1);
  check ~msg:"settings use the native navigation-form toolbar contract"
    (descendant_with_identifier renderer root "toolbar.settings.actions"
    <> -1);
  check ~msg:"settings expose the native cancellation action"
    (descendant_with_identifier renderer root "button.connection.cancel"
    <> -1);
  List.iter
    (fun identifier ->
       check_eq
         ~msg:"settings group labels use main's readable secondary text color"
         (property_string renderer
            (descendant_with_identifier renderer root identifier)
            Lui_protocol.ForegroundValue)
         "muted-foreground")
    [
      "label.settings.account";
      "label.settings.general";
      "label.settings.editor";
      "label.settings.sync-server";
      "label.settings.advanced";
      "label.settings.about";
      "label.settings.community";
    ];
  let export =
    descendant_with_identifier renderer root "button.export-graph-database"
  in
  check ~msg:"settings expose database export for a downloaded graph"
    (export <> -1);
  check_eq ~msg:"settings actions align with ordinary card rows"
    (property_int renderer export Lui_protocol.PaddingValue)
    0;
  dispatch application (Lui_protocol.Press export);
  flush application;
  check_eq ~msg:"database export stays on the typed platform boundary"
    (App.model application).pending_effects
    [ Model.ExportGraphDatabaseEffect 1 ];
  send application Model.OpenRuntimeLog;
  send application
    (Model.ApplyRuntimeLog ([ runtime_record "1" "INFO" "ui" "Started" ], None));
  flush application;
  check ~msg:"runtime log retains its baseline screen identifier"
    (descendant_with_identifier renderer root "screen.runtime-log" <> -1);
  check ~msg:"runtime diagnostics offer file sharing"
    (descendant_with_identifier renderer root "button.log-share" <> -1);
  check ~msg:"runtime diagnostics omit the Copy and Done buttons"
    (descendant_with_identifier renderer root "button.log-copy" = -1
    && descendant_with_identifier renderer root "button.log.done" = -1)

let settings_follow_background_refresh_status () =
  let opened_settings backend =
    let app = App.create (backend ()) in
    start app;
    send app Model.OpenSettings;
    flush app;
    app
  in
  let control app = extension_node app "background-refresh-control" in
  let update app status =
    send app (Model.SetBackgroundRefresh status);
    flush app
  in
  let ios = opened_settings ios_backend in
  check_eq ~msg:"available refresh needs no prompt" (control ios) (-1);
  update ios Model.RefreshDenied;
  check_eq ~msg:"denied refresh offers system settings"
    (extension_property ios (control ios) "settings") (Some (Lui_protocol.StringValue "Open system settings"));
  update ios Model.RefreshLowPower;
  check ~msg:"low power mode explains the pause without sending users to app settings"
    (control ios <> -1 && extension_property ios (control ios) "settings" = None);
  update ios Model.RefreshRestricted;
  let renderer = Lui_app.runtime ios in
  let restricted = descendant_with_identifier renderer (main_root renderer ios)
      "switch.settings.background-app-refresh" in
  check ~msg:"restricted users see a disabled switch without an actionable prompt"
    (control ios = -1 && restricted <> -1 && not (property_bool renderer restricted Lui_protocol.Enabled));
  update ios Model.RefreshDenied;
  update ios Model.RefreshAvailable;
  check_eq ~msg:"restoring refresh removes the prompt while settings stay open" (control ios) (-1);
  let android = opened_settings kotlin_backend in
  update android Model.RefreshDenied;
  check_eq ~msg:"Android settings omit the iOS control" (control android) (-1)

let kotlin_settings_sheet_uses_one_bounded_scroll_layout () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "local";
         graph_name = Some "Local graph";
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.OpenConnectionMenu;
  send application Model.OpenSettings;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let sheet = descendant_with_identifier renderer root "sheet.settings" in
  let layout =
    descendant_with_identifier renderer sheet "layout.settings.sheet"
  in
  check_eq ~msg:"Kotlin bounds the Material bottom sheet"
    (property_int renderer sheet Lui_protocol.HeightValue)
    640;
  check_eq ~msg:"Kotlin gives the backend one composed sheet child"
    (List.length (children renderer sheet))
    1;
  check ~msg:"Kotlin owns one vertical settings layout" (layout <> -1);
  if layout <> -1 then begin
    check_eq ~msg:"long Settings content scrolls inside the sheet"
      (descendant_count_with_node_kind renderer layout Lui_protocol.Scroll)
      1;
    check ~msg:"Settings actions remain below the scrollable content"
      (descendant_with_identifier renderer layout "toolbar.settings.actions"
      <> -1)
  end

let kotlin_runtime_log_actions_fit_phone_width () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "local";
         graph_name = Some "Local graph";
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.OpenSettings;
  send application Model.OpenRuntimeLog;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let sheet = descendant_with_identifier renderer root "sheet.settings" in
  let layout =
    descendant_with_identifier renderer root "layout.runtime-log.sheet"
  in
  let screen =
    descendant_with_identifier renderer root "screen.runtime-log"
  in
  let actions =
    descendant_with_identifier renderer root "toolbar.settings.actions"
  in
  let refresh =
    descendant_with_identifier renderer root "button.log-refresh"
  in
  let share_button =
    descendant_with_identifier renderer actions "button.log-share"
  in
  check_eq ~msg:"Kotlin gives the Runtime log sheet one bounded child"
    (List.length (children renderer sheet))
    1;
  check ~msg:"Kotlin owns one vertical Runtime log layout" (layout <> -1);
  if layout <> -1 then begin
    check_eq ~msg:"Runtime log owns one vertical Material layout"
      (node renderer layout)
      (Some Lui_protocol.Column);
    check_eq ~msg:"the log screen and its action bar occupy separate rows"
      (children renderer layout)
      [ screen; actions ]
  end;
  check_eq ~msg:"the log screen consumes only the space above the actions"
    (property_float renderer screen Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"Runtime log actions use an anchored Material row"
    (node renderer actions)
    (Some Lui_protocol.Row);
  check_eq ~msg:"Refresh is the secondary Runtime log action"
    (property_string renderer refresh Lui_protocol.VariantValue)
    "secondary";
  check_eq ~msg:"Share is the primary Runtime log action"
    (property_string renderer share_button Lui_protocol.VariantValue)
    "primary";
  check_eq ~msg:"Refresh shares the phone width"
    (property_float renderer refresh Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"Share shares the phone width"
    (property_float renderer share_button Lui_protocol.GrowValue)
    1.0;
  check ~msg:"Kotlin groups the first two log filters into a bounded row"
    (descendant_with_identifier renderer root "toolbar.log-filters.primary"
    <> -1);
  check ~msg:"Kotlin places the source filter into a bounded row"
    (descendant_with_identifier renderer root
       "toolbar.log-filters.secondary"
    <> -1);
  dispatch application (Lui_protocol.Dismiss sheet);
  flush application;
  check ~msg:"native sheet dismissal returns to Settings"
    (descendant_with_identifier renderer root "screen.settings" <> -1
    && descendant_with_identifier renderer root "screen.runtime-log" = -1)

let kotlin_settings_use_full_width_material_controls () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application (Model.ApplyViewportWidth 800);
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "local";
         graph_name = Some "Local graph";
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.OpenSettings;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let picker =
    descendant_with_identifier renderer root "picker.settings.language"
  in
  let appearance_control =
    descendant_with_identifier renderer root
      "layout.settings.appearance-control"
  in
  let appearance_picker =
    descendant_with_identifier renderer root "picker.settings.appearance"
  in
  let language_control =
    descendant_with_identifier renderer root
      "layout.settings.language-control"
  in
  let general_card =
    descendant_with_identifier renderer root "layout.settings.general-card"
  in
  let actions =
    descendant_with_identifier renderer root "toolbar.settings.actions"
  in
  let cancel =
    descendant_with_identifier renderer root "button.connection.cancel"
  in
  let apply =
    descendant_with_identifier renderer root "button.connection.apply"
  in
  let spell_check =
    descendant_with_identifier renderer root "switch.settings.spell-check"
  in
  let auto_correction =
    descendant_with_identifier renderer root
      "switch.settings.auto-correction"
  in
  let export =
    descendant_with_identifier renderer root "button.export-graph-database"
  in
  let runtime_log =
    descendant_with_identifier renderer root "button.runtime-log"
  in
  let report_bug =
    descendant_with_identifier renderer root
      "link.settings.community.report-bug"
  in
  let sign_out =
    descendant_with_identifier renderer root "button.sign-out"
  in
  check_eq ~msg:"Kotlin uses one bounded Material select control"
    (node renderer picker)
    (Some Lui_protocol.Select);
  check_eq ~msg:"Kotlin exposes the Material Theme select directly"
    (node renderer appearance_picker)
    (Some Lui_protocol.Select);
  check_eq ~msg:"the Theme select is not pinned to a phone-specific width"
    (property_int renderer appearance_control Lui_protocol.WidthValue)
    (-1);
  check_eq ~msg:"the Language select is not pinned to a phone-specific width"
    (property_int renderer language_control Lui_protocol.WidthValue)
    (-1);
  check_eq ~msg:"Material settings preferences fill the available width"
    (property_string renderer general_card Lui_protocol.CrossAlignment)
    "stretch";
  check_eq ~msg:"Material preferences share one themed group surface"
    (property_string renderer general_card Lui_protocol.BackgroundValue) "settings-group";
  check_eq ~msg:"the settings group has rounded corners"
    (property_int renderer general_card Lui_protocol.CornerRadius) 24;
  List.iter
    (fun identifier ->
      let heading = descendant_with_identifier renderer root identifier in
      check_eq ~msg:(identifier ^ " keeps the Material primary ink")
        (property_string renderer heading Lui_protocol.ForegroundValue)
        "primary")
    [
      "label.settings.general";
      "label.settings.editor";
      "label.settings.sync-server";
      "label.settings.advanced";
      "label.settings.about";
      "label.settings.community";
    ];
  check_eq ~msg:"Android Settings omits sidebar customization"
    (descendant_with_identifier renderer root "link.settings.tabs") (-1);
  check_eq ~msg:"Settings actions share the sheet background"
    (property_string renderer actions Lui_protocol.BackgroundValue)
    "background";
  check_eq ~msg:"the appearance select keeps a persistent Material field label"
    (property_string renderer appearance_picker
       Lui_protocol.AccessibilityLabel)
    "Theme";
  check_eq ~msg:"the language select keeps a persistent Material field label"
    (property_string renderer picker Lui_protocol.AccessibilityLabel)
    "Language";
  check_eq ~msg:"spell check uses a native Material switch row"
    (node renderer spell_check)
    (Some Lui_protocol.SwitchControl);
  check_eq ~msg:"auto-correction uses a native Material switch row"
    (node renderer auto_correction)
    (Some Lui_protocol.SwitchControl);
  check_eq ~msg:"graph export uses a recognizable Material action icon"
    (property_string renderer export Lui_protocol.InlineIconName)
    "app:download";
  check_eq ~msg:"runtime diagnostics use a recognizable Material icon"
    (property_string renderer runtime_log Lui_protocol.InlineIconName)
    "app:terminal";
  check_eq ~msg:"community links disclose that they leave the app"
    (property_string renderer report_bug Lui_protocol.InlineIconName)
    "app:open-external";
  let sign_out_children = children renderer sign_out in
  let sign_out_icon = List.find (fun id -> node renderer id = Some Lui_protocol.Icon) sign_out_children in
  let sign_out_label = List.find (fun id -> node renderer id = Some Lui_protocol.Text) sign_out_children in
  check_eq ~msg:"sign out uses the Android logout icon"
    (property_string renderer sign_out_icon Lui_protocol.IconName) "app:sign-out";
  List.iter (fun id ->
    check_eq ~msg:"sign out icon and label use the Material error color"
      (property_string renderer id Lui_protocol.ForegroundValue) "error-foreground")
    [sign_out_icon; sign_out_label];
  check_eq ~msg:"settings actions use an anchored Material action row"
    (node renderer actions)
    (Some Lui_protocol.Row);
  check_eq ~msg:"settings actions keep Material button separation"
    (property_int renderer actions Lui_protocol.Gap)
    12;
  check_eq ~msg:"Cancel is the quiet Material text action"
    (property_string renderer cancel Lui_protocol.VariantValue)
    "ghost";
  check_eq ~msg:"Apply is the unmistakable primary action"
    (property_string renderer apply Lui_protocol.VariantValue)
    "primary";
  check ~msg:"Cancel keeps its native content width"
    (property_float renderer cancel Lui_protocol.GrowValue <= 0.0);
  check ~msg:"Apply keeps its native content width"
    (property_float renderer apply Lui_protocol.GrowValue <= 0.0);
  check_eq ~msg:"Kotlin does not lay every language out in one row"
    (descendant_count_with_node_kind renderer picker Lui_protocol.RadioGroup)
    0;
  send application Model.OpenSettingsLanguageMenu;
  flush application;
  let root = main_root renderer application in
  let system =
    descendant_with_identifier renderer root "button.settings.language.system"
  in
  let menu =
    parent_with_child_identifier renderer root
      "button.settings.language.system"
  in
  check_eq ~msg:"opening the language selector presents a Material menu"
    (node renderer menu)
    (Some Lui_protocol.DropdownMenu);
  check ~msg:"the Material menu retains every shared language choice"
    (descendant_count_with_property_string renderer menu
       Lui_protocol.TextValue "简体中文"
    = 1);
  check ~msg:"each Material language choice exposes a stable automation target"
    (system <> -1);
  if system <> -1 then begin
    dispatch application (Lui_protocol.Press system);
    flush application;
    check_eq ~msg:"the System menu item selects its own language id"
      (App.model application).language "system"
  end

let android_disclosure_icons_use_material_semantics () =
  check_eq ~msg:"collapsed rows use a Material forward disclosure icon"
    (View_base.outliner_collapse_icon_name true)
    "app:chevron-right";
  check_eq ~msg:"expanded rows use a Material downward disclosure icon"
    (View_base.outliner_collapse_icon_name false)
    "app:chevron-down"

let settings_language_picker_exposes_and_validates_all_main_choices () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.OpenSettings;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let picker =
    descendant_with_identifier renderer root "picker.settings.language"
  in
  check_eq ~msg:"language choices use the native Picker contract"
    (node renderer picker)
    (Some Lui_protocol.RadioGroup);
  check_eq ~msg:"the native Picker keeps main's adaptive menu presentation"
    (property_string renderer picker Lui_protocol.StyleClass)
    "menu";
  let simplified_chinese =
    descendant_with_identifier renderer picker "button.settings.language.zh-CN"
  in
  let system =
    descendant_with_identifier renderer picker "button.settings.language.system"
  in
  let arabic =
    descendant_with_identifier renderer picker "button.settings.language.ar"
  in
  check ~msg:"the picker retains the Simplified Chinese choice"
    (simplified_chinese <> -1);
  check ~msg:"the native picker renders the selected language"
    (property_bool renderer system Lui_protocol.Checked);
  check ~msg:"the picker retains the final main-branch language choice"
    (arabic <> -1);
  dispatch application (Lui_protocol.Change simplified_chinese);
  flush application;
  check_eq ~msg:"selecting a language updates LG settings state"
    (App.model application).language "zh-CN";
  check ~msg:"selecting a language dismisses its menu"
    (not (App.model application).settings_language_menu_open);
  send application Model.OpenSettingsLanguageMenu;
  send application (Model.ChooseSettingsLanguage "unknown");
  flush application;
  check_eq ~msg:"unknown language identifiers cannot enter LG state"
    (App.model application).language "zh-CN";
  check ~msg:"rejecting an unknown language still dismisses the menu"
    (not (App.model application).settings_language_menu_open)

let settings_community_links_use_a_typed_platform_boundary () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.OpenSettings;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let report_bug =
    descendant_with_identifier renderer root
      "link.settings.community.report-bug"
  in
  let github =
    descendant_with_identifier renderer root "link.settings.community.github"
  in
  check ~msg:"settings retain the issue tracker link" (report_bug <> -1);
  check ~msg:"settings retain the GitHub community link" (github <> -1);
  dispatch application (Lui_protocol.Press github);
  flush application;
  check_eq ~msg:"community navigation stays on the typed platform boundary"
    (App.model application).pending_effects
    [ Model.OpenExternalURLEffect (1, "https://github.com/logseq/logseq") ];
  check_eq ~msg:"the native bridge preserves the trusted community URL"
    (Native_bridge.encode_effect
       (Model.OpenExternalURLEffect (1, "https://github.com/logseq/logseq")))
    "{\"id\":1,\"kind\":\"open-external-url\",\"text\":\"https://github.com/logseq/logseq\"}"

let authentication_entry_is_lg_owned_and_idempotent () =
  let signed_out = Model.update (Model.initial ()) (Model.ApplyAuthentication ("signedOut", None)) in
  let opened = Model.update signed_out Model.SignIn in
  let duplicate = Model.update opened Model.SignIn in
  check ~msg:"LG opens the shared sign-in form" opened.authentication_form.opened;
  check_eq ~msg:"opening the form does not call a browser" opened.pending_effects [];
  check_eq ~msg:"repeated sign-in requests reuse the form" duplicate opened;
  let signed_in = Model.update opened (Model.ApplyAuthentication ("signedIn", None)) in
  let invalid = Model.update signed_in (Model.ApplyAuthentication ("unexpected", Some "bad")) in
  check_eq ~msg:"unknown platform authentication states are rejected" invalid signed_in;
  check_eq ~msg:"Cognito requests use a typed transport boundary"
    (Native_bridge.encode_effect (Model.SignInEffect (9, "{}")))
    "{\"id\":9,\"kind\":\"sign-in\",\"text\":\"{}\"}"

let authentication_screen_renders_from_lg_state () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyAuthentication ("signedOut", None));
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let screen =
    descendant_with_identifier renderer root "screen.authentication"
  in
  let sign_in =
    descendant_with_identifier renderer root "button.sign-in"
  in
  check ~msg:"signed-out authentication renders the LG entry screen"
    (screen <> -1);
  check_eq
    ~msg:
      "authentication replaces the graph picker instead of sharing the root"
    (descendant_with_identifier renderer root "screen.graph-picker")
    (-1);
  check_eq ~msg:"authentication replaces loaded journal content"
    (descendant_with_identifier renderer root "pane.journals")
    (-1);
  check_eq ~msg:"authentication replaces the journal loading surface"
    (descendant_with_identifier renderer root "journals.loading")
    (-1);
  check_eq ~msg:"authentication hides capture controls"
    (descendant_with_identifier renderer root "button.composer.expand")
    (-1);
  check_eq ~msg:"authentication hides search controls"
    (descendant_with_identifier renderer root "button.search")
    (-1);
  check_eq ~msg:"authentication hides the signed-in navigation header"
    (descendant_with_identifier renderer root "button.sidebar")
    (-1);
  check_eq ~msg:"authentication does not mount the native sidebar"
    (descendant_with_identifier renderer root "application.shell")
    (-1);
  check ~msg:"settings is accessible from the signed-out screen"
    (descendant_with_identifier renderer root "button.sidebar.settings" <> -1);
  check_eq ~msg:"authentication fills the available root height"
    (property_float renderer screen Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"authentication owns the full vertical container"
    (property_string renderer screen
       Lui_protocol.ContainerRelativeFrameValue)
    "vertical";
  check_eq ~msg:"authentication content is vertically centered"
    (property_string renderer screen Lui_protocol.MainAlignment)
    "center";
  check_eq ~msg:"authentication content is horizontally centered"
    (property_string renderer screen Lui_protocol.CrossAlignment)
    "center";
  check_eq ~msg:"authentication inherits the app theme background"
    (property_string renderer screen Lui_protocol.BackgroundValue)
    "<missing>";
  check_eq ~msg:"authentication uses main's prominent sign-in action"
    (property_string renderer sign_in Lui_protocol.VariantValue)
    "primary";
  check_eq ~msg:"the signed-out action is enabled"
    (descendant_enabled renderer root "button.sign-in")
    (Some true);
  dispatch application (Lui_protocol.Press sign_in);
  flush application;
  check ~msg:"the entry presents a shared LUI form"
    (descendant_with_identifier renderer root "sheet.authentication" <> -1);
  check_eq ~msg:"opening a form does not start authentication" (App.model application).pending_effects [];
  send application (Model.AuthenticationForm Auth_flow.Cancel);
  send application (Model.ApplyAuthentication ("signedIn", None));
  flush application;
  check_eq ~msg:"signed-in authentication dismisses the LG entry screen"
    (descendant_with_identifier renderer root "screen.authentication")
    (-1)

let local_graphs_remain_accessible_without_authentication () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    send application (Model.ApplyCoreSnapshot {
      (empty_core_projection ()) with
      graphs = [graph "local" "Local" false true];
      selected_graph_id = Some "local"; graph_name = Some "Local";
    });
    send application (Model.ApplyLocalGraphIds ["local"]);
    List.iter (fun state ->
      send application (Model.ApplyAuthentication (state, Some "Network unavailable"));
      flush application;
      let renderer = Lui_app.runtime application in
      let root = Lui_app.root_node application in
      check_eq ~msg:"local graphs never disappear behind authentication"
        (descendant_with_identifier renderer root "screen.authentication") (-1);
      check ~msg:"local journals remain mounted while signed out or signing in"
        (descendant_with_identifier renderer root "pane.journals" <> -1);
      check ~msg:"offline navigation remains available"
        (View_base.primary_sidebar_button_visible_ (Lui_app.model application));
      check ~msg:"offline users can open sync/account controls"
        (View_base.connection_control_visible_ (Lui_app.model application)))
      ["signedOut"; "signingIn"; "signedOut"];
    send application Model.OpenSettings;
    flush application;
    let renderer = Lui_app.runtime application in
    let root = Lui_app.root_node application in
    let sign_in = descendant_with_identifier renderer root "button.sign-in" in
    check ~msg:"offline settings offer sign-in instead of sign-out" (sign_in <> -1);
    check_eq (descendant_with_identifier renderer root "button.sign-out") (-1);
    dispatch application (Lui_protocol.Press sign_in);
    flush application;
    check ~msg:"offline graphs can open the shared login form"
      (descendant_with_identifier renderer root "sheet.authentication" <> -1);
    check ~msg:"opening the form does not authenticate"
      (not (List.exists (function Model.SignInEffect _ -> true | _ -> false) (App.model application).pending_effects));
    send application (Model.AuthenticationForm Auth_flow.Cancel);
    flush application;
    check ~msg:"dismissing sign-in leaves local journals mounted"
      (descendant_with_identifier renderer root "pane.journals" <> -1))
    [ios_backend (); kotlin_backend ()]

let sync_indicator_routes_to_sign_in_when_required () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    send application (Model.ApplyCoreSnapshot {
      (empty_core_projection ()) with
      graphs = [graph "local" "Local" false true];
      selected_graph_id = Some "local"; graph_name = Some "Local";
    });
    send application (Model.ApplyLocalGraphIds ["local"]);
    let press_indicator () =
      flush application;
      let renderer = Lui_app.runtime application in
      let indicator = descendant_with_identifier renderer (Lui_app.root_node application)
        (View_base.sync_accessibility_identifier (App.model application)) in
      check ~msg:"the local graph keeps its sync indicator visible" (indicator <> -1);
      dispatch application (Lui_protocol.Press indicator);
      flush application in
    let sign_in_ids () = List.filter_map (function
      | Model.SignInEffect (id, _) -> Some id | _ -> None)
      (App.model application).pending_effects in
    List.iter (fun state ->
      send application (Model.ApplyAuthentication (state, None));
      press_indicator ();
      check ~msg:"an authentication transition must not open sync details"
        (not (App.model application).sync_details_open);
      check_eq ~msg:"authentication transitions do not start overlapping sign-in"
        (sign_in_ids ()) []) ["restoring"; "signingOut"; "signingIn"];
    send application (Model.ApplyAuthentication ("signedOut", None));
    press_indicator ();
    check ~msg:"the signed-out indicator opens the shared sign-in form"
      (App.model application).authentication_form.opened;
    check ~msg:"sign-in replaces the sync status destination"
      (not (App.model application).sync_details_open);
    check_eq ~msg:"opening login does not call the host" (sign_in_ids ()) [];
    press_indicator ();
    check_eq (sign_in_ids ()) [];
    send application (Model.AuthenticationForm (Auth_flow.Edit ("email", "test@example.com")));
    send application (Model.AuthenticationForm (Auth_flow.Edit ("password", "password")));
    send application (Model.AuthenticationForm Auth_flow.Submit);
    flush application;
    let id = List.hd (sign_in_ids ()) in
    send application (Model.DequeueEffect id);
    send application (Model.ResolveEffect (id, true, "{\"signedIn\":true}"));
    flush application;
    let ids = sign_in_ids () in
    press_indicator ();
    check ~msg:"an authenticated indicator opens sync details"
      (App.model application).sync_details_open;
    check_eq ~msg:"authenticated indicator presses do not request sign-in" (sign_in_ids ()) ids)
    [ios_backend (); kotlin_backend ()]

let signed_out_users_can_choose_downloaded_graphs () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    send application (Model.ApplyCoreSnapshot {
      (empty_core_projection ()) with graphs = [graph "local" "Local" false true];
    });
    send application (Model.ApplyLocalGraphIds ["local"]);
    send application (Model.ApplyAuthentication ("signedOut", None));
    send application (Model.ApplyGraphLoading false);
    flush application;
    let renderer = Lui_app.runtime application in
    let root = Lui_app.root_node application in
    check ~msg:"downloaded graph picker is available without a selected graph"
      (descendant_with_identifier renderer root "screen.graph-picker" <> -1);
    check_eq (descendant_with_identifier renderer root "screen.authentication") (-1);
    send application (Model.RequestOpenGraph "local");
    flush application;
    check ~msg:"opening a downloaded graph does not require login"
      (List.exists (function Model.OpenGraphEffect (_, "local") -> true | _ -> false)
        (Lui_app.model application).pending_effects);
    send application (Model.ApplyLocalGraphIds []);
    flush application;
    check ~msg:"removing the last local graph restores the sign-in entry"
      (descendant_with_identifier renderer root "screen.authentication" <> -1))
    [ios_backend (); kotlin_backend ()]

let authentication_screen_uses_the_product_name_on_every_host () =
  List.iter
    (fun (backend, layout_count) ->
       let application = App.create backend in
       start application;
       send application (Model.ApplyAuthentication ("signedOut", None));
       flush application;
       let renderer = Lui_app.runtime application in
       let root = Lui_app.root_node application in
       check_eq ~msg:"the signed-out surface uses the installed product name"
         (descendant_count_with_property_string renderer root
            Lui_protocol.TextValue "Logseq")
         layout_count)
    [ (ios_backend (), 2); (kotlin_backend (), 1) ]

let outliner_editor_extension_contract_is_pinned () =
  check_eq ~msg:"the native editor registry must match the LG wire schema"
    (Lui_extension.fingerprint (View.outliner_editor_schema ()))
    "lui-extension-v1|15:outliner-editor|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:12:input-policy:string:required:none,13:focus-enabled:bool:required:none,17:completion-active:bool:required:none,18:caret-utf16-offset:int:required:none,18:selection-revision:int:required:none,5:title:string:required:none,8:block-id:string:required:none|events:11:text-change[18:caret-utf16-offset:int:required,5:title:string:required],12:caret-change[18:caret-utf16-offset:int:required],13:ime-dismissed[],13:paste-content[5:value:string:required],14:toolbar-action[18:caret-utf16-offset:int:required,5:title:string:required,6:action:string:required,9:composing:bool:required],19:start-numbered-list[18:caret-utf16-offset:int:required,5:title:string:required],21:composing-text-change[18:caret-utf16-offset:int:required,5:title:string:required],5:paste[18:caret-utf16-offset:int:required,5:title:string:required],6:return[18:caret-utf16-offset:int:required,5:title:string:required],9:backspace[16:selection-length:int:required,5:title:string:required]"

let outliner_block_content_extension_contract_is_pinned () =
  check_eq ~msg:"the rich block renderer must match the LG wire schema"
    (Lui_extension.fingerprint (View.outliner_block_content_schema ()))
    "lui-extension-v1|22:outliner-block-content|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:10:asset-type:string:required:none,10:local-path:string:required:none,11:interaction:string:optional:none,11:markup-json:string:required:none,11:row-actions:string:optional:none,12:is-completed:bool:required:none,18:show-code-language:bool:optional:none,18:youtube-target-url:string:required:none,5:title:string:required:none,8:block-id:string:required:none,8:is-asset:bool:required:none|events:10:drag-start[4:uuid:string:required],10:set-status[4:uuid:string:required,5:count:int:required],11:menu-action[7:payload:string:required],16:toggle-selection[4:uuid:string:required],4:drop[4:uuid:string:required,9:placement:string:required],4:edit[4:uuid:string:required],9:open-node[4:uuid:string:required]"

let native_navigation_stack_extension_contract_is_pinned () =
  let schema =
    Lui_extension.schema (View.extension_registry ())
      "native-navigation-stack"
  in
  let fingerprint =
    match schema with
    | Some current -> Some (Lui_extension.fingerprint current)
    | None -> None
  in
  check_eq
    ~msg:"native navigation must share one pinned LG and Swift wire contract"
    fingerprint
    (Some
       "lui-extension-v1|23:native-navigation-stack|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:10:back-depth:int:required:none,16:selection-active:bool:optional:none,26:composer-dismissal-enabled:bool:required:none,28:bottom-occupies-layout-space:bool:required:none,5:depth:int:required:none,5:title:string:required:none|events:16:dismiss-composer[],16:viewport-changed[5:width:int:required],4:back[5:count:int:required]")

let native_search_presentation_extension_contract_is_pinned () =
  let schema =
    Lui_extension.schema (View.extension_registry ())
      "native-search-presentation"
  in
  let fingerprint =
    match schema with
    | Some current -> Some (Lui_extension.fingerprint current)
    | None -> None
  in
  check_eq
    ~msg:"search must use a distinct native full-screen navigation contract"
    fingerprint
    (Some
       "lui-extension-v1|26:native-search-presentation|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:10:back-title:string:optional:none,11:clear-title:string:optional:none,11:close-title:string:optional:none,12:status-title:string:optional:none,28:bottom-occupies-layout-space:bool:required:none,5:depth:int:required:none,5:query:string:required:none,5:title:string:required:none,9:presented:bool:required:none|events:13:query-changed[5:query:string:required],4:back[5:count:int:required],7:dismiss[],7:present[]")

let liquid_glass_is_a_native_local_tweak () =
  let registry = View.extension_registry () in
  let schema = Lui_extension.schema registry "liquid-glass" in
  check ~msg:"app-specific appearance does not expand the standard LUI protocol"
    (Lui_extension.is_tweak registry "liquid-glass");
  check_eq ~msg:"the native tweak registry must match the LG wire schema"
    (match schema with
     | Some current -> Some (Lui_extension.tweak_fingerprint current)
     | None -> None)
    (Some
       "lui-tweak-v1|12:liquid-glass|profiles:android/kotlin,ios/swiftui|properties:5:shape:string:required:none")

let extension_kind runtime node =
  Hashtbl.find_opt runtime.Lui_runtime.runtime_extension_nodes node

let outliner_drag_selects_once_and_drop_keeps_placement () =
  let unselected = App.create (ios_backend ()) in
  let selected = App.create (ios_backend ()) in
  start unselected;
  send unselected (Model.BeginOutlinerDrag "source");
  flush unselected;
  check_eq ~msg:"dragging an unselected block first selects it through the core"
    (App.model unselected).pending_effects
    [ Model.LongPressOutlinerBlockEffect (1, "source") ];
  start selected;
  send selected
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [ "source" ] [] false []);
  flush selected;
  send selected (Model.BeginOutlinerDrag "source");
  flush selected;
  check_eq ~msg:"dragging an already selected block does not toggle selection"
    (App.model selected).pending_effects [];
  send selected (Model.DropOutlinerBlocks ("target", "inside"));
  flush selected;
  check_eq ~msg:"drop placement crosses the typed LG boundary unchanged"
    (App.model selected).pending_effects
    [ Model.DropOutlinerBlocksEffect (1, "target", "inside") ];
  check_eq ~msg:"the native bridge preserves the drop target and placement"
    (Native_bridge.encode_effect
       (Model.DropOutlinerBlocksEffect (9, "target", "after")))
    "{\"id\":9,\"kind\":\"drop-outliner-blocks\",\"text\":\"target\",\"metadata\":\"after\"}"

let initial_shell_renders_the_graph_picker_without_a_selected_graph () =
  let application = App.create (ios_backend ()) in
  let remote = graph "remote" "Remote graph" false true in
  start application;
  flush application;
  let renderer = Lui_app.runtime application in
  let main = main_root renderer application in
  let picker = child_with_identifier renderer main "screen.graph-picker" in
  check_eq ~msg:"the shell starts without an invented graph"
    (App.model application).selected_graph None;
  check ~msg:"an empty launch matches main's graph picker" (picker <> -1);
  check_eq ~msg:"the launch picker bypasses journal navigation chrome"
    (extension_node application "native-navigation-stack")
    (-1);
  check ~msg:"the launch picker can create a graph"
    (child_with_identifier renderer picker "button.graph-add" <> -1);
  send application Model.OpenSidebar;
  flush application;
  let drawer =
    descendant_with_node_kind renderer (Lui_app.root_node application)
      Lui_protocol.Drawer
  in
  check_eq ~msg:"the graph picker keeps sidebar content non-interactive"
    (property_bool renderer drawer Lui_protocol.Enabled)
    false;
  check_eq ~msg:"the graph picker cannot reveal a retained open drawer"
    (property_bool renderer drawer Lui_protocol.Selected)
    false;
  send application Model.CloseSidebar;
  flush application;
  send application
    (Model.ApplyCoreSnapshot
       { (empty_core_projection ()) with graphs = [ remote ] });
  flush application;
  let updated_main = main_root renderer application in
  let updated_picker =
    child_with_identifier renderer updated_main "screen.graph-picker"
  in
  let graph_row =
    descendant_with_identifier renderer updated_picker "graph.remote"
  in
  let graph_scroll =
    descendant_with_node_kind renderer updated_picker Lui_protocol.Scroll
  in
  check ~msg:"catalog updates retain the launch picker" (graph_row <> -1);
  check ~msg:"the graph catalog uses a plain scrolling list"
    (graph_scroll <> -1);
  check_eq ~msg:"a graph row keeps native list-item interaction"
    (node renderer graph_row)
    (Some Lui_protocol.ListItem);
  check_eq ~msg:"graph rows do not add graph-type icons"
    (descendant_count_with_node_kind renderer graph_row Lui_protocol.Icon)
    0;
  check_eq ~msg:"graph rows use a compact horizontal inset"
    (property_int renderer graph_row Lui_protocol.PaddingHorizontal)
    12;
  check_eq ~msg:"graph rows keep a comfortable touch target"
    (property_int renderer graph_row Lui_protocol.MinHeight)
    44;
  check_eq ~msg:"graph rows do not use card backgrounds"
    (property renderer graph_row Lui_protocol.BackgroundValue)
    None;
  dispatch application (Lui_protocol.Press graph_row);
  flush application;
  check_eq ~msg:"a launch graph uses the typed graph lifecycle"
    (App.model application).pending_effects
    [ Model.OpenGraphEffect (1, "remote") ]

let graph_picker_not_ready_status_matches_main_copy () =
  let application = App.create (ios_backend ()) in
  let preparing = graph "preparing" "Preparing graph" false false in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       { (empty_core_projection ()) with graphs = [ preparing ] });
  flush application;
  let renderer = Lui_app.runtime application in
  let picker =
    child_with_identifier renderer (main_root renderer application)
      "screen.graph-picker"
  in
  let status =
    descendant_with_identifier renderer picker "graph.status.preparing"
  in
  check_eq ~msg:"the unavailable graph explanation matches main"
    (property_string renderer status Lui_protocol.TextValue)
    "Graph is not ready for sync."

let graph_picker_matches_main_layout_actions_errors_and_overflow_menu () =
  let application = App.create (ios_backend ()) in
  start application;
  flush application;
  let renderer = Lui_app.runtime application in
  let main = main_root renderer application in
  let picker = child_with_identifier renderer main "screen.graph-picker" in
  let add = child_with_identifier renderer picker "button.graph-add" in
  let refresh =
    child_with_identifier renderer picker "button.graphs.refresh"
  in
  let overflow =
    descendant_with_identifier renderer picker "button.connection"
  in
  check_eq ~msg:"the picker preserves main's vertical spacing"
    (property_int renderer picker Lui_protocol.Gap)
    20;
  check_eq ~msg:"the picker preserves main's page inset"
    (property_int renderer picker Lui_protocol.PaddingValue)
    24;
  check_eq ~msg:"a long graph catalog remains pinned below the safe area"
    (property_string renderer picker Lui_protocol.MainAlignment)
    "start";
  check_eq ~msg:"the picker is constrained to the navigation viewport"
    (property_string renderer picker Lui_protocol.ContainerRelativeFrameValue)
    "vertical";
  check_eq ~msg:"the picker fills the available navigation height"
    (property_float renderer picker Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"the add action is a plain text button"
    (property_string renderer add Lui_protocol.VariantValue)
    "ghost";
  check_eq ~msg:"the refresh action is a plain text button"
    (property_string renderer refresh Lui_protocol.VariantValue)
    "ghost";
  check ~msg:"the picker renders the overflow menu in its header"
    (overflow <> -1);
  check_eq ~msg:"the picker does not render a second connection control"
    (descendant_count_with_identifier renderer main "button.connection")
    1;
  let settings_item =
    menu_item_with_text renderer overflow "Settings"
  in
  check ~msg:"the overflow menu exposes a Settings item"
    (settings_item <> -1);
  if settings_item <> -1 then dispatch application (Lui_protocol.Press settings_item);
  flush application;
  check ~msg:"the overflow menu routes settings through LG"
    (App.model application).settings_open;
  send application
    (Model.SyncFailed "graph_discovery_failed\nConnection refused");
  flush application;
  let main = main_root renderer application in
  let picker = child_with_identifier renderer main "screen.graph-picker" in
  let banner = child_with_identifier renderer picker "error.banner" in
  check_eq ~msg:"graph discovery diagnostics do not render inside the picker" banner (-1);
  check ~msg:"graph discovery diagnostics enter the host log"
    (List.mem "graph_discovery_failed\nConnection refused" (reported_errors (App.model application)))

let kotlin_graph_picker_uses_a_material_empty_state () =
  let application = App.create (kotlin_backend ()) in
  start application;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let picker =
    descendant_with_identifier renderer root "screen.graph-picker"
  in
  let title =
    descendant_with_identifier renderer picker "title.graph-picker"
  in
  let empty_state =
    descendant_with_identifier renderer picker "empty.graph-picker"
  in
  let add = descendant_with_identifier renderer picker "button.graph-add" in
  let refresh =
    descendant_with_identifier renderer picker "button.graphs.refresh"
  in
  check_eq ~msg:"the Material picker fills the available screen width"
    (property_string renderer picker Lui_protocol.CrossAlignment)
    "stretch";
  check_eq ~msg:"the Material title uses a compact app-bar scale"
    (property_int renderer title Lui_protocol.HeadingLevel)
    3;
  check ~msg:"an empty catalog renders a purposeful Material empty state"
    (empty_state <> -1);
  check_eq ~msg:"Add graph is the empty state's primary action"
    (property_string renderer add Lui_protocol.VariantValue)
    "primary";
  check_eq ~msg:"Add graph uses the Android Material add icon"
    (property_string renderer add Lui_protocol.InlineIconName)
    "app:add";
  check_eq ~msg:"Refresh uses the Android Material sync icon"
    (property_string renderer refresh Lui_protocol.InlineIconName)
    "app:sync-status"

let persisted_graph_loading_hides_the_launch_picker () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyGraphLoading true);
  flush application;
  let renderer = Lui_app.runtime application in
  let main = main_root renderer application in
  check ~msg:"a persisted graph renders the main loading state"
    (child_with_identifier renderer main "journals.loading" <> -1);
  check_eq ~msg:"the launch picker does not flash while a graph loads"
    (child_with_identifier renderer main "screen.graph-picker")
    (-1);
  send application (Model.ApplyGraphLoading false);
  flush application;
  check ~msg:"the empty catalog picker appears after loading completes"
    (child_with_identifier renderer (main_root renderer application)
       "screen.graph-picker"
    <> -1);
  send application (Model.ApplyGraphLoading true);
  flush application;
  let main = main_root renderer application in
  let loading = child_with_identifier renderer main "journals.loading" in
  check_eq ~msg:"iOS graph loading shows a native activity indicator"
    (node renderer (List.hd (children renderer loading)))
    (Some Lui_protocol.Spinner);
  check_eq ~msg:"loading fills the available content height"
    (property_float renderer loading Lui_protocol.GrowValue) 1.0;
  check_eq ~msg:"loading is vertically centered"
    (property_string renderer loading Lui_protocol.MainAlignment) "center";
  check_eq ~msg:"loading is horizontally centered"
    (property_string renderer loading Lui_protocol.CrossAlignment) "center";
  check_eq ~msg:"iOS loading has no text label"
    (List.length (children renderer loading)) 1;
  check_eq ~msg:"the picker stays hidden until the catalog is ready"
    (child_with_identifier renderer main "screen.graph-picker")
    (-1);
  let cached =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "local";
      graph_loading = true;
      outliner_rows =
        [ journal_outline_row "cached" "journal" "Cached" "Today" 20260827 0 ];
    }
  in
  check ~msg:"cached journals remain visible during a background reload"
    (View_base.journal_root_visible_ cached)

let kotlin_loading_and_errors_use_material_feedback_surfaces () =
  let application = App.create (kotlin_backend ()) in
  let local = graph "local" "Local graph" false true in
  start application;
  send application (Model.ApplyGraphLoading true);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let loading =
    descendant_with_identifier renderer root "journals.loading"
  in
  let spinner =
    descendant_with_identifier renderer loading "spinner.graph-loading"
  in
  check_eq ~msg:"Android graph restore uses Material progress feedback"
    (node renderer spinner)
    (Some Lui_protocol.Spinner);
  check_eq ~msg:"Android graph restore is centered by the surrounding stack"
    (property_string renderer loading Lui_protocol.AlignmentValue)
    "center";
  let label = List.find (fun id -> node renderer id = Some Lui_protocol.Text) (children renderer loading) in
  check_eq ~msg:"An empty catalog shows the graph loading label"
    (property_string renderer label Lui_protocol.TextValue) "Loading graphs";
  send application (Model.ApplyGraphLoading false);
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graphs = [ local ];
         selected_graph_id = None;
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.ShowGraphs;
  send application (Model.RequestDeleteGraph "local");
  send application Model.ConfirmDeleteGraph;
  send application (Model.DequeueEffect 1);
  send application
    (Model.ResolveEffect (1, false, "Could not delete graph"));
  flush application;
  let root = main_root renderer application in
  let surface =
    descendant_with_identifier renderer root "layout.error.banner"
  in
  check_eq ~msg:"Android diagnostics do not render inside the page" surface (-1);
  check ~msg:"Android diagnostics enter the host log"
    (List.mem "Could not delete graph" (reported_errors (App.model application)))

let graph_and_sync_actions_update_retained_status_in_place () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyAuthentication ("signedIn", None));
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let chrome = children renderer navigation in
  let title = List.nth chrome 2 in
  let sidebar_control =
    List.nth (children renderer (List.nth chrome 1)) 0
  in
  let more = descendant_with_identifier renderer (List.nth chrome 4) "button.journals.more" in
  let calendar = descendant_with_identifier renderer more "button.journal-calendar" in
  let find_sync id = descendant_with_identifier renderer more id in
  send application Model.BeginSync;
  flush application;
  List.iter
    (fun control ->
       check_eq ~msg:"journal header actions keep semantic ghost styling"
         (property_string renderer control Lui_protocol.VariantValue)
         "ghost")
    [ sidebar_control ];
  check_eq (descendant_with_identifier renderer (List.nth chrome 3) "button.journal-calendar") (-1);
  check_eq (node renderer calendar) (Some Lui_protocol.MenuItem);
  check_eq (property_string renderer calendar Lui_protocol.InlineIconName) "app:calendar";
  let sync_control = find_sync "sync.connected" in
  check_eq ~msg:"the trailing More menu contains a native sync status item"
    (node renderer sync_control) (Some Lui_protocol.MenuItem);
  check_eq (property_string renderer sync_control Lui_protocol.InlineIconName) "app:status-dot";
  check_eq (property_string renderer sync_control Lui_protocol.ForegroundValue) "warning-foreground";
  let graph_switch = descendant_with_identifier renderer title "button.graph-switch" in
  check_eq ~msg:"the journal root uses the selected graph as its header title"
    (property_string renderer graph_switch Lui_protocol.TextValue)
    "Work";
  check_eq ~msg:"begin sync exposes progress"
    (property_string renderer sync_control Lui_protocol.TextValue)
    "Syncing";
  check_eq ~msg:"sync changes retain the native status node"
    (find_sync "sync.connected")
    sync_control;
  send application Model.SyncSucceeded;
  flush application;
  check_eq ~msg:"success is visible"
    (property_string renderer sync_control Lui_protocol.TextValue)
    "Synced";
  check_eq (property_string renderer sync_control Lui_protocol.ForegroundValue) "success-foreground";
  send application (Model.SyncFailed "Network unavailable");
  flush application;
  check_eq ~msg:"the compact control matches main's failure label"
    (property_string renderer (find_sync "sync.failed") Lui_protocol.TextValue)
    "Sync failed";
  dispatch application (Lui_protocol.Press (find_sync "sync.failed"));
  flush application;
  check ~msg:"the menu item opens sync details" (App.model application).sync_details_open;
  send application Model.CloseSyncDetails;
  dispatch application (Lui_protocol.Press calendar);
  flush application;
  check ~msg:"the calendar action reaches native presentation"
    (List.exists (function Model.PresentJournalCalendarEffect _ -> true | _ -> false)
       (App.model application).pending_effects)

let kotlin_journal_calendar_uses_the_shared_native_presentation_effect () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let more = descendant_with_identifier renderer (Lui_app.root_node application) "button.journals.more" in
  let calendar = descendant_with_identifier renderer more "button.journal-calendar" in
  check_eq ~msg:"Android journals expose the calendar in the overflow menu"
    (node renderer calendar) (Some Lui_protocol.MenuItem);
  dispatch application (Lui_protocol.Press calendar);
  flush application;
  check ~msg:"Android calendar uses the shared presentation effect"
    (List.exists (function Model.PresentJournalCalendarEffect _ -> true | _ -> false)
       (App.model application).pending_effects)

let existing_icons_render_and_clear_across_graphs () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let apply fields =
      let response = Yojson.Basic.to_string (`Assoc ["ok", `Bool true; "result", `Assoc fields]) in
      let projection = match Response_snapshot.decode_response response with Ok value -> value | Error message -> fail message in
      send application (Model.ApplyCoreSnapshot projection); flush application in
    let descriptor = `Assoc ["type", `String "tabler-icon"; "id", `String "Rocket"; "color", `String "#fb434c"] in
    apply ["selectedGraphId", `String "icons"; "graphName", `String "Icons";
      "favorites", `List [`Assoc ["uuid", `String "page"; "title", `String "Project"]];
      "selectedPage", `Assoc ["uuid", `String "page"; "title", `String "Project"];
      "nodeIcons", `Assoc ["page", descriptor; "block", descriptor];
      "outlinerRows", `List [`Assoc ["depth", `Int 0; "block", `Assoc ["uuid", `String "block"; "title", `String "Node"; "pageId", `String "page"]]]];
    let runtime = Lui_app.runtime application in
    let icon_count () = Hashtbl.fold (fun _ name count -> if name = "node-icon" then count + 1 else count)
      runtime.Lui_runtime.runtime_extension_nodes 0 in
    check ~msg:"favorites and the page header render existing colored icons" (icon_count () >= 2);
    apply ["selectedGraphId", `String "icons"; "isOutlinerContentPatch", `Bool true;
      "nodeIcons", `Assoc ["page", `Null; "block", `Null]];
    check_eq ~msg:"removing graph icons clears mounted headers and sidebar rows" (icon_count ()) 0;
    let block = descendant_with_identifier runtime (Lui_app.root_node application) "outliner.block.block" in
    if extension_node application "outliner-block-row" <> -1 then
      check_eq ~msg:"removing a graph icon clears the retained native row payload"
        (Yojson.Basic.Util.member "nodeIcon" (native_row_payload application block)) `Null;
    apply ["selectedGraphId", `String "other"; "graphName", `String "Other";
      "selectedPage", `Assoc ["uuid", `String "page"; "title", `String "Project"]];
    check_eq ~msg:"a second graph cannot inherit cached node icons" (icon_count ()) 0)
    [ios_backend; kotlin_backend]

let sync_details_show_websocket_server_rejections () =
  let module R = Rpc_test in
  let session, _, _, _ = R.sync_driver_session () in
  let generation = R.sync_generation (R.begin_sync_transport session) in
  ignore (R.sync_event session generation "opened" []);
  let rejected = R.sync_event session generation "frame"
    ["body", `String {|{"type":"error","code":"permission_denied","message":"Graph access denied"}|}] in
  let response = Yojson.Basic.to_string (`Assoc ["ok", `Bool true; "result", rejected]) in
  let projection = match Response_snapshot.decode_response response with
    | Ok value -> value | Error message -> fail message in
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application Model.OpenSyncDetails;
  flush application;
  let renderer = Lui_app.runtime application in
  let error = descendant_with_identifier renderer (Lui_app.root_node application) "sync.error" in
  check_eq ~msg:"WebSocket diagnostics do not render in Sync status" error (-1);
  check ~msg:"the server's message enters the host log"
    (List.exists (contains "Graph access denied") (reported_errors (App.model application)))

let sync_details_show_every_server_rejection () =
  let module R = Rpc_test in
  List.iter (fun (semantic, status, body, expected) ->
    let session, _, _ = R.retry_asset_session () in
    let application = App.create (ios_backend ()) in
    start application;
    let apply result =
      let response = Yojson.Basic.to_string (`Assoc ["ok", `Bool true; "result", result]) in
      let projection = match Response_snapshot.decode_response response with
        | Ok value -> value | Error message -> fail message in
      send application (Model.ApplyCoreSnapshot projection); flush application in
    apply (R.response_result (R.dispatch_json session "startWebSocket" ""));
    let request = R.proxy_asset_upload session in
    let request = if semantic then
      R.required_pending (R.pending_completion session request (`Int 200) (`String "{}") `Null)
      else request in
    apply (R.pending_completion session request (`Int status) (`String body) `Null);
    if not semantic && (status = 429 || status >= 500) then begin
      check ~msg:"A retryable upload stays in progress until its retries are exhausted"
        (View_base.sync_label (App.model application) <> "Sync failed");
      for _ = 1 to 3 do
        apply (R.pending_completion session request (`Int status) (`String body) `Null)
      done
    end;
    send application Model.OpenSyncDetails;
    flush application;
    let assert_error () =
      let renderer = Lui_app.runtime application in
      let error = descendant_with_identifier renderer (Lui_app.root_node application) "sync.error" in
      check_eq ~msg:("server rejection stays out of the status sheet: " ^ expected) error (-1);
      check ~msg:"the host log retains the server's actual rejection"
        (List.exists (contains expected) (reported_errors (App.model application)));
      check_eq ~msg:"a server rejection cannot look like an indefinitely active sync"
        (View_base.sync_label (App.model application)) "Sync failed" in
    assert_error ();
    apply (R.response_result (Yojson.Basic.from_string (Rpc_session.snapshot_visible session)));
    assert_error ())
    [false, 401, {|{"error":"authentication expired"}|}, "authentication expired";
     false, 400, {|{"code":"bad_request","errors":["Unsupported operation"]}|}, "Unsupported operation";
     false, 403, "upload permission denied", "upload permission denied";
     false, 429, {|{"error":"rate limited"}|}, "rate limited";
     false, 503, {|{"message":"service unavailable"}|}, "service unavailable";
     true, 200, {|{"type":"tx/reject","reason":"stale","t":42}|}, "stale";
     true, 200, {|{"type":"tx/reject","reason":"db transact failed","error-detail":"DB write failed with invalid data: missing Page type 中文 😀"}|}, "missing Page type 中文 😀"]

let sync_details_render_projected_cursor_and_trigger_the_existing_pump () =
  let application = App.create (ios_backend ()) in
  let projection =
    {
      (empty_core_projection ()) with
      selected_graph_id = Some "work";
      graph_name = Some "Work";
      sync_connected = true;
      applied_server_t = Some 42;
      has_pending_semantic_operations = true;
      has_pending_sync_request = false;
    }
  in
  start application;
  send application (Model.ApplyAuthentication ("signedIn", None));
  send application (Model.SelectGraph "Work");
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  check_eq ~msg:"projected pending work keeps the compact status syncing"
    (App.model application).sync_state Model.SyncingState;
  let renderer = Lui_app.runtime application in
  let application_root = Lui_app.root_node application in
  let sync_button =
    descendant_with_identifier renderer application_root "sync.connected"
  in
  dispatch application (Lui_protocol.Press sync_button);
  flush application;
  check ~msg:"sync detail presentation is LG-owned"
    (App.model application).sync_details_open;
  let cursor =
    descendant_with_identifier renderer application_root "sync.cursor"
  in
  let pending =
    descendant_with_identifier renderer application_root "sync.pending"
  in
  let sheet =
    descendant_with_identifier renderer application_root "sheet.sync-status"
  in
  let form_node =
    descendant_with_identifier renderer application_root "form.sync-status"
  in
  let status_row =
    descendant_with_identifier renderer application_root "row.sync.status"
  in
  let done_button =
    descendant_with_identifier renderer application_root "button.sync.done"
  in
  let sync_now =
    descendant_with_identifier renderer application_root "button.sync-now"
  in
  check_eq ~msg:"sync details keep the title in the native header like the journal calendar"
    (property_string renderer sheet Lui_protocol.StyleClass)
    "navigation-form navigation-inline-title";
  check_eq ~msg:"sync details open in a compact native sheet like the journal calendar"
    (property_string renderer sheet Lui_protocol.Detents)
    "medium";
  check_eq ~msg:"sync details expose native Form rows"
    (node renderer form_node)
    (Some Lui_protocol.Column);
  check_eq ~msg:"sync values use native Form rows"
    (node renderer status_row)
    (Some Lui_protocol.ListItem);
  check_eq ~msg:"Done stays in the native confirmation toolbar placement"
    (property_string renderer done_button Lui_protocol.StyleClass)
    "confirmation-action";
  check_eq ~msg:"Sync now uses the native Form button interaction"
    (node renderer sync_now)
    (Some Lui_protocol.Button);
  check_eq ~msg:"the authoritative server cursor is visible"
    (property_string renderer cursor Lui_protocol.TextValue)
    "42";
  check_eq ~msg:"pending semantic work is visible"
    (property_string renderer pending Lui_protocol.TextValue)
    "Waiting to save";
  dispatch application (Lui_protocol.Press sync_now);
  flush application;
  check_eq ~msg:"manual reconnect is distinct from the automatic pending sync pump"
    (List.map (fun eff ->
       Yojson.Basic.Util.member "kind" (Yojson.Basic.from_string (Native_bridge.encode_effect eff)))
       (App.model application).pending_effects)
    [ `String "sync-pending"; `String "sync-now" ];
  let settled = { projection with has_pending_semantic_operations = false } in
  send application (Model.ApplyCoreSnapshot settled);
  flush application;
  check_eq ~msg:"the status indicator turns green when sync settles"
    (View_base.sync_indicator_foreground (App.model application))
    "success-foreground";
  check_eq ~msg:"Sync now disappears from the open sheet when the indicator is green"
    (descendant_with_identifier renderer application_root "button.sync-now") (-1);
  send application (Model.ApplyCoreSnapshot { settled with pending_sync_error = Some "Sync failed" });
  flush application;
  check ~msg:"a pending sync error restores Sync now in the open sheet"
    (descendant_with_identifier renderer application_root "button.sync-now" <> -1)

let automatic_pending_sync_never_requests_a_socket_restart () =
  let projection = { (empty_core_projection ()) with
    selected_graph_id = Some "work"; graph_name = Some "Work";
    sync_connected = true; has_pending_semantic_operations = true } in
  let kind eff = Yojson.Basic.Util.member "kind"
      (Yojson.Basic.from_string (Native_bridge.encode_effect eff)) in
  let application = App.create (ios_backend ()) in
  start application;
  let publish projection = send application (Model.ApplyCoreSnapshot projection); flush application in
  publish projection;
  for _ = 1 to 12 do
    let model = App.model application in
    check_eq ~msg:"a pending projection requests uploads without restarting the subscription"
      (List.map kind model.pending_effects) [`String "sync-pending"];
    let eff = List.hd model.pending_effects in
    let id = Model.effect_id eff in
    send application (Model.DequeueEffect id); flush application;
    publish projection;
    check_eq ~msg:"in-flight pump requests coalesce across socket projections"
      (App.model application).pending_effects [];
    send application (Model.ResolveEffect (id, true, "")); flush application;
    check_eq ~msg:"completing the pump must not schedule itself"
      (App.model application).pending_effects [];
    publish projection
  done;
  let offline = { projection with sync_connected = false } in
  publish offline;
  check_eq ~msg:"offline pending work cannot bypass reconnect backoff"
    (List.map kind (App.model application).pending_effects) [`String "sync-pending"];
  let empty = App.create (ios_backend ()) in
  start empty;
  send empty (Model.ApplyCoreSnapshot (empty_core_projection ()));
  flush empty;
  check_eq ~msg:"idle graphs do not start an upload pump" (App.model empty).pending_effects []

let effect_completion_requests_uploads_without_restarting_the_socket () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.SaveUISession;
  send application (Model.DequeueEffect 1);
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    is_pending_sync_projection = true; has_pending_semantic_operations = true });
  send application (Model.ResolveEffect (1, true, ""));
  flush application;
  check_eq ~msg:"successful effects resume only the pending upload pump"
    (List.map (fun eff -> Yojson.Basic.Util.member "kind"
       (Yojson.Basic.from_string (Native_bridge.encode_effect eff)))
       (App.model application).pending_effects) [`String "sync-pending"]

let sync_details_show_the_last_sync_failure () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.SyncFailed "Network unavailable");
  send application Model.OpenSyncDetails;
  flush application;
  let renderer = Lui_app.runtime application in
  let error =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "sync.error"
  in
  check_eq ~msg:"sync diagnostics do not render in the status sheet" error (-1);
  check ~msg:"sync diagnostics enter the host log"
    (List.mem "Network unavailable" (reported_errors (App.model application)))

let pending_sync_patches_preserve_the_current_screen_and_cursor () =
  let full =
    {
      (empty_core_projection ()) with
      graph_name = Some "Work";
      sync_connected = true;
      applied_server_t = Some 42;
      has_pending_semantic_operations = true;
    }
  in
  let current =
    Model.update { (Model.initial ()) with authentication_state = "signedIn" }
      (Model.ApplyCoreSnapshot full)
  in
  let patch =
    {
      (empty_core_projection ()) with
      is_pending_sync_patch = true;
      has_pending_semantic_operations = false;
      has_pending_sync_request = false;
    }
  in
  let updated = Model.update current (Model.ApplyCoreSnapshot patch) in
  check_eq ~msg:"pending transport patches do not clear graph state"
    updated.selected_graph (Some "Work");
  check_eq ~msg:"pending transport patches preserve the server cursor"
    updated.applied_server_t (Some 42);
  check ~msg:"pending transport patches update their owned sync flags"
    (not updated.has_pending_semantic_operations);
  check_eq ~msg:"finishing pending work clears the syncing indicator"
    (View_base.sync_indicator_label updated)
    "Synced";
  check_eq ~msg:"finishing pending work restores the green indicator"
    (View_base.sync_indicator_foreground updated)
    "success-foreground";
  let offline =
    Model.update
      { current with Model.sync_state = Model.OfflineState }
      (Model.ApplyCoreSnapshot patch)
  in
  check_eq ~msg:"a pending patch cannot invent a connection"
    (View_base.sync_indicator_label offline)
    "Not connected"

let outline_row uuid title =
  {
    Model.row_uuid = uuid;
    row_loaded = true;
    row_cached = false;
    row_metadata_json = "{}"; row_task_dates_json = ""; row_list_number = None; row_list_marker = None;
    row_display_type = None;
    row_is_embed = false;
    row_embed_source_uuid = None;
    row_embed_children = [];
    row_title = title;
    markup_json = "[]"; query_json = "";
    youtube_target_url = None;
    row_breadcrumb = "";
    row_breadcrumbs = [];
    opens_as_page = false;
    depth = 0;
    has_children = false;
    is_collapsed = false;
    is_asset = false;
    asset_type = None;
    local_path = None;
    row_priority = None;
    row_status = None;
    tags = [];
    sync_status = None;
    page_id = "";
    journal_title = None;
    journal_day = None;
  }

let graph_catalog_patches_preserve_the_active_editor_state () =
  let current =
    {
      (Model.initial ()) with
      Model.composer_expanded = true;
      composer_draft = "Editing now";
      journal_outliner_rows =
        [
          journal_outline_row "block-a" "page-a" "Existing" "Journal"
            20260901 0;
        ];
    }
  in
  let graph = graph "graph-a" "Graph A" false true in
  let patch =
    {
      (empty_core_projection ()) with
      is_graph_catalog_patch = true;
      graph_name = Some "Graph A";
      selected_graph_id = Some "graph-a";
      graphs = [ graph ];
    }
  in
  let updated = Model.update current (Model.ApplyCoreSnapshot patch) in
  check_eq ~msg:"catalog refreshes preserve the active composer"
    updated.composer_draft "Editing now";
  check_eq ~msg:"catalog refreshes preserve journal rows"
    updated.journal_outliner_rows current.journal_outliner_rows;
  check_eq ~msg:"catalog refreshes update their owned graph list"
    updated.graphs [ graph ]

let sidebar_state_and_page_selection_are_owned_by_lg () =
  let favorite = { Model.uuid = "page-a"; title = "Favorite"; page_journal_day = None} in
  let recent = { Model.uuid = "page-b"; title = "Recent"; page_journal_day = None} in
  let journal_row =
    journal_outline_row "page-a-root" "page-a" "Loaded journal content"
      "Favorite" 20260829 0
  in
  let opened = Model.update (Model.initial ()) Model.OpenSidebar in
  let projected =
    Model.update opened
      (apply_core_snapshot None
         {
           Model.favorites = [ favorite ];
           recent_pages = [ recent ];
           selected_page = None;
           selected_page_journal_day = None;
           selected_page_is_tag = false;
           selected_page_is_property = false;
           result_views_json = "";
           properties_json = "";
    related_rows = [];
           linked_reference_rows = [];
         }
         [] false "" [] [] None None [] [] [ journal_row ] false [])
  in
  let selected = Model.update projected (Model.SelectSidebarPage "page-a") in
  let selected_row =
    journal_outline_row "selected-page-row" "page-a" "Authoritative content"
      "Favorite" 20260829 0
  in
  let selected_sidebar =
    {
      Model.favorites = [ favorite ];
      recent_pages = [ recent ];
      selected_page = Some favorite;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
    related_rows = [];
      linked_reference_rows = [];
    }
  in
  let reconciled =
    Model.update selected
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "test-graph";
           sidebar = selected_sidebar;
           journal_outliner_rows = [ selected_row ];
           outliner_rows = [ selected_row ];
         })
  in
  let journals = Model.update selected Model.ShowJournals in
  check ~msg:"sidebar presentation is LG-owned" opened.sidebar_open;
  check_eq ~msg:"favorites come from the core projection" projected.favorites
    [ favorite ];
  check_eq ~msg:"recent pages come from the core projection"
    projected.recent_pages [ recent ];
  check_eq ~msg:"loaded sidebar pages expose their title immediately"
    selected.selected_page (Some favorite);
  check_eq ~msg:"loaded journals expose their retained rows immediately"
    selected.outliner_rows [ journal_row ];
  check_eq ~msg:"selected page snapshots preserve the loaded journal cache"
    reconciled.journal_outliner_rows [ journal_row ];
  check ~msg:"selecting a page dismisses the sidebar"
    (not selected.sidebar_open);
  check_eq ~msg:"page selection crosses the typed core boundary"
    selected.pending_effects
    [ Model.SelectSidebarPageEffect (1, "page-a") ];
  check_eq ~msg:"journals clears the selected core page"
    journals.pending_effects
    [
      Model.SelectSidebarPageEffect (1, "page-a");
      Model.ClearSelectedPageEffect 2;
    ]

let sidebar_renders_main_branch_navigation_identifiers () =
  let application = App.create (ios_backend ()) in
  let favorite = { Model.uuid = "page-a"; title = "Favorite"; page_journal_day = None} in
  let current_graph = graph "current" "sync 2" false true in
  let remote_graph = graph "remote" "Remote graph" false true in
  let preparing_graph = graph "preparing" "Preparing graph" false false in
  let sidebar =
    {
      Model.favorites = [ favorite ];
      recent_pages = [];
      selected_page = None;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
    related_rows = [];
      linked_reference_rows = [];
    }
  in
  let projection = { (empty_core_projection ()) with
    graph_name = Some "sync 2";
    selected_graph_id = Some "current";
    graphs = [current_graph; remote_graph; preparing_graph];
    sidebar } in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = application_shell_root renderer application in
  check ~msg:"the native drawer starts from LG's closed state"
    (not (property_bool renderer root Lui_protocol.Selected));
  check ~msg:"the journal surface accepts horizontal sidebar gestures"
    (property_bool renderer root Lui_protocol.Enabled);
  send application Model.OpenSearch;
  flush application;
  check ~msg:"full-screen search owns the horizontal gesture"
    (not (property_bool renderer root Lui_protocol.Enabled));
  send application Model.CloseSearch;
  flush application;
  check ~msg:"closing search restores sidebar gestures"
    (property_bool renderer root Lui_protocol.Enabled);
  dispatch application
    (Lui_protocol.Press
       (descendant_with_identifier renderer root "button.sidebar"));
  flush application;
  check ~msg:"opening the sidebar patches the controlled drawer"
    (property_bool renderer root Lui_protocol.Selected);
  let sidebar_view =
    descendant_with_identifier renderer root "sidebar.navigation"
  in
  let sidebar_content =
    descendant_with_identifier renderer sidebar_view "sidebar.content"
  in
  let dismiss =
    child_with_identifier renderer sidebar_view "button.sidebar.dismiss"
  in
  let navigation = extension_node application "native-navigation-stack" in
  let header_title = child_with_identifier renderer navigation "title.main" in
  let graph_switch =
    descendant_with_identifier renderer header_title "button.graph-switch"
  in
  let home =
    descendant_with_identifier renderer sidebar_view "link.sidebar.home"
  in
  let flashcards =
    descendant_with_identifier renderer sidebar_view "link.sidebar.flashcards"
  in
  let graphs =
    descendant_with_identifier renderer sidebar_view "link.sidebar.graphs"
  in
  let favorites =
    descendant_with_identifier renderer sidebar_view "section.sidebar.favorites"
  in
  let favorites_heading = List.nth (children renderer favorites) 0 in
  let favorites_heading_children = children renderer favorites_heading in
  let favorites_heading_top = List.nth favorites_heading_children 0 in
  let favorites_heading_content = List.nth favorites_heading_children 1 in
  let favorites_heading_bottom = List.nth favorites_heading_children 2 in
  let favorites_heading_label =
    List.nth (children renderer favorites_heading_content) 0
  in
  let recent =
    descendant_with_identifier renderer sidebar_view "section.sidebar.recent"
  in
  let favorite_link =
    descendant_with_identifier renderer favorites "link.sidebar.page.page-a"
  in
  check_eq ~msg:"the native sidebar has a 16-point content inset"
    (property_int renderer sidebar_content Lui_protocol.PaddingValue)
    16;
  let pages_scroll =
    descendant_with_identifier renderer sidebar_view "scroll.sidebar.pages"
  in
  check_eq ~msg:"the native sidebar owns scrolling for all sections" pages_scroll (-1);
  check_eq ~msg:"Favorites belong to the same content as the navigation rows"
    (descendant_with_identifier renderer sidebar_content "section.sidebar.favorites") favorites;
  check_eq ~msg:"Recent belongs to the same content as the navigation rows"
    (descendant_with_identifier renderer sidebar_content "section.sidebar.recent") recent;
  let native_sidebar = extension_node application "native-sidebar" in
  check ~msg:"the native surface owns sidebar layout"
    (native_sidebar <> -1);
  check ~msg:"Settings is mounted beside the sidebar's scrolling content"
    (descendant_with_identifier renderer (List.nth (children renderer native_sidebar) 1)
       "button.sidebar.settings" <> -1);
  check_eq ~msg:"the sidebar has no duplicate graph switch"
    (descendant_with_identifier renderer native_sidebar "button.graph-switch")
    (-1);
  let shortcuts = children renderer sidebar_content in
  let home_tweak = List.nth shortcuts 0 in
  let graphs_tweak = List.nth shortcuts 1 in
  check ~msg:"all fixed sidebar destinations exist" (home <> -1 && graphs <> -1 && flashcards <> -1);
  check_eq ~msg:"the sidebar starts with Home"
    (child_with_identifier renderer home_tweak "link.sidebar.home") home;
  check_eq ~msg:"Graphs follows Home in the sidebar"
    (child_with_identifier renderer graphs_tweak "link.sidebar.graphs") graphs;
  check_eq ~msg:"Flashcards follows Graphs in the sidebar"
    (child_with_identifier renderer (List.nth shortcuts 2) "link.sidebar.flashcards") flashcards;
  check_eq ~msg:"VoiceOver can identify Home as the current destination"
    (extension_property application home_tweak "current") (Some (Lui_protocol.BoolValue true));
  check_eq ~msg:"VoiceOver can identify whether Graphs is the current destination"
    (extension_property application graphs_tweak "current") (Some (Lui_protocol.BoolValue false));
  check_eq ~msg:"the sidebar keeps a consistent gap between navigation rows"
    (property_int renderer sidebar_content Lui_protocol.Gap)
    2;
  check_eq
    ~msg:"the main surface owns dismissal instead of rendering a close row"
    dismiss (-1);
  check ~msg:"the main title hosts the graph switch" (graph_switch <> -1);
  check_eq ~msg:"the graph switch displays the selected graph name"
    (property_string renderer graph_switch Lui_protocol.TextValue)
    "sync 2";
  check_eq ~msg:"the graph switch label and icon use the muted foreground"
    (property_string renderer graph_switch Lui_protocol.ForegroundValue)
    "muted-foreground";
  check_eq ~msg:"the graph switch is a native menu button"
    (node renderer graph_switch) (Some Lui_protocol.Button);
  check_eq ~msg:"the graph switch keeps the disclosure affordance"
    (property_string renderer graph_switch Lui_protocol.InlineIconName)
    "app:chevron-down";
  check_eq ~msg:"the graph switch places its disclosure icon after the title"
    (property_string renderer graph_switch Lui_protocol.IconPlacementValue)
    "trailing";
  check_eq ~msg:"sidebar destinations use native navigation rows"
    (property_string renderer graphs Lui_protocol.RoleValue)
    "navigation";
  List.iter (fun (row, icon, icon_size) ->
    check_eq ~msg:"sidebar destinations have a spacious touch target"
      (property_int renderer row Lui_protocol.MinHeight) 48;
    check_eq ~msg:"sidebar destinations keep their navigation icon"
      (descendant_count_with_property_string renderer row Lui_protocol.IconName icon) 1;
    check_eq ~msg:"sidebar glyphs use their intended optical size"
      (property_int renderer (descendant_with_node_kind renderer row Lui_protocol.Icon) Lui_protocol.WidthValue) icon_size;
    let label = descendant_with_node_kind renderer row Lui_protocol.Text in
    check_eq ~msg:"sidebar destinations use the iOS system font"
      (property_string renderer label Lui_protocol.FontFamily) "system-ui";
    check_eq ~msg:"sidebar destinations use medium font weight"
      (property_int renderer label Lui_protocol.FontWeight) 500;
    check ~msg:"sidebar destinations have no selected background"
      (not (property_bool renderer row Lui_protocol.Selected)))
    [home, "app:tab-home", 22; graphs, "app:folder", 22; flashcards, "app:flashcards", 30];
  check ~msg:"sidebar keeps the recent section identifier" (recent <> -1);
  check_eq ~msg:"sidebar pages keep their document icon"
    (property_string renderer favorite_link Lui_protocol.InlineIconName)
    "app:document";
  check_eq ~msg:"sidebar section names use the iOS system font"
    (property_string renderer favorites_heading_label Lui_protocol.FontFamily)
    "system-ui";
  check_eq ~msg:"sidebar section headings have clear space above them"
    (property_int renderer favorites_heading_top Lui_protocol.HeightValue)
    18;
  check_eq ~msg:"sidebar section headings have a small gap below them"
    (property_int renderer favorites_heading_bottom Lui_protocol.HeightValue)
    6;
  dispatch application (Lui_protocol.Press favorite_link);
  flush application;
  check ~msg:"page selection closes the controlled drawer"
    (not (property_bool renderer root Lui_protocol.Selected));
  check_eq ~msg:"favorite pages select the root page without pushing a route"
    (App.model application).pending_effects
    [ Model.SelectSidebarPageEffect (1, "page-a") ];
  check_eq ~msg:"favorite pages keep the root navigation path"
    (App.model application).app_navigation_path [];
  check ~msg:"favorite pages keep horizontal sidebar gestures enabled"
    (property_bool renderer root Lui_protocol.Enabled);
  check_eq ~msg:"the selected favorite page is previewed at the root"
    (App.model application).selected_page (Some favorite);
  check ~msg:"the favorite link has no selected background after navigation"
    (not (property_bool renderer favorite_link Lui_protocol.Selected));
  let favorite_tweak = parent_with_child_identifier renderer favorites "link.sidebar.page.page-a" in
  check_eq ~msg:"VoiceOver can identify the current favorite"
    (extension_property application favorite_tweak "current") (Some (Lui_protocol.BoolValue true));
  check_eq ~msg:"a selected page has no graph switch in its header"
    (descendant_with_identifier renderer navigation "button.graph-switch") (-1);
  send application Model.OpenSidebar;
  flush application;
  dispatch application (Lui_protocol.Press home);
  flush application;
  check ~msg:"the sidebar Home row closes the drawer and returns to the journal root"
    (not (property_bool renderer root Lui_protocol.Selected)
     && (App.model application).destination = Model.JournalsDestination
     && (App.model application).app_navigation_path = []);
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let graph_switch = descendant_with_identifier renderer navigation "button.graph-switch" in
  let menu =
    descendant_with_identifier renderer graph_switch "menu.graph-switch"
  in
  check_eq ~msg:"the graph button owns a system menu without a popup portal"
    (node renderer menu) (Some Lui_protocol.ContextMenu);
  if menu <> -1 then begin
    let current_item =
      child_with_identifier renderer menu "menu.graph.current"
    in
    let preparing_item =
      child_with_identifier renderer menu "menu.graph.preparing"
    in
    check ~msg:"the current graph is selected in the native menu"
      (property_bool renderer current_item Lui_protocol.Selected);
    check ~msg:"graphs that are not ready stay disabled"
      (not (property_bool renderer preparing_item Lui_protocol.Enabled));
    check_eq ~msg:"opening the graph menu keeps the current destination"
      (App.model application).destination Model.JournalsDestination;
    check ~msg:"the graph menu is available with the drawer closed"
      (not (property_bool renderer root Lui_protocol.Selected));
    check ~msg:"system presentation does not require model-owned popup state"
      (not (App.model application).graph_menu_open);
    let selecting = {(App.model application) with outliner_selected_block_ids = ["selected-block"]} in
    let attempted_switch = Model.update selecting (Model.SelectSidebarGraph "remote") in
    check_eq ~msg:"switching graphs cannot clear an active block selection"
      attempted_switch.outliner_selected_block_ids selecting.outliner_selected_block_ids;
    check_eq ~msg:"switching graphs cannot enqueue an effect during block selection"
      attempted_switch.pending_effects selecting.pending_effects;
    send application Model.ShowFlashcards;
    flush application;
    check ~msg:"Flashcards retains its deck picker"
      (descendant_with_identifier renderer navigation "menu.flashcards.deck" <> -1);
    check_eq ~msg:"Flashcards has no graph switch in its header"
      (descendant_with_identifier renderer navigation "button.graph-switch") (-1);
    send application Model.ShowGraphs;
    flush application;
    check_eq ~msg:"Graphs has no graph switch in its header"
      (descendant_with_identifier renderer navigation "button.graph-switch") (-1);
    send application Model.ShowJournals;
    send application (Model.ApplyComposerDraft "Unsent capture");
    send application Model.ExpandComposer;
    flush application;
    let remote_item = descendant_with_identifier renderer navigation "menu.graph.remote" in
    check ~msg:"returning to Journals restores the switch menu" (remote_item <> -1);
    dispatch application (Lui_protocol.Press remote_item);
    flush application;
    check
      ~msg:"choosing another graph reuses the typed open-graph effect"
      (List.exists (function Model.OpenGraphEffect (_, "remote") -> true | _ -> false)
        (App.model application).pending_effects);
    check ~msg:"switching graphs closes the composer and clears autofocus"
      (not ((App.model application).composer_expanded || (App.model application).composer_autofocus));
    check_eq ~msg:"switching graphs keeps the unsent draft"
      (App.model application).composer_draft "Unsent capture"
  end

let sidebar_drag_reserves_app_navigation () =
  let application = App.create (ios_backend ()) in
  let sidebar =
    {
      Model.favorites = [];
      recent_pages = [];
      selected_page = None;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
    related_rows = [];
      linked_reference_rows = [];
    }
  in
  start application;
  send application
    (apply_core_snapshot None sidebar [] false "" [] [] None None [] [] []
       false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = application_shell_root renderer application in
  check ~msg:"the journal surface accepts horizontal sidebar gestures"
    (property_bool renderer root Lui_protocol.Enabled);
  send application (Model.RequestAppNode "node-a");
  flush application;
  check ~msg:"node navigation reserves the leading-edge back gesture"
    (not (property_bool renderer root Lui_protocol.Enabled))

let selected_sidebar_pages_render_their_outliner_and_related_content () =
  let application = App.create (ios_backend ()) in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let related_row =
    {
      (outline_row "reference" "Linked from journal") with
      row_breadcrumb = "Journal";
    }
  in
  let content_row =
    {
      related_row with
      Model.row_uuid = "content";
      row_title = "Page content";
    }
  in
  let sidebar =
    {
      Model.favorites = [ page ];
      recent_pages = [ page ];
      selected_page = Some page;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
      related_rows = [ related_row ];
      linked_reference_rows = [];
    }
  in
  start application;
  send application
    (apply_core_snapshot None sidebar [] false "" [] [] None None [] []
       [ content_row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let title =
    extension_property application (extension_node application "native-navigation-stack") "title"
  in
  let related =
    descendant_with_identifier renderer outliner
      "section.node.linked-references"
  in
  let related_group =
    parent_with_child_identifier renderer outliner "outliner.block.reference"
  in
  let add_first =
    descendant_with_identifier renderer outliner
      "button.outliner.placeholder.page-a"
  in
  let content =
    descendant_with_identifier renderer outliner "outliner.block.content"
  in
  let page_title =
    descendant_with_identifier renderer outliner "title.selected-page"
  in
  let page_title_layout =
    descendant_with_identifier renderer outliner "layout.selected-page.title"
  in
  check_eq ~msg:"an inline page heading leaves the contextual header title empty"
    title (Some (Lui_protocol.StringValue ""));
  check ~msg:"selected pages render their core-projected linked references"
    (related <> -1);
  check_eq
    ~msg:"related breadcrumbs and rows use main's zero-spacing stack"
    (property_int renderer related_group Lui_protocol.Gap)
    0;
  check ~msg:"selected pages render their own projected outliner rows"
    (content <> -1);
  check ~msg:"selected non-tag pages repeat their title in the content surface"
    (page_title <> -1);
  check_eq ~msg:"selected page titles use main's title2 typography"
    (property_int renderer page_title Lui_protocol.HeadingLevel)
    3;
  check_eq
    ~msg:"selected page titles preserve the combined main horizontal inset"
    (property_int renderer page_title_layout Lui_protocol.PaddingHorizontal)
    16;
  check_eq ~msg:"selected page titles leave room before the first block"
    (property_int renderer (descendant_with_identifier renderer outliner "spacer.page-title") Lui_protocol.HeightValue)
    20;
  check ~msg:"non-empty selected pages retain a trailing placeholder"
    (add_first <> -1)

let flashcard_presentation_and_review_state_are_owned_by_lg () =
  let card =
    flashcard "card-a" "Remember […]" "Remember this"
      [ flashcard_answer "answer-a" 0 "Child answer" ]
      true
  in
  let projected =
    Model.update (Model.initial ())
      (apply_core_snapshot None (empty_sidebar_projection ()) [ card ] false ""
         [] [] None None [] [] [] false [])
  in
  let shown = Model.update projected Model.ShowFlashcards in
  let cloze = Model.update shown Model.RevealFlashcardCloze in
  let answer = Model.update cloze Model.RevealFlashcardAnswer in
  let reviewed = Model.update answer (Model.ReviewFlashcard "good") in
  check_eq ~msg:"the primary destination is LG-owned" shown.destination
    Model.FlashcardsDestination;
  check ~msg:"opening flashcards closes the sidebar"
    (not shown.sidebar_open);
  check_eq
    ~msg:"reopening refreshes the active review against the graph"
    shown.pending_effects
    [ Model.ClearSelectedPageEffect 1; Model.LoadFlashcardsEffect 2 ];
  check_eq
    ~msg:"opening flashcards with no review still loads due cards"
    (Model.update (Model.initial ()) Model.ShowFlashcards).pending_effects
    [ Model.ClearSelectedPageEffect 1; Model.LoadFlashcardsEffect 2 ];
  check ~msg:"cloze reveal is retained in LG state"
    cloze.flashcard_cloze_revealed;
  check ~msg:"answer reveal is retained in LG state"
    answer.flashcard_answer_revealed;
  check_eq ~msg:"ratings use the current projected card identity"
    reviewed.pending_effects
    [
      Model.ClearSelectedPageEffect 1;
      Model.LoadFlashcardsEffect 2;
      Model.ReviewFlashcardEffect (3, "card-a", "good");
    ];
  let resumed =
    List.fold_left Model.update answer [Model.ShowJournals; Model.ShowTasks; Model.ShowFlashcards] in
  check_eq ~msg:"switching tabs keeps the current card queue" resumed.flashcards [card];
  check ~msg:"switching tabs keeps both reveal states"
    (resumed.flashcard_cloze_revealed && resumed.flashcard_answer_revealed)

let load_older_journals_coalesces_while_pending () =
  let requested = Model.update (Model.initial ()) Model.LoadOlderJournals in
  let duplicate_pending =
    Model.update requested Model.LoadOlderJournals
  in
  let in_flight = Model.update requested (Model.DequeueEffect 1) in
  let duplicate_in_flight =
    Model.update in_flight Model.LoadOlderJournals
  in
  let resolved = Model.update in_flight (Model.ResolveEffect (1, true, "")) in
  let requested_again = Model.update resolved Model.LoadOlderJournals in
  check_eq
    ~msg:"a pending journal pagination request should absorb duplicate appears"
    duplicate_pending.pending_effects
    [ Model.LoadOlderJournalsEffect 1 ];
  check_eq
    ~msg:
      "an in-flight journal pagination request should absorb duplicate \
       appears"
    duplicate_in_flight.pending_effects [];
  check_eq
    ~msg:"pagination should become available again after the request resolves"
    requested_again.pending_effects
    [ Model.LoadOlderJournalsEffect 2 ]

let unrelated_snapshots_preserve_the_journal_pagination_window () =
  let first_day =
    journal_outline_row "day-a-root" "page-a" "First" "August 29th" 20260829 0
  in
  let older_day =
    journal_outline_row "day-b-root" "page-b" "Older" "August 28th" 20260828 0
  in
  let initial =
    Model.update (Model.initial ())
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           has_older_journals = true;
           outliner_rows = [ first_day ];
         })
  in
  let unrelated =
    Model.update initial
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           has_older_journals = false;
           outliner_rows = [ first_day; older_day ];
         })
  in
  let loading =
    Model.update
      (Model.update initial Model.LoadOlderJournals)
      (Model.DequeueEffect 1)
  in
  let captured_row =
    journal_outline_row "captured-block" "page-a" "Captured now"
      "August 29th" 20260829 0
  in
  let capturing =
    {
      initial with
      Model.in_flight_effects =
        [ Model.SendCaptureEffect (7, "Captured now") ];
    }
  in
  let captured =
    Model.update capturing
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           has_older_journals = true;
           outliner_rows = [ first_day; captured_row ];
         })
  in
  let paginated =
    Model.update loading
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           has_older_journals = false;
           outliner_rows = [ first_day; older_day ];
         })
  in
  check_eq ~msg:"unrelated snapshots keep the visible journal window"
    unrelated.outliner_rows [ first_day ];
  check_eq ~msg:"unrelated snapshots keep the retained journal cache"
    unrelated.journal_outliner_rows [ first_day ];
  check ~msg:"unrelated snapshots keep pagination available"
    unrelated.has_older_journals;
  check_eq ~msg:"a capture response refreshes today's visible journal"
    captured.outliner_rows [ first_day; captured_row ];
  check_eq ~msg:"a capture response refreshes the retained journal cache"
    captured.journal_outliner_rows [ first_day; captured_row ];
  check_eq ~msg:"a journal pagination response expands the visible window"
    paginated.outliner_rows [ first_day; older_day ];
  check_eq ~msg:"a journal pagination response expands the retained cache"
    paginated.journal_outliner_rows [ first_day; older_day ];
  check ~msg:"pagination accepts the authoritative continuation state"
    (not paginated.has_older_journals)

let journal_node_insertion_keeps_the_rendered_sibling_position () =
  let application = App.create (ios_backend ()) in
  let first_row =
    journal_outline_row "a" "today" "First" "Today" 20260906 0
  in
  let last_row = journal_outline_row "z" "today" "Last" "Today" 20260906 0 in
  let inserted_row =
    journal_outline_row "b" "today" "Inserted" "Today" 20260906 0
  in
  let route =
    {
      (node_projection "today" "today" "Today" [] []) with
      Model.node_outliner_editing =
        Some
          {
            Model.editing_uuid = "a";
            editing_is_task = None;
            editing_title = "First";
            caret_utf16_offset = 5;
          };
      node_outliner_rows = [ first_row; last_row ];
    }
  in
  let projection =
    {
      (empty_core_projection ()) with
      selected_graph_id = Some "graph-a";
      node_routes = [ route ];
      outliner_rows = [ first_row; last_row ];
    }
  in
  start application;
  send application (Model.RequestAppNode "today");
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  send application
    (Model.ApplyCoreSnapshot
       {
         projection with
         node_routes =
           [
             {
               route with
               Model.node_outliner_editing =
                 Some
                   {
                     Model.editing_uuid = "b";
                     editing_is_task = None;
                     editing_title = "Inserted";
                     caret_utf16_offset = 8;
                   };
               node_outliner_rows = [ first_row; inserted_row; last_row ];
             };
           ];
         outliner_rows = [ first_row; inserted_row; last_row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let screen =
    descendant_with_identifier renderer navigation "screen.node"
  in
  let outliner =
    descendant_with_identifier renderer screen "list.outliner"
  in
  let rec row_identifiers id =
    let identifier = property_string renderer id Lui_protocol.AccessibilityIdentifier in
    if String.starts_with ~prefix:"outliner.block." identifier then [identifier]
    else List.fold_left (fun acc child -> List.rev_append (row_identifiers child) acc)
      [] (children renderer id) |> List.rev
  in
  let rows = row_identifiers outliner in
  check_eq
    ~msg:"inserting in the middle must retain the rendered sibling order"
    rows
    [ "outliner.block.a"; "outliner.block.b"; "outliner.block.z" ]

let capture_refreshes_the_retained_journal_behind_a_node_route () =
  let first_row =
    journal_outline_row "first" "today" "First" "Today" 20260906 0
  in
  let captured_row =
    journal_outline_row "captured" "today" "Captured" "Today" 20260906 0
  in
  let route =
    {
      (node_projection "today" "today" "Today" [] []) with
      Model.node_outliner_rows = [ first_row; captured_row ];
    }
  in
  let current =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      journal_outliner_rows = [ first_row ];
      node_routes = [ route ];
      in_flight_effects = [ Model.SendCaptureEffect (7, "Captured") ];
    }
  in
  let updated =
    Model.update current
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           node_routes = [ route ];
           journal_outliner_rows = [ first_row; captured_row ];
           outliner_rows = [ first_row; captured_row ];
         })
  in
  check_eq ~msg:"capture must update the mounted journal behind navigation"
    updated.journal_outliner_rows [ first_row; captured_row ]

let recent_journal_edits_refresh_the_retained_journals_pane () =
  let page = { Model.uuid = "today"; title = "Today"; page_journal_day = None} in
  let original =
    journal_outline_row "first" "today" "Original" "Today" 20260906 0
  in
  let edited = { original with Model.row_title = "Edited from Recent" } in
  let inserted =
    journal_outline_row "inserted" "today" "Inserted" "Today" 20260906 0
  in
  let current =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      selected_page = Some page;
      journal_outliner_rows = [ original ];
      outliner_rows = [ original ];
    }
  in
  let edited_page =
    Model.update current
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           sidebar =
             {
               (empty_sidebar_projection ()) with
               selected_page = Some page;
             };
           journal_outliner_rows = [ edited; inserted ];
           outliner_rows = [ edited; inserted ];
         })
  in
  let updated =
    Model.update
      (Model.update edited_page Model.ShowJournals)
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           journal_outliner_rows = [ edited; inserted ];
           outliner_rows = [ edited; inserted ];
         })
  in
  check_eq ~msg:"returning from a Recent page refreshes the retained Journals data"
    updated.journal_outliner_rows [ edited; inserted ]

let synchronized_capture_refreshes_an_already_visible_journal () =
  let first_row =
    journal_outline_row "first" "today" "First" "Today" 20260906 0
  in
  let captured_row =
    journal_outline_row "captured" "today" "Captured" "Today" 20260906 0
  in
  let current =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      journal_outliner_rows = [ first_row ];
      outliner_rows = [ first_row ];
    }
  in
  let updated =
    Model.update current
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           journal_outliner_rows = [ first_row; captured_row ];
           outliner_rows = [ first_row; captured_row ];
         })
  in
  check_eq ~msg:"a sync snapshot must expose captures without restarting"
    updated.outliner_rows [ first_row; captured_row ]

let journal_refresh_applies_edits_deletions_and_a_new_day_without_loading_older_days
    () =
  let old_row =
    journal_outline_row "old" "yesterday" "Old" "Yesterday" 20260905 0
  in
  let deleted_row =
    journal_outline_row "deleted" "yesterday" "Deleted" "Yesterday" 20260905 0
  in
  let edited_row = { old_row with Model.row_title = "Edited" } in
  let today_row =
    journal_outline_row "today" "today" "New day" "Today" 20260906 0
  in
  let older_row =
    journal_outline_row "older" "older" "Older" "Older" 20260904 0
  in
  let current =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      journal_outliner_rows = [ old_row; deleted_row ];
      outliner_rows = [ old_row; deleted_row ];
    }
  in
  let updated =
    Model.update current
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           selected_graph_id = Some "graph-a";
           outliner_rows = [ today_row; edited_row; older_row ];
         })
  in
  check_eq ~msg:"refresh current days without silently expanding pagination"
    updated.journal_outliner_rows [ today_row; edited_row ]

let flashcard_reveal_state_resets_only_when_the_current_card_changes () =
  let first_card =
    flashcard "card-a" "First […]" "First answer" [] true
  in
  let same_card =
    flashcard "card-a" "Updated […]" "Updated answer" [] true
  in
  let next_card =
    flashcard "card-b" "Second […]" "Second answer" [] true
  in
  let projected =
    Model.update (Model.initial ())
      (apply_core_snapshot None (empty_sidebar_projection ()) [ first_card ]
         false "" [] [] None None [] [] [] false [])
  in
  let revealed =
    Model.update
      (Model.update projected Model.RevealFlashcardCloze)
      Model.RevealFlashcardAnswer
  in
  let refreshed =
    Model.update revealed
      (apply_core_snapshot None (empty_sidebar_projection ()) [ same_card ]
         false "" [] [] None None [] [] [] false [])
  in
  let advanced =
    Model.update refreshed
      (apply_core_snapshot None (empty_sidebar_projection ()) [ next_card ]
         false "" [] [] None None [] [] [] false [])
  in
  check ~msg:"a refresh of the same card retains its reveal state"
    refreshed.flashcard_cloze_revealed;
  check ~msg:"a refresh of the same card retains its answer state"
    refreshed.flashcard_answer_revealed;
  check ~msg:"advancing cards hides the next cloze"
    (not advanced.flashcard_cloze_revealed);
  check ~msg:"advancing cards hides the next answer"
    (not advanced.flashcard_answer_revealed);
  check_eq ~msg:"reviewing an empty queue is a no-op"
    (Model.update (Model.initial ()) (Model.ReviewFlashcard "again"))
      .pending_effects
    []

let flashcards_render_the_main_branch_reveal_and_rating_contract () =
  let application = App.create (ios_backend ()) in
  let card =
    flashcard "card-a" "Remember […]" "Remember this"
      [ flashcard_answer "answer-a" 0 "Child answer" ]
      true
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [ card ] false ""
       [] [] None None [] [] [] false []);
  send application Model.ShowFlashcards;
  flush application;
  let renderer = Lui_app.runtime application in
  let main = main_root renderer application in
  let screen = child_with_identifier renderer main "screen.flashcards" in
  let review =
    descendant_with_identifier renderer screen "layout.flashcards.review"
  in
  let review_content =
    descendant_with_identifier renderer screen
      "layout.flashcards.review-content"
  in
  let top_spacer =
    descendant_with_identifier renderer screen "spacer.flashcards.top"
  in
  let bottom_spacer =
    descendant_with_identifier renderer screen "spacer.flashcards.bottom"
  in
  let status =
    descendant_with_identifier renderer screen "row.flashcards.status"
  in
  let question_card =
    descendant_with_identifier renderer screen "card.flashcard.question"
  in
  let question =
    descendant_with_identifier renderer screen "flashcard.question"
  in
  let show_cloze =
    descendant_with_identifier renderer screen "button.flashcard.show-cloze"
  in
  let show_cloze_row =
    parent_with_child_identifier renderer screen "button.flashcard.show-cloze"
  in
  check_eq ~msg:"review content keeps main's section spacing"
    (property_int renderer review_content Lui_protocol.Gap)
    18;
  check_eq ~msg:"review content keeps main's edge inset"
    (property_int renderer review Lui_protocol.PaddingHorizontal)
    20;
  check_eq ~msg:"review content keeps main's top inset"
    (property_int renderer top_spacer Lui_protocol.HeightValue)
    18;
  check_eq ~msg:"review controls clear the bottom navigation"
    (property_int renderer bottom_spacer Lui_protocol.HeightValue)
    64;
  check_eq ~msg:"due count is one native status row"
    (node renderer status)
    (Some Lui_protocol.Row);
  check_eq ~msg:"the question uses the themed card surface"
    (property_string renderer question_card Lui_protocol.BackgroundValue)
    "surface";
  check_eq ~msg:"the question card matches main's corner radius"
    (property_int renderer question_card Lui_protocol.CornerRadius)
    18;
  check_eq ~msg:"the question card matches main's content inset"
    (property_int renderer question_card Lui_protocol.PaddingValue)
    22;
  check_eq ~msg:"the reveal action keeps main's minimum height"
    (property_int renderer show_cloze Lui_protocol.MinHeight)
    50;
  check_eq
    ~msg:
      "the reveal action grows across a row without consuming vertical space"
    (node renderer show_cloze_row)
    (Some Lui_protocol.Row);
  check_eq ~msg:"the reveal action uses the accent fill"
    (property_string renderer show_cloze Lui_protocol.BackgroundValue)
    "primary";
  check_eq ~msg:"the reveal label pairs with the accent in both appearances"
    (property_string renderer show_cloze Lui_protocol.ForegroundValue)
    "primary-foreground";
  check_eq ~msg:"the reveal action centers its native button label"
    (property_string renderer show_cloze Lui_protocol.TextAlignment)
    "center";
  check_eq ~msg:"the reveal action matches main's emphasized label"
    (property_string renderer show_cloze Lui_protocol.StyleClass)
    "semibold";
  check_eq ~msg:"clozes start hidden"
    (property_string renderer question Lui_protocol.TextValue)
    "Remember […]";
  dispatch application (Lui_protocol.Press show_cloze);
  flush application;
  check_eq ~msg:"cloze reveal patches the retained question"
    (property_string renderer question Lui_protocol.TextValue)
    "Remember this";
  let show_answer =
    descendant_with_identifier renderer screen "button.flashcard.show-answer"
  in
  check_eq ~msg:"the answer label pairs with the accent in both appearances"
    (property_string renderer show_answer Lui_protocol.ForegroundValue)
    "primary-foreground";
  dispatch application (Lui_protocol.Press show_answer);
  flush application;
  let answer_row =
    descendant_with_identifier renderer screen "flashcard.answer.0"
  in
  let answer_divider =
    descendant_with_identifier renderer screen "flashcard.answer-divider"
  in
  let good =
    descendant_with_identifier renderer screen "button.flashcard.rating.good"
  in
  check_eq ~msg:"revealed answers use main's full-width semantic divider"
    (node renderer answer_divider)
    (Some Lui_protocol.Divider);
  check_eq ~msg:"answer children appear after reveal"
    (property_string renderer answer_row Lui_protocol.TextValue)
    "Child answer";
  check_eq ~msg:"rating actions center their native button labels"
    (property_string renderer good Lui_protocol.TextAlignment)
    "center";
  check_eq ~msg:"rating actions match main's emphasized labels"
    (property_string renderer good Lui_protocol.StyleClass)
    "semibold";
  dispatch application (Lui_protocol.Press good);
  flush application;
  check_eq ~msg:"rating controls publish the typed review effect"
    (App.model application).pending_effects
    [
      Model.ClearSelectedPageEffect 1;
      Model.LoadFlashcardsEffect 2;
      Model.ReviewFlashcardEffect (3, "card-a", "good");
    ]

let flashcards_render_empty_and_non_cloze_control_states () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.ShowFlashcards;
  flush application;
  let renderer = Lui_app.runtime application in
  let main = main_root renderer application in
  let screen = child_with_identifier renderer main "screen.flashcards" in
  let empty_state =
    descendant_with_identifier renderer screen "layout.flashcards.empty"
  in
  let empty_icon = descendant_with_identifier renderer empty_state "flashcards.empty-icon" in
  let empty_title = descendant_with_identifier renderer empty_state "flashcards.empty" in
  let empty_description = descendant_with_identifier renderer empty_state "flashcards.empty-description" in
  check ~msg:"an empty due queue preserves the existing empty state"
    (empty_state <> -1);
  check_eq ~msg:"empty and review layouts share a gap-free root container"
    (node renderer screen)
    (Some Lui_protocol.Column);
  check_eq ~msg:"hidden review content cannot shift the empty-state center"
    (property_int renderer screen Lui_protocol.Gap)
    0;
  check_eq ~msg:"hidden review content does not leave a layout sibling"
    (descendant_with_identifier renderer screen "layout.flashcards.review") (-1);
  let navigation = extension_node application "native-navigation-stack" in
  let toolbar = extension_node application "native-flashcards-toolbar" in
  let title_slot = List.nth (children renderer navigation) 2 in
  check_eq ~msg:"the navigation title hosts the card group controls"
    (children renderer title_slot) [toolbar];
  let deck_menu = child_with_identifier renderer toolbar "menu.flashcards.deck" in
  check ~msg:"the toolbar carries both the card group menu and the add button"
    (deck_menu <> -1
     && child_with_identifier renderer toolbar "button.flashcards.deck.add" <> -1);
  check_eq ~msg:"the card group menu does not consume space in the review"
    (descendant_with_identifier renderer screen "menu.flashcards.deck") (-1);
  check_eq ~msg:"the empty state fills the page before centering"
    (property_float renderer empty_state Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"the empty state is vertically centered like main"
    (property_string renderer empty_state Lui_protocol.MainAlignment)
    "center";
  check_eq ~msg:"the empty state is horizontally centered like main"
    (property_string renderer empty_state Lui_protocol.CrossAlignment)
    "center";
  check_eq ~msg:"the empty state uses the flashcards navigation icon"
    (property_string renderer empty_icon Lui_protocol.IconName)
    "app:flashcards";
  check_eq ~msg:"the empty title uses main's title2 typography"
    (property_int renderer empty_title Lui_protocol.HeadingLevel)
    3;
  check_eq ~msg:"the empty description is centered"
    (property_string renderer empty_description Lui_protocol.TextAlignment)
    "center";
  check_eq ~msg:"the empty description uses secondary foreground"
    (property_string renderer empty_description Lui_protocol.ForegroundValue)
    "muted-foreground";
  let projection = { (empty_core_projection ()) with
    selected_graph_id = (App.model application).selected_graph_id } in
  let hint = Some (Lui_protocol.StringValue "app:chevron-down") in
  List.iter (fun (count, expected_icon) ->
    let groups = List.init count (fun index ->
      let name = "Group " ^ string_of_int index in
      `Assoc ["uuid", `String name; "title", `String name]) in
    let flashcard_decks_json = Yojson.Basic.to_string (`Assoc ["items", `List groups]) in
    send application (Model.ApplyCoreSnapshot { projection with flashcard_decks_json });
    flush application;
    check_eq ~msg:("card group menu hint with " ^ string_of_int count ^ " groups")
      (property renderer deck_menu Lui_protocol.InlineIconName) expected_icon)
    [0, None; 1, hint; 2, hint; 0, None];
  send application
    (apply_core_snapshot None (empty_sidebar_projection ())
       [ flashcard "card-a" "Plain question" "Plain question" [] false ]
       false "" [] [] None None [] [] [] false []);
  flush application;
  let main = main_root renderer application in
  let screen = child_with_identifier renderer main "screen.flashcards" in
  check ~msg:"cards without a cloze skip the cloze control"
    (descendant_with_identifier renderer screen "button.flashcard.show-cloze"
    = -1);
  check ~msg:"cards without a cloze can reveal their answer immediately"
    (descendant_with_identifier renderer screen "button.flashcard.show-answer"
    <> -1)

let sidebar_flashcards_link_selects_the_flashcard_destination () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application Model.OpenSidebar;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = application_shell_root renderer application in
  let sidebar =
    descendant_with_identifier renderer root "sidebar.navigation"
  in
  let link =
    descendant_with_identifier renderer sidebar "link.sidebar.flashcards"
  in
  dispatch application (Lui_protocol.Press link);
  flush application;
  check_eq ~msg:"the existing sidebar link enters the LG destination"
    (App.model application).destination Model.FlashcardsDestination;
  check ~msg:"selecting flashcards closes the controlled drawer"
    (not (App.model application).sidebar_open)

let graph_catalog_and_lifecycle_state_are_owned_by_lg () =
  let local = graph "local" "Local graph" false true in
  let remote = graph "remote" "Remote graph" true true in
  let preparing = graph "preparing" "Preparing graph" false false in
  let projection =
    {
      (empty_core_projection ()) with
      graph_name = Some "Local graph";
      selected_graph_id = Some "local";
      graphs = [ local; remote; preparing ];
      is_graph_encrypted = false;
      is_graph_unlocked = true;
    }
  in
  let projected =
    Model.update (Model.initial ()) (Model.ApplyCoreSnapshot projection)
  in
  let with_local =
    Model.update projected (Model.ApplyLocalGraphIds [ "local" ])
  in
  let shown =
    Model.update
      (Model.update with_local Model.OpenSidebar)
      Model.ShowGraphs
  in
  let refreshed = Model.update shown Model.RefreshGraphs in
  let rejected =
    Model.update refreshed (Model.RequestOpenGraph "preparing")
  in
  let opened = Model.update refreshed (Model.RequestOpenGraph "remote") in
  let create_open = Model.update shown Model.OpenCreateGraph in
  let named =
    Model.update create_open (Model.ChangeNewGraphName " New graph ")
  in
  let encrypted = Model.update named (Model.ToggleNewGraphEncrypted false) in
  let create_failed =
    {
      encrypted with
      Model.effect_error = Some "graph_create_failed\nServer rejected it";
    }
  in
  let create_dismissed =
    Model.update create_failed Model.DismissCreateGraph
  in
  let submitted = Model.update encrypted Model.SubmitCreateGraph in
  let remote_delete =
    Model.update shown (Model.RequestDeleteGraph "remote")
  in
  let delete_requested =
    Model.update shown (Model.RequestDeleteGraph "local")
  in
  let delete_confirmed =
    Model.update delete_requested Model.ConfirmDeleteGraph
  in
  check_eq ~msg:"the catalog is projected into LG state" projected.graphs
    [ local; remote; preparing ];
  check_eq ~msg:"downloaded graph identity comes from the platform boundary"
    with_local.local_graph_ids [ "local" ];
  check_eq ~msg:"graphs is a primary LG destination" shown.destination
    Model.GraphsDestination;
  check ~msg:"opening graphs closes the drawer" (not shown.sidebar_open);
  check_eq ~msg:"refresh crosses the typed effect boundary"
    refreshed.pending_effects
    [ Model.RefreshGraphsEffect 1 ];
  check_eq ~msg:"preparing graphs cannot be opened" rejected.pending_effects
    refreshed.pending_effects;
  check_eq ~msg:"ready graphs publish their stable id" opened.pending_effects
    [ Model.RefreshGraphsEffect 1; Model.OpenGraphEffect (2, "remote") ];
  check ~msg:"the add sheet is LG-owned" create_open.create_graph_open;
  check ~msg:"new graphs preserve main's encrypted-by-default behavior"
    create_open.new_graph_encrypted;
  check ~msg:"dismissing the add graph sheet closes it"
    (not create_dismissed.create_graph_open);
  check_eq ~msg:"dismissing the add graph sheet clears stale input"
    create_dismissed.new_graph_name "";
  check ~msg:"dismissing restores the encrypted-by-default form state"
    create_dismissed.new_graph_encrypted;
  check_eq ~msg:"dismissing clears the sheet's stale error"
    create_dismissed.effect_error None;
  check_eq ~msg:"graph creation trims its name and preserves encryption"
    submitted.pending_effects
    [ Model.CreateGraphEffect (1, "New graph", false, "") ];
  check_eq ~msg:"deletion confirmation retains the selected graph"
    delete_requested.pending_graph_deletion (Some local);
  check_eq ~msg:"remote-only graphs cannot enter local deletion"
    remote_delete.pending_graph_deletion None;
  check_eq ~msg:"confirming deletion publishes a platform effect"
    delete_confirmed.pending_effects
    [ Model.DeleteLocalGraphEffect (1, "local") ]

let graph_picker_surfaces_open_graph_effect_failures () =
  let remote = graph "remote" "Remote graph" true true in
  let ready = { (Model.initial ()) with graphs = [ remote ] } in
  let requested = Model.update ready (Model.RequestOpenGraph "remote") in
  let in_flight = Model.update requested (Model.DequeueEffect 1) in
  let failed =
    Model.update in_flight
      (Model.ResolveEffect
         (1, false, "graph_open_failed\nSnapshot download timed out"))
  in
  check ~msg:"a failed graph open releases the loading state"
    (not failed.graph_loading);
  check ~msg:"the graph picker exposes graph lifecycle failures"
    (View_base.graph_picker_error_present_ failed);
  check_eq ~msg:"the graph picker retains the structured error code"
    (View_base.graph_picker_error_code failed)
    "graph_open_failed";
  check_eq ~msg:"the graph picker shows the actionable failure message"
    (View_base.graph_picker_error_message failed)
    "Snapshot download timed out"

let sidebar_navigation_respects_native_viewport_width () =
  List.iter (fun backend ->
    List.iter (fun width ->
      let application = App.create backend in
      start application;
      send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
        selected_graph_id = Some "local"; graphs = [graph "local" "Local" false true] });
      send application (Model.ApplyAuthentication ("signedIn", None));
      flush application;
      let resize width =
        dispatch application (Lui_protocol.ExtensionEvent
          (extension_node application "native-navigation-stack", "native-navigation-stack",
           "viewport-changed", Lui_protocol.String_map.singleton "width" (Lui_protocol.IntValue width)));
        flush application in
      resize width;
      List.iter (fun action ->
        send application Model.OpenSidebar;
        send application action;
        flush application;
        check_eq ~msg:("sidebar retention follows available width: " ^ string_of_int width)
          (App.model application).sidebar_open (width >= 600);
        send application Model.CloseSidebar;
        send application action;
        flush application;
        check_eq ~msg:"navigation cannot open a closed sidebar" (App.model application).sidebar_open false
      ) [Model.SelectSidebarPage "page-a"; Model.ShowJournals; Model.ShowFlashcards;
         Model.ShowGraphs; Model.SelectSidebarGraph "local"];
      resize 820;
      send application Model.OpenSidebar;
      resize 393;
      send application Model.ShowJournals;
      flush application;
      check_eq ~msg:"split-view resizing updates the next navigation decision"
        (App.model application).sidebar_open false
    ) [393; 599; 600; 820]
  ) [ios_backend (); kotlin_backend ()]

let reading_content_uses_adaptive_insets_on_both_native_hosts () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with selected_graph_id = Some "local" });
    send application (Model.ApplyAuthentication ("signedIn", None));
    flush application;
    let tweak = extension_node application "native-adaptive-insets" in
    check ~msg:"reading content delegates available-width layout to its native host" (tweak <> -1);
    check_eq ~msg:"both hosts share the 600-point wide-content boundary"
      (Some (Lui_protocol.IntValue 600)) (extension_property application tweak "breakpoint");
    check_eq ~msg:"wide reading content adds equal 16-point side insets"
      (Some (Lui_protocol.IntValue 16)) (extension_property application tweak "wide-inset"))
    [ ios_backend (); kotlin_backend () ]

let shared_graphs_have_a_distinct_section_and_keep_downloaded_membership () =
  let projection =
    match Response_snapshot.decode_response
      {|{"apiVersion":1,"ok":true,"result":{"graphs":[{"id":"own","name":"Owned","role":"manager","isEncrypted":false,"isReady":true},{"id":"shared","name":"personal","role":"member","isEncrypted":true,"isReady":true},{"id":"shared-plain","name":"Team","role":"member","isEncrypted":false,"isReady":true},{"id":"legacy","name":"Legacy","isEncrypted":false,"isReady":true}]}}|}
    with Ok projection -> projection | Error error -> failwith error
  in
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application (Model.ApplyLocalGraphIds [ "shared" ]);
  send application Model.OpenSidebar;
  flush application;
  let renderer = Lui_app.runtime application in
  let sidebar = descendant_with_identifier renderer (Lui_app.root_node application) "sidebar.navigation" in
  dispatch application (Lui_protocol.Press (descendant_with_identifier renderer sidebar "link.sidebar.graphs"));
  flush application;
  let screen = child_with_identifier renderer (main_root renderer application) "screen.graphs" in
  let heading = child_with_identifier renderer screen "heading.graphs.shared" in
  check_eq ~msg:"shared graphs have a native section header"
    (Some Lui_protocol.Heading) (node renderer heading);
  check_eq "Shared by others" (property_string renderer heading Lui_protocol.TextValue);
  let shared = child_with_identifier renderer screen "graph.shared" in
  check_eq ~msg:"downloaded shared encrypted graphs keep their lock"
    "app:graph-locked" (property_string renderer shared Lui_protocol.InlineIconName);
  let current = Model.update (Model.initial ()) (Model.ApplyCoreSnapshot projection) in
  let downloaded = Model.update current (Model.ApplyLocalGraphIds [ "shared" ]) in
  check_eq ~msg:"shared graphs are not duplicated in the local section"
    [] (List.map (fun (graph : Model.graph) -> graph.id) (View_base.local_graphs downloaded));
  check_eq ~msg:"owned and legacy graphs remain in the remote section"
    [ "own"; "legacy" ]
    (List.map (fun (graph : Model.graph) -> graph.id) (View_base.remote_graphs downloaded));
  let requested = Model.update downloaded (Model.RequestOpenGraph "shared") in
  check ~msg:"shared graphs can be opened through the graph lifecycle" requested.graph_loading

let graphs_render_the_existing_catalog_and_modal_contract () =
  let application = App.create (ios_backend ()) in
  let local = graph "local" "Local graph" false false in
  let remote = graph "remote" "Remote graph" true true in
  let projection =
    {
      (empty_core_projection ()) with
      selected_graph_id = Some "local";
      graphs = [ local; remote ];
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.OpenSidebar;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let sidebar =
    descendant_with_identifier renderer root "sidebar.navigation"
  in
  let link =
    descendant_with_identifier renderer sidebar "link.sidebar.graphs"
  in
  dispatch application (Lui_protocol.Press link);
  flush application;
  let main = main_root renderer application in
  let screen = child_with_identifier renderer main "screen.graphs" in
  let refresh =
    child_with_identifier renderer screen "button.graphs.refresh"
  in
  let navigation = extension_node application "native-navigation-stack" in
  let add = descendant_with_identifier renderer navigation "button.graph-add" in
  let local_row = child_with_identifier renderer screen "graph.local" in
  let remote_row = child_with_identifier renderer screen "graph.remote" in
  let delete =
    descendant_with_identifier renderer screen "button.graph.delete.local"
  in
  let local_title_stack =
    descendant_with_node_kind renderer local_row Lui_protocol.Column
  in
  let delete_action =
    descendant_with_node_kind renderer delete Lui_protocol.MenuItem
  in
  check_eq ~msg:"graphs use the platform-native List container"
    (node renderer screen)
    (Some Lui_protocol.ListContainer);
  check_eq ~msg:"local graphs have a native section header"
    (node renderer
       (child_with_identifier renderer screen "heading.graphs.local"))
    (Some Lui_protocol.Heading);
  check_eq ~msg:"remote graphs have a native section header"
    (node renderer
       (child_with_identifier renderer screen "heading.graphs.remote"))
    (Some Lui_protocol.Heading);
  check_eq ~msg:"graph rows match main's content height"
    (property_int renderer local_row Lui_protocol.MinHeight)
    44;
  check_eq ~msg:"Refresh uses main's clockwise arrow"
    (property_string renderer refresh Lui_protocol.InlineIconName)
    "app:refresh";
  check_eq ~msg:"Add sync graph uses a plus in the toolbar"
    (property_string renderer add Lui_protocol.InlineIconName)
    "app:add";
  check_eq ~msg:"the Graphs add icon uses the same toolbar style as the Flashcards add icon"
    (property_string renderer add Lui_protocol.StyleClass) "system-toolbar-icon";
  check_eq ~msg:"Graphs has a single create action in its header"
    (child_with_identifier renderer screen "button.graph-add") (-1);
  check_eq ~msg:"Graphs uses the create action instead of Calendar"
    (descendant_with_identifier renderer navigation "button.journal-calendar") (-1);
  check_eq ~msg:"downloaded graphs use native list rows"
    (node renderer local_row)
    (Some Lui_protocol.ListItem);
  check_eq ~msg:"remote graphs use native list rows"
    (node renderer remote_row)
    (Some Lui_protocol.ListItem);
  check_eq ~msg:"Refresh is a native List row rather than a styled button"
    (node renderer refresh)
    (Some Lui_protocol.ListItem);
  check_eq ~msg:"Add sync graph is a native toolbar button"
    (node renderer add)
    (Some Lui_protocol.Button);
  check_eq ~msg:"local graph rows use main's database icon"
    (property_string renderer local_row Lui_protocol.InlineIconName)
    "app:graph-local";
  check_eq ~msg:"native graph rows do not add card padding"
    (property_int renderer local_row Lui_protocol.PaddingValue)
    (-1);
  check_eq ~msg:"native graph rows do not add a custom card radius"
    (property_int renderer local_row Lui_protocol.CornerRadius)
    (-1);
  check_eq ~msg:"native graph rows do not add a custom surface"
    (property_string renderer local_row Lui_protocol.BackgroundValue)
    "<missing>";
  check ~msg:"graphs keeps its refresh identifier" (refresh <> -1);
  check ~msg:"local graphs remain addressable" (local_row <> -1);
  check_eq ~msg:"preparing local graphs stay interactive like main"
    (descendant_enabled renderer screen "graph.local")
    (Some true);
  check ~msg:"remote graphs remain addressable" (remote_row <> -1);
  check ~msg:"local graphs expose deletion" (delete <> -1);
  check_eq ~msg:"graph deletion is available only through the long-press menu"
    (property_string renderer local_row Lui_protocol.StyleClass)
    "context-menu-only";
  check_eq ~msg:"the visible native Menu owns main's deletion identifier"
    (node renderer delete)
    (Some Lui_protocol.ContextMenu);
  check_eq ~msg:"local graph titles keep main's native HStack compression"
    (property_float renderer local_title_stack Lui_protocol.GrowValue)
    (-1.0);
  check_eq ~msg:"graph deletion does not add an icon absent from main"
    (property_string renderer delete_action Lui_protocol.InlineIconName)
    "<missing>";
  dispatch application (Lui_protocol.Press add);
  flush application;
  let application_root = Lui_app.root_node application in
  let form =
    descendant_with_identifier renderer application_root "form.graph-create"
  in
  let toolbar =
    descendant_with_identifier renderer application_root
      "toolbar.graph-create"
  in
  check ~msg:"graph fields use one native form group" (form <> -1);
  check ~msg:"graph actions use the navigation toolbar" (toolbar <> -1);
  if form <> -1 && toolbar <> -1 then begin
    check_eq ~msg:"graph fields retain their form presentation"
      (property_string renderer form Lui_protocol.StyleClass)
      "form";
    check_eq ~msg:"modal actions retain their navigation placement"
      (property_string renderer toolbar Lui_protocol.StyleClass)
      "navigation-actions";
    check ~msg:"add graph exposes the existing graph-name field"
      (descendant_with_identifier renderer form "field.graph-name" <> -1);
    check_eq ~msg:"Cancel uses the platform cancellation placement"
      (property_string renderer
         (descendant_with_identifier renderer toolbar
            "button.graph-add.cancel")
         Lui_protocol.StyleClass)
      "cancellation-action";
    check_eq ~msg:"Add uses the platform confirmation placement"
      (property_string renderer
         (descendant_with_identifier renderer toolbar
            "button.graph-add.confirm")
         Lui_protocol.StyleClass)
      "confirmation-action";
    check_eq ~msg:"Add remains disabled while the graph name is blank"
      (descendant_enabled renderer toolbar "button.graph-add.confirm")
      (Some false)
  end

let kotlin_graphs_use_a_compact_material_action_group () =
  let application = App.create (kotlin_backend ()) in
  let local = graph "local" "Local graph" false true in
  let remote = graph "remote" "Remote graph" false true in
  let projection =
    {
      (empty_core_projection ()) with
      selected_graph_id = Some "local";
      graph_name = Some "Local graph";
      graphs = [ local; remote ];
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.ShowGraphs;
  flush application;
  let renderer = Lui_app.runtime application in
  let screen =
    descendant_with_identifier renderer (main_root renderer application)
      "screen.graphs"
  in
  let actions =
    child_with_identifier renderer screen "row.graphs.actions"
  in
  let local_row = child_with_identifier renderer screen "graph.local" in
  check ~msg:"Android groups catalog actions into one compact Material row"
    (actions <> -1);
  if actions <> -1 then begin
    let refresh =
      descendant_with_identifier renderer actions "button.graphs.refresh"
    in
    let add =
      descendant_with_identifier renderer actions "button.graph-add"
    in
    check_eq ~msg:"Material actions use the compact spacing scale"
      (property_int renderer actions Lui_protocol.Gap)
      12;
    check_eq ~msg:"Material actions align with graph row content"
      (property_int renderer actions Lui_protocol.PaddingValue)
      16;
    check_eq ~msg:"Refresh is a Material button rather than a list row"
      (node renderer refresh)
      (Some Lui_protocol.Button);
    check_eq ~msg:"Refresh has lower emphasis than graph creation"
      (property_string renderer refresh Lui_protocol.VariantValue)
      "secondary";
    check_eq ~msg:"Refresh has an immediately recognizable sync icon"
      (property_string renderer refresh Lui_protocol.InlineIconName)
      "app:sync-status";
    check_eq ~msg:"Refresh shares the available action width"
      (property_float renderer refresh Lui_protocol.GrowValue)
      1.0;
    check_eq ~msg:"Add graph is a Material button rather than a list row"
      (node renderer add)
      (Some Lui_protocol.Button);
    check_eq ~msg:"Add graph is the clear primary action"
      (property_string renderer add Lui_protocol.VariantValue)
      "primary";
    check_eq ~msg:"Add graph uses the native Android add icon"
      (property_string renderer add Lui_protocol.InlineIconName)
      "app:add";
    check_eq ~msg:"Add graph shares the available action width"
      (property_float renderer add Lui_protocol.GrowValue)
      1.0;
    dispatch application (Lui_protocol.Press refresh);
    flush application;
    check_eq ~msg:"the Material Refresh button reaches the LG effect boundary"
      (App.model application).pending_effects
      [ Model.RefreshGraphsEffect 1 ]
  end;
  check_eq ~msg:"catalog entries remain native lazy list rows"
    (node renderer local_row)
    (Some Lui_protocol.ListItem)

let kotlin_add_graph_sheet_uses_one_material_form_layout () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application Model.OpenCreateGraph;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let sheet =
    descendant_with_identifier renderer root "sheet.graph-create"
  in
  let layout =
    descendant_with_identifier renderer sheet "layout.graph-create.sheet"
  in
  check_eq ~msg:"Kotlin bounds the Add graph Material sheet"
    (property_int renderer sheet Lui_protocol.HeightValue)
    480;
  check_eq ~msg:"Kotlin gives the backend one composed Add graph child"
    (List.length (children renderer sheet))
    1;
  check ~msg:"Kotlin owns one vertical Add graph layout" (layout <> -1);
  if layout <> -1 then begin
    let form =
      descendant_with_identifier renderer layout "form.graph-create"
    in
    let encryption =
      descendant_with_identifier renderer layout "toggle.graph-encryption"
    in
    check ~msg:"the form remains inside the composed layout" (form <> -1);
    check_eq ~msg:"the Material form fills the sheet width"
      (property_string renderer form Lui_protocol.CrossAlignment)
      "stretch";
    check_eq ~msg:"encryption uses a native Material switch row"
      (node renderer encryption)
      (Some Lui_protocol.SwitchControl);
    check ~msg:"the actions remain inside the composed layout"
      (descendant_with_identifier renderer layout "toolbar.graph-create"
      <> -1)
  end

let kotlin_add_graph_sheet_shows_creation_errors_inline () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application Model.OpenCreateGraph;
  send application (Model.ChangeNewGraphName "Broken graph");
  send application Model.SubmitCreateGraph;
  send application (Model.DequeueEffect 1);
  send application
    (Model.ResolveEffect (1, false, "Initial snapshot upload failed"));
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let error =
    descendant_with_identifier renderer root "text.graph-create.error"
  in
  check_eq ~msg:"graph creation diagnostics do not render in the sheet" error (-1);
  check ~msg:"graph creation diagnostics enter the host log"
    (List.mem "Initial snapshot upload failed" (reported_errors (App.model application)))

let graph_lifecycle_operations_show_loading () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let local = graph "local" "Local graph" false true in
    start application;
    send application (Model.ApplyCoreSnapshot
      { (empty_core_projection ()) with graphs = [local]; selected_graph_id = None });
    send application (Model.ApplyLocalGraphIds ["local"]);
    send application Model.ShowGraphs;
    send application Model.OpenCreateGraph;
    send application (Model.ChangeNewGraphName "New graph");
    send application Model.SubmitCreateGraph;
    flush application;
    let renderer = Lui_app.runtime application in
    let find id = descendant_with_identifier renderer (Lui_app.root_node application) id in
    check ~msg:"queued graph creation immediately shows progress" (find "graph-create.loading" <> -1);
    send application (Model.DequeueEffect 1);
    flush application;
    check ~msg:"running graph creation retains progress" (find "graph-create.loading" <> -1);
    check_eq ~msg:"creation cannot be cancelled while storage is changing"
      (descendant_enabled renderer (Lui_app.root_node application) "button.graph-add.cancel") (Some false);
    send application (Model.ResolveEffect (1, false, "Creation failed"));
    flush application;
    check_eq ~msg:"failed creation clears progress" (find "graph-create.loading") (-1);
    send application Model.DismissCreateGraph;
    send application (Model.RequestDeleteGraph "local");
    send application Model.ConfirmDeleteGraph;
    flush application;
    check ~msg:"queued graph deletion immediately shows progress" (find "graph-delete.loading" <> -1);
    let deletion_id = Model.effect_id (List.find (function Model.DeleteLocalGraphEffect _ -> true | _ -> false)
      (App.model application).pending_effects) in
    send application (Model.DequeueEffect deletion_id);
    flush application;
    check ~msg:"running graph deletion retains progress" (find "graph-delete.loading" <> -1);
    send application (Model.ResolveEffect (deletion_id, false, "Deletion failed"));
    flush application;
    check_eq ~msg:"failed deletion clears progress" (find "graph-delete.loading") (-1);
    send application (Model.RequestDeleteGraph "local");
    send application Model.ConfirmDeleteGraph;
    flush application;
    let deletion_id = Model.effect_id (List.find (function Model.DeleteLocalGraphEffect _ -> true | _ -> false)
      (App.model application).pending_effects) in
    send application (Model.DequeueEffect deletion_id);
    send application (Model.ResolveEffect (deletion_id, true, ""));
    flush application;
    check_eq ~msg:"successful deletion clears progress" (find "graph-delete.loading") (-1)
  ) [ios_backend; kotlin_backend]

let graph_lifecycle_effects_disable_duplicate_actions () =
  let application = App.create (ios_backend ()) in
  let local = graph "local" "Local graph" false true in
  let remote = graph "remote" "Remote graph" true true in
  let projection =
    {
      (empty_core_projection ()) with
      graphs = [ local; remote ];
      selected_graph_id = None;
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.ShowGraphs;
  send application Model.RefreshGraphs;
  send application (Model.DequeueEffect 1);
  flush application;
  let renderer = Lui_app.runtime application in
  let screen =
    child_with_identifier renderer (main_root renderer application)
      "screen.graphs"
  in
  let refresh =
    child_with_identifier renderer screen "button.graphs.refresh"
  in
  let loading = child_with_identifier renderer screen "graphs.loading" in
  check_eq ~msg:"an in-flight refresh cannot be requested twice"
    (descendant_enabled renderer screen "button.graphs.refresh")
    (Some false);
  check ~msg:"refresh renders native progress feedback" (loading <> -1);
  check_eq
    ~msg:
      "ready encrypted graphs rely on main's lock icon without extra status \
       text"
    (descendant_with_identifier renderer screen "graph.status.remote")
    (-1);
  dispatch application (Lui_protocol.Press refresh);
  flush application;
  check_eq ~msg:"disabled refresh does not enqueue duplicate work"
    (App.model application).pending_effects [];
  send application (Model.RequestDeleteGraph "local");
  send application Model.ConfirmDeleteGraph;
  send application (Model.DequeueEffect 2);
  flush application;
  check_eq
    ~msg:
      "the local graph row disables every action while deletion is in flight"
    (descendant_enabled renderer (main_root renderer application)
       "graph.local")
    (Some false)

let empty_graph_picker_replaces_refresh_with_progress_while_loading () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.RefreshGraphs;
  send application (Model.DequeueEffect 1);
  flush application;
  let renderer = Lui_app.runtime application in
  let picker =
    child_with_identifier renderer (main_root renderer application)
      "screen.graph-picker"
  in
  check ~msg:"an empty refreshing catalog shows progress"
    (child_with_identifier renderer picker "graphs.loading" <> -1);
  check_eq ~msg:"the empty picker hides refresh while it is running"
    (child_with_identifier renderer picker "button.graphs.refresh")
    (-1)

let graph_deletion_confirmation_names_the_local_graph () =
  let application = App.create (ios_backend ()) in
  let local = graph "local" "Local graph" false true in
  let projection =
    {
      (empty_core_projection ()) with
      graphs = [ local ];
      selected_graph_id = None;
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.ShowGraphs;
  send application (Model.RequestDeleteGraph "local");
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let gate = descendant_with_identifier renderer root "graph-delete.presentation-gate" in
  check ~msg:"the sheet waits for the native menu transition" (gate <> -1);
  check_eq (descendant_with_identifier renderer root "dialog.graph-delete") (-1);
  dispatch application (Lui_protocol.Appear gate);
  flush application;
  let warning =
    descendant_with_identifier renderer root "text.graph-delete-warning"
  in
  check ~msg:"the graph deletion warning has a stable identifier"
    (warning <> -1);
  let confirmation = descendant_with_identifier renderer root "dialog.graph-delete" in
  let confirm = descendant_with_identifier renderer confirmation "button.graph-delete.confirm" in
  check_eq ~msg:"iOS presents a destructive confirmation action"
    (property_string renderer confirm Lui_protocol.VariantValue) "destructive";
  send application Model.CancelDeleteGraph;
  flush application;
  check_eq ~msg:"cancelling a deletion leaves the graph local"
    (App.model application).local_graph_ids ["local"];
  send application (Model.RequestDeleteGraph "local");
  send application (Model.ApplyGraphLoading true);
  flush application;
  dispatch application (Lui_protocol.Appear
    (descendant_with_identifier renderer root "graph-delete.presentation-gate"));
  flush application;
  check_eq ~msg:"opening a graph discards an unpresented deletion confirmation"
    (App.model application).pending_graph_deletion None;
  send application (Model.ApplyGraphLoading false);
  send application (Model.RequestDeleteGraph "local");
  flush application;
  dispatch application (Lui_protocol.Appear
    (descendant_with_identifier renderer root "graph-delete.presentation-gate"));
  send application Model.ConfirmDeleteGraph;
  send application (Model.DequeueEffect 1);
  send application
    (Model.ResolveEffect (1, false, "Could not delete graph"));
  flush application;
  let error =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "error.banner"
  in
  check_eq ~msg:"platform diagnostics do not render after the confirmation closes" error (-1);
  check ~msg:"the host log preserves the platform reason"
    (List.mem "Could not delete graph" (reported_errors (App.model application)))

let kotlin_language_changes_keep_the_sidebar_children_live () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application (Model.ApplyCoreSnapshot
    { (empty_core_projection ()) with selected_graph_id = Some "local";
      graph_name = Some "Local graph" });
  List.iter (fun language ->
    send application (Model.ChooseSettingsLanguage language);
    flush application;
    let renderer = Lui_app.runtime application in
    let sidebar = extension_node application "sidebar-overlay" in
    List.iter (fun key ->
      match extension_property application sidebar key with
      | Some (Lui_protocol.IntValue child) ->
        check ~msg:(language ^ " keeps a live sidebar " ^ key)
          (node renderer child <> None)
      | _ -> failwith ("Missing sidebar child: " ^ key))
      ["main-id"; "panel-id"; "settings-id"];
    check ~msg:(language ^ " retains Journals")
      (descendant_with_identifier renderer (Lui_app.root_node application) "pane.journals" <> -1))
    ["zh-CN"; "ar"; "system"]

let kotlin_graph_deletion_uses_a_material_destructive_dialog () =
  let application = App.create (kotlin_backend ()) in
  let local = graph "local" "Local graph" false true in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graphs = [ local ];
         selected_graph_id = None;
       });
  send application (Model.ApplyLocalGraphIds [ "local" ]);
  send application Model.ShowGraphs;
  send application (Model.RequestDeleteGraph "local");
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let dialog =
    descendant_with_identifier renderer root "dialog.graph-delete"
  in
  let warning_icon =
    descendant_with_identifier renderer dialog "icon.graph-delete-warning"
  in
  let cancel =
    descendant_with_identifier renderer dialog "button.graph-delete.cancel"
  in
  let confirm =
    descendant_with_identifier renderer dialog "button.graph-delete.confirm"
  in
  check_eq ~msg:"the irreversible warning uses a Material icon"
    (property_string renderer warning_icon Lui_protocol.IconName)
    "app:warning";
  check ~msg:"the native dialog owns both action buttons"
    (List.mem cancel (children renderer dialog) &&
     List.mem confirm (children renderer dialog));
  check_eq ~msg:"Cancel remains the quiet action"
    (property_string renderer cancel Lui_protocol.VariantValue)
    "ghost";
  check_eq ~msg:"Delete is visually marked as destructive"
    (property_string renderer confirm Lui_protocol.VariantValue)
    "destructive"

let search_lifecycle_keeps_query_owned_by_the_lg_model () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let chrome = native_bottom_chrome renderer application in
  let search_button =
    descendant_with_identifier renderer chrome "button.search"
  in
  check_eq ~msg:"search keeps the main-branch accessibility identifier"
    (property_string renderer search_button
       Lui_protocol.AccessibilityIdentifier)
    "button.search";
  dispatch application (Lui_protocol.Press search_button);
  flush application;
  check ~msg:"search presentation is model-owned"
    (App.model application).search_open;
  let search_root = main_root renderer application in
  let search_extension =
    extension_node application "native-search-presentation"
  in
  check_eq ~msg:"search wraps app navigation so both native stacks are independent"
    (List.hd (children renderer (List.hd (children renderer search_extension))))
    (extension_node application "native-navigation-stack");
  check ~msg:"the underlying page keeps its capture and search chrome ready during dismissal"
    (descendant_with_identifier renderer (native_bottom_chrome renderer application) "button.search" <> -1);
  let search_panel =
    child_with_identifier renderer search_root "screen.search"
  in
  check_eq ~msg:"search presentation keeps its screen identifier"
    (property_string renderer search_panel
       Lui_protocol.AccessibilityIdentifier)
    "screen.search";
  check_eq ~msg:"LG does not duplicate the platform search field"
    (descendant_with_identifier renderer search_panel "field.search")
    (-1);
  check_eq ~msg:"full-screen search replaces the journal list"
    (descendant_with_identifier renderer search_root "list.outliner")
    (-1);
  check_eq ~msg:"full-screen search hides the journal header controls"
    (child_with_identifier renderer search_root "button.sidebar")
    (-1);
  check_eq ~msg:"full-screen search owns the complete visible surface"
    (child_with_identifier renderer search_root "button.connection")
    (-1);
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( search_extension,
         "native-search-presentation",
         "query-changed",
         Lui_protocol.String_map.singleton "query"
           (Lui_protocol.StringValue "project alpha") ));
  flush application;
  check_eq ~msg:"the query is stored in LG state"
    (App.model application).search_query "project alpha";
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( search_extension,
         "native-search-presentation",
         "dismiss",
         Lui_protocol.String_map.empty ));
  flush application;
  check ~msg:"close removes the search presentation"
    (not (App.model application).search_open);
  check_eq ~msg:"close clears transient search input"
    (App.model application).search_query "";
  check_eq ~msg:"the retained search subtree is disposed"
    (child_with_identifier renderer (main_root renderer application)
       "screen.search")
    (-1)

let bottom_chrome_presentation_is_mutually_exclusive () =
  let journal =
    {
      (Model.initial ()) with
      Model.selected_graph = Some "Work";
      selected_graph_id = Some "graph-a";
    }
  in
  let expanded = { journal with Model.composer_expanded = true } in
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft";
      caret_utf16_offset = 5;
    }
  in
  check_eq ~msg:"the journal root defaults to Capture and Search"
    (View_base.bottom_chrome_presentation journal)
    "capture-and-search";
  check_eq ~msg:"expanded Capture replaces Search"
    (View_base.bottom_chrome_presentation expanded)
    "expanded-composer";
  check_eq ~msg:"the editor replaces an expanded composer"
    (View_base.bottom_chrome_presentation
       { expanded with Model.outliner_editing = Some editing })
    "outliner-editor";
  check_eq ~msg:"selection has highest priority"
    (View_base.bottom_chrome_presentation
       {
         expanded with
         Model.outliner_editing = Some editing;
         outliner_selected_block_ids = [ "block-a" ];
       })
    "outliner-selection";
  check_eq ~msg:"node pages keep Capture visible like main"
    (View_base.bottom_chrome_presentation
       {
         journal with
         Model.app_navigation_path = [ Model.NodeRoute "node-a" ];
       })
    "capture-and-search"

let composer_matches_the_main_branch_expand_draft_and_send_contract () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let chrome = native_bottom_chrome renderer application in
  let placement =
    descendant_with_identifier renderer chrome "row.bottom.capture"
  in
  let search =
    descendant_with_identifier renderer chrome "button.search"
  in
  let collapsed =
    descendant_with_identifier renderer chrome "button.composer.expand"
  in
  check_eq ~msg:"Capture floats above the Outliner like main"
    (extension_property application navigation
       "bottom-occupies-layout-space")
    (Some (Lui_protocol.BoolValue false));
  check_eq
    ~msg:
      "the collapsed bottom row fills the viewport for symmetric edge insets"
    (property_float renderer placement Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"collapsed search uses the main branch icon control"
    (property_string renderer search Lui_protocol.InlineIconName)
    "app:bottom-search";
  check_eq ~msg:"search keeps semantic ghost styling"
    (property_string renderer search Lui_protocol.VariantValue)
    "ghost";
  check_eq ~msg:"collapsed capture keeps its automation identifier"
    (property_string renderer collapsed Lui_protocol.AccessibilityIdentifier)
    "button.composer.expand";
  dispatch application (Lui_protocol.Press collapsed);
  flush application;
  check ~msg:"capture expands from LG-owned state"
    (App.model application).composer_expanded;
  check_eq ~msg:"expanded Capture replaces Search"
    (descendant_with_identifier renderer
       (native_bottom_chrome renderer application)
       "button.search")
    (-1);
  let expanded_chrome = native_bottom_chrome renderer application in
  let expanded_row =
    descendant_with_identifier renderer expanded_chrome
      "row.composer.placement"
  in
  let expanded_composer =
    descendant_with_identifier renderer expanded_chrome
      "surface.composer.root"
  in
  let expanded =
    parent_with_child_identifier renderer expanded_composer "row.composer.controls"
  in
  let field =
    descendant_with_extension renderer application expanded "composer-input"
  in
  let controls =
    descendant_with_identifier renderer expanded "row.composer.controls"
  in
  let top_spacer =
    descendant_with_identifier renderer expanded "spacer.composer.top"
  in
  let field_controls_spacer =
    descendant_with_identifier renderer expanded
      "spacer.composer.field-controls"
  in
  let control_children = children renderer controls in
  let attachment =
    descendant_with_identifier renderer controls "button.attachment"
  in
  let task_status_node =
    descendant_with_identifier renderer controls "button.task-status"
  in
  let control_spacer =
    descendant_with_identifier renderer controls "spacer.composer.controls"
  in
  let send_button =
    descendant_with_identifier renderer controls "button.send"
  in
  check_eq
    ~msg:"expanded Capture keeps intrinsic bottom-overlay height"
    (property_string renderer expanded_row Lui_protocol.CrossAlignment)
    "center";
  check_eq
    ~msg:"expanded Capture does not stretch vertically inside its column"
    (property_float renderer expanded_row Lui_protocol.GrowValue)
    (-1.0);
  check_eq ~msg:"expanded Capture uses the native input"
    (extension_property application field "placeholder")
    (Some (Lui_protocol.StringValue "Capture"));
  check_eq ~msg:"expanded capture keeps its stable surface identifier"
    (property_string renderer expanded_composer
       Lui_protocol.AccessibilityIdentifier)
    "surface.composer.root";
  check_eq ~msg:"the composer adds main's six-point top inset delta"
    (property_int renderer top_spacer Lui_protocol.HeightValue)
    6;
  check_eq ~msg:"the field and controls retain main's separation"
    (property_int renderer field_controls_spacer Lui_protocol.HeightValue)
    8;
  check_eq ~msg:"attachment keeps its automation identifier"
    (property_string renderer attachment Lui_protocol.AccessibilityIdentifier)
    "button.attachment";
  check_eq ~msg:"task status keeps its automation identifier"
    (property_string renderer task_status_node
       Lui_protocol.AccessibilityIdentifier)
    "button.task-status";
  check_eq
    ~msg:"composer controls keep a fixed footer height as the draft grows"
    (property_int renderer controls Lui_protocol.HeightValue)
    44;
  let tag, reference = List.nth control_children 2, List.nth control_children 3 in
  check ~msg:"the page reference is directly after Tag in Capture"
    (descendant_with_identifier renderer tag "button.composer.tags" <> -1
     && List.mem (extension_node application "composer-reference-button") (children renderer reference));
  check_eq ~msg:"the composer spacer remains directly testable"
    (property_string renderer control_spacer
       Lui_protocol.AccessibilityIdentifier)
    "spacer.composer.controls";
  check_eq ~msg:"the composer task button uses main's task icon"
    (property_string renderer task_status_node Lui_protocol.InlineIconName)
    "app:toolbar-task";
  check_eq ~msg:"a flexible spacer keeps Send at the trailing edge"
    (property_float renderer control_spacer Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"send keeps its automation identifier"
    (property_string renderer send_button Lui_protocol.AccessibilityIdentifier)
    "button.send";
  check_eq ~msg:"send uses main's upward arrow"
    (property_string renderer send_button Lui_protocol.InlineIconName)
    "app:arrow-up";
  check_eq
    ~msg:"an empty draft lets native disabled styling dim main's black fill"
    (property_string renderer send_button Lui_protocol.BackgroundValue)
    "black";
  check_eq ~msg:"send arrow contrasts with the filled surface"
    (property_string renderer send_button Lui_protocol.ForegroundValue)
    "white";
  check_eq ~msg:"send uses a compact circular surface"
    (property_int renderer send_button Lui_protocol.WidthValue)
    36;
  check_eq ~msg:"send uses a compact circular surface"
    (property_int renderer send_button Lui_protocol.HeightValue)
    36;
  check_eq ~msg:"send remains circular"
    (property_int renderer send_button Lui_protocol.CornerRadius)
    18;
  send application (Model.ChangeComposerDraft "  Project note  ");
  flush application;
  let updated_chrome = native_bottom_chrome renderer application in
  let updated_send_button =
    descendant_with_identifier renderer updated_chrome "button.send"
  in
  check_eq ~msg:"a nonempty draft enables main's black send fill"
    (property_string renderer updated_send_button
       Lui_protocol.BackgroundValue)
    "black";
  check_eq ~msg:"draft text is model-owned without eager trimming"
    (App.model application).composer_draft "  Project note  ";
  send application Model.SendComposer;
  flush application;
  check_eq ~msg:"successful send clears the draft"
    (App.model application).composer_draft "";
  check_eq ~msg:"send clears persisted text before publishing capture"
    (App.model application).pending_effects
    [
      Model.PersistComposerDraftEffect (2, "");
      Model.SendCaptureEffect (3, "Project note");
    ];
  check_eq ~msg:"draft persistence and capture receive stable identifiers"
    (App.model application).next_effect_id 4;
  check ~msg:"send keeps the composer expanded like main"
    (App.model application).composer_expanded;
  let updated_navigation =
    extension_node application "native-navigation-stack"
  in
  check_eq ~msg:"the native host owns the outside-tap dismissal layer"
    (extension_property application updated_navigation
       "composer-dismissal-enabled")
    (Some (Lui_protocol.BoolValue true));
  send application Model.DismissComposer;
  flush application;
  check ~msg:"the native outside-tap layer dismisses through LG state"
    (not (App.model application).composer_expanded)

let ios_bottom_tabs_and_actions_use_separate_groups () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let chrome = native_bottom_chrome renderer application in
  let row =
    descendant_with_identifier renderer chrome "row.bottom.capture"
  in
  let search =
    descendant_with_identifier renderer chrome "button.search"
  in
  let capture =
    descendant_with_identifier renderer chrome "button.composer.expand"
  in
  let top_inset =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "spacer.outliner.top"
  in
  let tabs = descendant_with_identifier renderer row "group.bottom.tabs" in
  let actions = descendant_with_identifier renderer row "group.bottom.actions" in
  let tab name = descendant_with_identifier renderer tabs ("tab.bottom." ^ name) in
  let selected id = property_bool renderer id Lui_protocol.Selected in
  let strip = descendant_with_extension renderer application row "bottom-tab-strip" in
  let current_strip () =
    descendant_with_extension renderer application (native_bottom_chrome renderer application) "bottom-tab-strip" in
  let select_tab index =
    dispatch application (Lui_protocol.ExtensionEvent (current_strip (), "bottom-tab-strip", "select",
      Lui_protocol.String_map.singleton "index" (Lui_protocol.IntValue index)));
    flush application in
  check_eq (children renderer tabs) (List.map tab ["home"; "tasks"; "notifications"]);
  check_eq (children renderer actions) [search; capture];
  List.iter (fun (id, width) ->
    check_eq (property_int renderer id Lui_protocol.WidthValue) width;
    check_eq (property_int renderer id Lui_protocol.HeightValue) 50)
    (List.map (fun id -> id, 58) (children renderer tabs)
     @ List.map (fun id -> id, 50) (children renderer actions));
  check_eq (property_string renderer capture Lui_protocol.InlineIconName) "app:capture-circle";
  let before_hold = App.model application in
  dispatch application (Lui_protocol.LongPress capture);
  flush application;
  check_eq ~msg:"holding Capture requests the compact Photos picker"
    (App.model application).pending_effects
    (before_hold.pending_effects
     @ [Model.PresentAttachmentEffect (before_hold.next_effect_id, "quick-photos")]);
  check ~msg:"holding Capture leaves the text composer collapsed"
    (not (App.model application).composer_expanded);
  check_eq (selected (tab "home")) true;
  select_tab 1;
  check_eq (selected (tab "tasks")) true;
  check_eq (extension_property application strip "selected-index") (Some (Lui_protocol.IntValue 1));
  check_eq (selected (tab "home")) false;
  check (descendant_with_identifier renderer (Lui_app.root_node application) "tasks.empty" <> -1);
  select_tab 3;
  check_eq (App.model application).destination Model.TasksDestination;
  let root = Lui_app.root_node application in
  let inbox () = descendant_with_identifier renderer root "screen.notifications" in
  let retained_inbox = inbox () in
  check_eq (node renderer retained_inbox) (Some Lui_protocol.VirtualList);
  check (not (selected retained_inbox));
  select_tab 2;
  check_eq (App.model application).destination Model.NotificationsDestination;
  check (selected (tab "notifications"));
  check_eq (inbox ()) retained_inbox;
  check (selected retained_inbox);
  check_eq (tab "flashcards") (-1);
  send application Model.OpenSidebar;
  flush application;
  dispatch application (Lui_protocol.Press (descendant_with_identifier renderer root "link.sidebar.flashcards"));
  flush application;
  check_eq (App.model application).destination Model.FlashcardsDestination;
  check_eq (inbox ()) retained_inbox;
  check (not (selected retained_inbox));
  check_eq (extension_property application strip "selected-index") (Some (Lui_protocol.IntValue (-1)));
  dispatch application (Lui_protocol.Press capture);
  flush application;
  check (App.model application).composer_expanded;
  send application Model.DismissComposer;
  flush application;
  let chrome = native_bottom_chrome renderer application in
  dispatch application (Lui_protocol.Press (descendant_with_identifier renderer chrome "tab.bottom.home"));
  flush application;
  check_eq (App.model application).destination Model.JournalsDestination;
  check_eq ~msg:"iOS keeps main's compact native-navigation inset"
    (property_int renderer top_inset Lui_protocol.HeightValue)
    16;
  check_eq (App.model application).home_scroll_request 0;
  select_tab 0;
  check_eq ~msg:"a single Home reselect requests a return to the top"
    (App.model application).home_scroll_request 1;
  select_tab 1;
  send application Model.ExpandComposer;
  flush application;
  check ~msg:"Capture defaults to a task on Tasks" ((App.model application).selected_task_status <> None);
  send application Model.DismissComposer;
  flush application;
  select_tab 0;
  check_eq ~msg:"switching from Tasks to Home keeps the previous scroll position"
    (App.model application).home_scroll_request 1;
  check_eq (App.model application).destination Model.JournalsDestination;
  select_tab 0;
  check_eq (App.model application).home_scroll_request 2;
  send application Model.ExpandComposer;
  flush application;
  check_eq ~msg:"Dismissing an empty task capture preserves normal capture on Home"
    (App.model application).selected_task_status None

let composer_dismissal_preserves_an_unsent_draft () =
  let expanded = Model.update (Model.initial ()) Model.ExpandComposer in
  let drafted =
    Model.update expanded (Model.ChangeComposerDraft "Later")
  in
  let dismissed = Model.update drafted Model.DismissComposer in
  let empty_send = Model.update dismissed Model.SendComposer in
  let sidebar_open = Model.update drafted Model.OpenSidebar in
  check ~msg:"dismiss collapses composer state"
    (not dismissed.composer_expanded);
  check_eq ~msg:"dismiss preserves the persisted draft"
    dismissed.composer_draft "Later";
  check ~msg:"opening the sidebar collapses the composer"
    (sidebar_open.sidebar_open && not sidebar_open.composer_expanded
     && not sidebar_open.composer_autofocus);
  check_eq ~msg:"opening the sidebar preserves an unsent draft"
    sidebar_open.composer_draft "Later";
  check_eq ~msg:"a preserved non-empty draft can still be submitted"
    empty_send.pending_effects
    [
      Model.PersistComposerDraftEffect (2, "");
      Model.SendCaptureEffect (3, "Later");
    ]

let pending_outliner_text_keeps_the_latest_optimistic_edit () =
  let latest =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Latest local text";
      caret_utf16_offset = 17;
    }
  in
  let stale =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Stale core text";
      caret_utf16_offset = 15;
    }
  in
  let projection =
    {
      (empty_core_projection ()) with
      Model.projection_outliner_editing = Some stale;
      projection_outliner_autocomplete_candidates = [
        { Model.candidate_index = 0; candidate_group = None; candidate_label = "Old result"; candidate_markup_json = "[]";
          candidate_value = "old-result" } ];
    }
  in
  let pending =
    {
      (Model.initial ()) with
      Model.outliner_editing = Some latest;
      pending_effects =
        [
          Model.ChangeOutlinerTextEffect (1, "block-a", "Latest local text", 17);
        ];
    }
  in
  let preserved =
    Model.update pending (Model.ApplyCoreSnapshot projection)
  in
  let settled =
    Model.update
      { pending with Model.pending_effects = [] }
      (Model.ApplyCoreSnapshot projection)
  in
  check_eq ~msg:"an older core response cannot overwrite queued typing"
    preserved.outliner_editing (Some latest);
  check_eq ~msg:"an older autocomplete response cannot publish stale candidates"
    preserved.outliner_autocomplete_candidates [];
  check_eq ~msg:"the authoritative value applies after local typing settles"
    settled.outliner_editing (Some stale)

let reference_autocomplete_remains_mounted_while_typing () =
  List.iter (fun (kind, before, after, caret) ->
  let application = App.create (ios_backend ()) in
  start application;
  let editing = { Model.editing_uuid = "editing"; editing_is_task = None; editing_title = before; caret_utf16_offset = caret } in
  let candidate index label value = { Model.candidate_index = index; candidate_group = None; candidate_label = label; candidate_markup_json = "[]"; candidate_value = value } in
  let candidates = [candidate 0 "Project" "project"; candidate 1 "Progress" "progress"] in
  let projection = { (empty_core_projection ()) with
    selected_graph_id = Some "test-graph";
    projection_outliner_editing = Some editing;
    projection_outliner_autocomplete = Some { Model.autocomplete_kind = kind; autocomplete_query = "Pr" };
    projection_outliner_autocomplete_candidates = candidates;
    outliner_rows = [outline_row "editing" before] } in
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let renderer = Lui_app.runtime application in
  let find id = descendant_with_identifier renderer (native_bottom_chrome renderer application) id in
  let panel = find "toolbar.outliner.autocomplete" in
  check ~msg:"reference candidates initially render" (panel <> -1);
  let project = find "button.outliner.autocomplete.0" in
  send application (Model.ChangeOutlinerText ("editing", after, caret + 1));
  flush application;
  check_eq ~msg:"typing retains the mounted panel while the core computes candidates"
    (find "toolbar.outliner.autocomplete") panel;
  check_eq ~msg:"the last results remain visible during the request"
    (App.model application).outliner_autocomplete_candidates candidates;
  send application (Model.ApplyCoreSnapshot { projection with is_outliner_patch = true;
    projection_outliner_autocomplete = None;
    projection_outliner_autocomplete_candidates = [] });
  flush application;
  check_eq ~msg:"a delayed response cannot blank the reference panel"
    (find "toolbar.outliner.autocomplete") panel;
  check_eq ~msg:"stale responses do not close an active reference query"
    (App.model application).outliner_autocomplete projection.projection_outliner_autocomplete;
  send application (Model.MoveOutlinerCaret ("editing", caret + 1));
  flush application;
  check_eq ~msg:"caret input also retains candidates while its request is pending"
    (App.model application).outliner_autocomplete_candidates candidates;
  send application (Model.ResolveEffect (1, true, ""));
  send application (Model.ApplyCoreSnapshot { projection with is_outliner_patch = true;
    projection_outliner_editing = Some { editing with editing_title = after; caret_utf16_offset = caret + 1 };
    projection_outliner_autocomplete = Some { Model.autocomplete_kind = kind; autocomplete_query = "Pro" };
    projection_outliner_autocomplete_candidates = [candidate 0 "Progress" "progress"; candidate 1 "Project" "project"] });
  flush application;
  check_eq ~msg:"candidate identity follows its UUID across reordered results"
    (find "button.outliner.autocomplete.1") project;
  check_eq ~msg:"candidate count changes cannot resize the bottom panel"
    (property_int renderer panel Lui_protocol.HeightValue) 220;
  send application (Model.ApplyCoreSnapshot { projection with is_outliner_patch = true;
    projection_outliner_editing = Some { editing with editing_title = after; caret_utf16_offset = caret + 1 };
    projection_outliner_autocomplete_candidates = [] });
  flush application;
  check_eq ~msg:"empty results keep the reference panel mounted"
    (find "toolbar.outliner.autocomplete") panel;
  send application (Model.DequeueEffect 2);
  send application (Model.ResolveEffect (2, true, ""));
  send application (Model.ApplyCoreSnapshot { projection with is_outliner_patch = true;
    projection_outliner_editing = None; projection_outliner_autocomplete = None;
    projection_outliner_autocomplete_candidates = [] });
  flush application;
  check_eq ~msg:"finishing autocomplete removes the panel" (find "toolbar.outliner.autocomplete") (-1)

    ) [Model.TagAutocomplete, "#Pr", "#Pro", 3;
       Model.NodeAutocomplete, "[[Pr]]", "[[Pro]]", 4]

let favorite_blocks_open_at_the_root () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    let projection = match Response_snapshot.decode_response
      {|{"ok":true,"result":{"selectedGraphId":"graph","favorites":[{"uuid":"saved-block","title":"Saved block"}]}}|} with
      | Ok projection -> projection | Error error -> failwith error in
    send application (Model.ApplyCoreSnapshot projection);
    send application Model.OpenSidebar;
    flush application;
    let renderer = Lui_app.runtime application in
    let link = descendant_with_identifier renderer (Lui_app.root_node application) "link.sidebar.page.saved-block" in
    dispatch application (Lui_protocol.Press link);
    flush application;
    check_eq ~msg:"favorite blocks select the root just like favorite pages"
      (App.model application).pending_effects [Model.SelectSidebarPageEffect (1, "saved-block")];
    check_eq ~msg:"favorite blocks do not push a navigation route"
      (App.model application).app_navigation_path [];
    check ~msg:"favorite blocks leave the sidebar swipe enabled"
      (not (View_base.sidebar_drag_disabled_ (App.model application)));
    check_eq ~msg:"opening a favorite closes the drawer" (App.model application).sidebar_open false)
    [ios_backend (); kotlin_backend ()]

let outliner_typing_retains_reference_candidates () =
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft [[";
      caret_utf16_offset = 7;
    }
  in
  let autocomplete =
    {
      Model.autocomplete_kind = Model.NodeAutocomplete;
      autocomplete_query = "";
    }
  in
  let candidate =
    {
      Model.candidate_index = 0; candidate_group = None;
      candidate_label = "Card"; candidate_markup_json = "[]";
      candidate_value = "tag-card";
    }
  in
  let current =
    {
      (Model.initial ()) with
      Model.outliner_editing = Some editing;
      outliner_autocomplete = Some autocomplete;
      outliner_autocomplete_candidates = [ candidate ];
    }
  in
  let updated =
    Model.update current
      (Model.ChangeOutlinerText ("block-a", "Draft [[Project", 15))
  in
  check_eq ~msg:"typing keeps the reference list visible until refreshed candidates arrive"
    updated.outliner_autocomplete_candidates [candidate];
  check_eq
    ~msg:
      "the authoritative core query still runs after stale candidates \
       disappear"
    updated.pending_effects
    [
      Model.ChangeOutlinerTextEffect (1, "block-a", "Draft [[Project", 15);
    ]

let completion_requests_native_caret_selection () =
  let application = App.create (ios_backend ()) in
  start application;
  let editing = { Model.editing_uuid = "editing"; editing_is_task = None; editing_title = "[[wow]]"; caret_utf16_offset = 5 } in
  let projection = { (empty_core_projection ()) with selected_graph_id = Some "graph";
    projection_outliner_editing = Some editing;
    projection_outliner_autocomplete = Some { Model.autocomplete_kind = Model.NodeAutocomplete; autocomplete_query = "wow" };
    projection_outliner_autocomplete_candidates = [{ Model.candidate_index = 0; candidate_group = None; candidate_label = "wow"; candidate_markup_json = "[]"; candidate_value = "page" }];
    outliner_rows = [outline_row "editing" "[[wow]]"] } in
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  send application (Model.ChooseOutlinerAutocomplete "page");
  send application (Model.DequeueEffect 1);
  send application (Model.ApplyCoreSnapshot { projection with is_outliner_patch = true;
    projection_outliner_autocomplete = None; projection_outliner_autocomplete_candidates = [];
    projection_outliner_editing = Some { editing with caret_utf16_offset = 7 } });
  send application (Model.ResolveEffect (1, true, ""));
  flush application;
  let editor = extension_node application "outliner-editor" in
  check_eq ~msg:"completion explicitly requests caret movement even when its text is unchanged"
    (extension_property application editor "selection-revision") (Some (Lui_protocol.IntValue 1));
  send application (Model.ChooseOutlinerAutocomplete "page");
  send application (Model.DequeueEffect 3);
  send application (Model.ResolveEffect (3, false, "Rejected"));
  flush application;
  check_eq ~msg:"failed completions do not request a caret move"
    (extension_property application editor "selection-revision") (Some (Lui_protocol.IntValue 1))

let autocomplete_selection_waits_for_pending_text_to_settle () =
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft #Project";
      caret_utf16_offset = 14;
    }
  in
  let change =
    Model.ChangeOutlinerTextEffect (1, "block-a", "Draft #Project", 14)
  in
  let base =
    { (Model.initial ()) with Model.outliner_editing = Some editing }
  in
  let pending =
    { base with Model.pending_effects = [ change ]; next_effect_id = 2 }
  in
  let in_flight =
    { base with Model.in_flight_effects = [ change ]; next_effect_id = 2 }
  in
  let settled = { base with Model.next_effect_id = 2 } in
  check_eq ~msg:"completion queues behind pending typing"
    (Model.update pending
       (Model.ChooseOutlinerAutocomplete "tag-project"))
      .pending_effects
    [ change; Model.ChooseOutlinerAutocompleteEffect (2, "tag-project") ];
  let updated =
    Model.update in_flight
      (Model.ChooseOutlinerAutocomplete "tag-project")
  in
  check_eq ~msg:"in-flight typing retains ownership" updated.in_flight_effects
    [ change ];
  check_eq ~msg:"completion waits behind in-flight typing"
    updated.pending_effects
    [ Model.ChooseOutlinerAutocompleteEffect (2, "tag-project") ];
  check_eq
    ~msg:"the refreshed candidate remains selectable after typing settles"
    (Model.update settled
       (Model.ChooseOutlinerAutocomplete "tag-project"))
      .pending_effects
    [ Model.ChooseOutlinerAutocompleteEffect (2, "tag-project") ]

let hide_keyboard_waits_for_saved_outliner_projection () =
  let editing =
    { Model.editing_uuid = "block-a"; editing_is_task = None; editing_title = "Latest local text";
      caret_utf16_offset = 17 } in
  let autocomplete =
    { Model.autocomplete_kind = Model.NodeAutocomplete;
      autocomplete_query = "Latest" } in
  let change = Model.ChangeOutlinerTextEffect (1, "block-a", editing.editing_title, 17) in
  List.iter (fun (pending, in_flight) ->
    let current =
      { (Model.initial ()) with
        Model.outliner_editing = Some editing;
        outliner_rows = [journal_outline_row "block-a" "journal" "Old stored text" "Today" 20261021 0];
        outliner_autocomplete = Some autocomplete;
        pending_effects = pending; in_flight_effects = in_flight;
        next_effect_id = 2 } in
    let updated = Model.update current (Model.PerformOutlinerToolbarAction "hideKeyboard") in
    check_eq ~msg:"the editor stays mounted until the core saves its final text"
      updated.outliner_editing (Some editing);
    check_eq ~msg:"autocomplete stays with its editor until save completion"
      updated.outliner_autocomplete (Some autocomplete);
    check_eq ~msg:"finishing editing queues behind the latest text"
      updated.pending_effects (pending @ [Model.OutlinerToolbarEffect (2, "hideKeyboard")]);
    let delayed = Model.update updated
      (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
         is_outliner_patch = true; projection_outliner_editing = Some editing;
         projection_outliner_autocomplete = Some autocomplete }) in
    check_eq ~msg:"an earlier typing response cannot close and reopen the editor"
      delayed.outliner_editing (Some editing);
    let active = { updated with pending_effects = [];
      in_flight_effects = [Model.OutlinerToolbarEffect (2, "hideKeyboard")] } in
    let failed = Model.update active (Model.ResolveEffect (2, false, "Local save failed")) in
    check_eq ~msg:"a failed save keeps the draft and editor available"
      failed.outliner_editing (Some editing);
    let saved_row = journal_outline_row "block-a" "journal" editing.editing_title "Today" 20261021 0 in
    let finished = Model.update active
      (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
         is_outliner_patch = true; outliner_rows = [saved_row] }) in
    check_eq ~msg:"the saved projection dismisses the editor once"
      finished.outliner_editing None;
    check_eq ~msg:"the rendered row contains the saved title when the editor closes"
      (List.hd finished.outliner_rows).row_title editing.editing_title)
    [([], []); ([change], []); ([], [change])]

let leaving_block_editor_does_not_reopen_capture () =
  let editing = {Model.editing_uuid = "block-a"; editing_is_task = None; editing_title = "Block";
    caret_utf16_offset = 5} in
  let current = Model.update (Model.initial ()) Model.ExpandComposer in
  let current = {current with Model.composer_draft = "Unsent capture"} in
  let editing = Model.update current (Model.ApplyCoreSnapshot
    {(empty_core_projection ()) with is_outliner_patch = true;
      projection_outliner_editing = Some editing}) in
  check_eq ~msg:"block editing collapses the capture composer" editing.composer_expanded false;
  check_eq ~msg:"block editing clears the capture focus request" editing.composer_autofocus false;
  let finished = Model.update editing (Model.ApplyCoreSnapshot
    {(empty_core_projection ()) with is_outliner_patch = true}) in
  check_eq ~msg:"ending editing leaves capture collapsed" finished.composer_expanded false;
  check_eq ~msg:"ending editing cannot autofocus capture" finished.composer_autofocus false;
  check_eq ~msg:"the unsent capture draft survives" finished.composer_draft "Unsent capture";
  let reopened = Model.update finished Model.ExpandComposer in
  check_eq ~msg:"capture still opens when explicitly requested" reopened.composer_autofocus true

let outliner_return_handoff_retains_one_native_editor_node () =
  let application = App.create (ios_backend ()) in
  let first_row =
    journal_outline_row "block-a" "journal" "First" "Aug 28th, 2026"
      20260828 0
  in
  let second_row =
    journal_outline_row "block-b" "journal" "" "Aug 28th, 2026" 20260828 0
  in
  let first_editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "First";
      caret_utf16_offset = 5;
    }
  in
  let second_editing =
    {
      Model.editing_uuid = "block-b";
      editing_is_task = None;
      editing_title = "";
      caret_utf16_offset = 0;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       (Some first_editing) None [] [] [ first_row ] false []);
  flush application;
  let first_editor = extension_node application "outliner-editor" in
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       (Some second_editing) None [] [] [ first_row; second_row ] false []);
  flush application;
  check_eq ~msg:"Return moves one retained editor between keyed rows"
    (extension_node application "outliner-editor")
    first_editor

let composer_draft_restore_focus_and_dismissal_are_owned_by_lg () =
  let restored =
    Model.update (Model.initial ())
      (Model.ApplyComposerDraft "稍后处理\nsecond line")
  in
  let expanded = Model.update restored Model.ExpandComposer in
  let drafted =
    Model.update expanded (Model.ChangeComposerDraft "Later")
  in
  let dismissed = Model.update drafted Model.DismissComposer in
  check_eq ~msg:"the persisted draft is restored through a typed host update"
    restored.composer_draft "稍后处理\nsecond line";
  check ~msg:"expanding requests native focus on the mounted composer field"
    expanded.composer_autofocus;
  check ~msg:"typing consumes the edge-triggered autofocus request"
    (not drafted.composer_autofocus);
  check_eq ~msg:"draft persistence crosses one coalescible platform boundary"
    drafted.pending_effects
    [ Model.PersistComposerDraftEffect (1, "Later") ];
  check ~msg:"dismissal releases composer focus"
    (not dismissed.composer_autofocus);
  check_eq ~msg:"dismissal keeps the persisted capture text"
    dismissed.composer_draft "Later"

let composer_refocus_always_emits_an_autofocus_edge () =
  let expanded =
    Model.update (Model.initial ()) Model.ExpandComposer
  in
  (* the armed flag reads true but the host field may be unfocused; every
     FocusComposer must still flip the prop so the edge reaches the host *)
  let first = Model.update expanded Model.FocusComposer in
  let second = Model.update first Model.FocusComposer in
  check ~msg:"expanding arms the autofocus edge" expanded.composer_autofocus;
  check ~msg:"a refocus request while armed flips the flag"
    (not first.composer_autofocus);
  check ~msg:"the next refocus request flips it back" second.composer_autofocus

let composer_renders_autofocus_and_native_outside_dismissal () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.ExpandComposer;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let navigation = extension_node application "native-navigation-stack" in
  let field =
    descendant_with_extension renderer application root "composer-input"
  in
  let dismissal_enabled =
    extension_property application navigation "composer-dismissal-enabled"
  in
  check_eq ~msg:"the expanded field receives the native autofocus edge"
    (extension_property application field "autofocus") (Some (Lui_protocol.BoolValue true));
  check_eq ~msg:"expanded capture enables the native dismissal layer"
    dismissal_enabled (Some (Lui_protocol.BoolValue true));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-navigation-stack",
         "dismiss-composer",
         Lui_protocol.String_map.empty ));
  flush application;
  check ~msg:"the native outside tap collapses the composer"
    (not (App.model application).composer_expanded)

let composer_focus_targets_do_not_wrap_native_menu_controls () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.ExpandComposer;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let composer = descendant_with_identifier renderer root "surface.composer.root" in
  let rec ancestors target current =
    if current = target then Some []
    else
      List.find_map (fun child ->
        Option.map (fun path -> current :: path) (ancestors target child))
        (children renderer current) in
  let path_check label control =
    let path = Option.get (ancestors control composer) in
    check ~msg:(label ^ " must not inherit a competing composer tap gesture")
      (List.for_all (fun ancestor ->
        not (property_bool renderer ancestor Lui_protocol.PressEnabled)) path) in
  List.iter (fun identifier -> path_check identifier (descendant_with_identifier renderer composer identifier))
    ["button.attachment"; "button.task-status"; "button.send"];
  path_check "field.composer" (descendant_with_extension renderer application composer "composer-input");
  send application (Model.ChangeComposerDraft "Keep my draft");
  flush application;
  let before = (App.model application).composer_autofocus in
  let focus = descendant_with_identifier renderer composer "spacer.composer.controls" in
  dispatch application (Lui_protocol.Press focus);
  flush application;
  check ~msg:"tapping unused composer space still refocuses its text field"
    ((App.model application).composer_autofocus <> before);
  check_eq ~msg:"refocusing preserves the draft"
    (App.model application).composer_draft "Keep my draft"

let kotlin_composer_preserves_the_capture_contract () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "work";
         graph_name = Some "Work";
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let chrome = List.nth (children renderer navigation) 1 in
  let placement =
    descendant_with_identifier renderer chrome "row.bottom.capture"
  in
  check_eq ~msg:"the Android capture row fills its dock slot like iOS"
    (property_float renderer placement Lui_protocol.GrowValue) 1.0;
  let expand = descendant_with_identifier renderer placement "button.composer.expand" in
  dispatch application (Lui_protocol.Press expand);
  flush application;
  let expanded_composer =
    descendant_with_identifier renderer chrome "surface.composer.root"
  in
  let expanded = List.nth (children renderer expanded_composer) 0 in
  let send_button =
    descendant_with_identifier renderer expanded "button.send"
  in
  check ~msg:"an empty Android draft disables Send"
    (not (property_bool renderer send_button Lui_protocol.Enabled));
  let field = descendant_with_identifier renderer expanded "field.composer" in
  dispatch application (Lui_protocol.TextChanged (field, "  中文 📝\nCapture  "));
  flush application;
  send application Model.DismissComposer;
  flush application;
  check_eq ~msg:"outside dismissal retains the untrimmed Android draft"
    (App.model application).composer_draft "  中文 📝\nCapture  ";
  send application Model.ExpandComposer;
  flush application;
  let chrome = List.nth (children renderer navigation) 1 in
  let field = descendant_with_identifier renderer chrome "field.composer" in
  let send_button = descendant_with_identifier renderer chrome "button.send" in
  check_eq ~msg:"reopening restores multiline Unicode text"
    (property_string renderer field Lui_protocol.TextValue) "  中文 📝\nCapture  ";
  check ~msg:"a restored draft enables Android Send"
    (property_bool renderer send_button Lui_protocol.Enabled);
  let reference = descendant_with_identifier renderer chrome "button.composer.pageReference" in
  dispatch application (Lui_protocol.Press reference);
  flush application;
  check_eq ~msg:"opening the reference search preserves the Capture draft"
    (App.model application).composer_draft "  中文 📝\nCapture  ";
  send application (Model.SearchComposerReference "Project");
  flush application;
  check ~msg:"Capture searches for nodes with the existing reference lookup"
    (List.exists (function Model.LoadComposerReferencesEffect (_, "Project") -> true
       | _ -> false) (App.model application).pending_effects);
  send application (Model.ChooseComposerReference "project");
  flush application;
  dispatch application (Lui_protocol.Press send_button);
  flush application;
  check_eq ~msg:"Android Send clears the model-owned draft"
    (App.model application).composer_draft "";
  check ~msg:"Android Send publishes the same trimmed capture as iOS"
    (List.exists (function Model.SendCaptureEffect (_, "中文 📝\nCapture  [[project]]") -> true
       | _ -> false) (App.model application).pending_effects);
  check ~msg:"Android Send keeps capture expanded"
    (App.model application).composer_expanded;
  send application (Model.ChangeComposerDraft "```ocaml\nlet n = 1\n``` ");
  send application Model.OpenComposerReference;
  send application (Model.ChooseComposerReference "project");
  check_eq ~msg:"appending a reference preserves the closing code fence"
    (App.model application).composer_draft "```ocaml\nlet n = 1\n``` \n[[project]]"

let home_task_reminder_opens_the_existing_sheet () =
  let home = { (Model.initial ()) with selected_graph_id = Some "work";
    destination = Model.JournalsDestination } in
  let editor = (Model.update home (Model.OpenBlockTaskDate ("task-a", "reminder"))).task_date_editor in
  check_eq (Option.map (fun (editor : Model.task_date_editor) -> editor.task_date_field) editor) (Some "reminder");
  check_eq (Option.map (fun (editor : Model.task_date_editor) -> editor.task_date_targets) editor) (Some ["task-a"])

let ios_composer_reference_button_completes_in_place () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.ApplyCoreSnapshot
    {(empty_core_projection ()) with selected_graph_id = Some "work"; graph_name = Some "Work"});
  send application Model.ExpandComposer;
  send application (Model.ChangeComposerDraft "🙂 before after");
  flush application;
  let control = extension_node application "composer-reference-button" in
  let draft = "🙂 before [[]]after" in
  let caret = Outliner_state.utf16_length "🙂 before [[" in
  dispatch application (Lui_protocol.ExtensionEvent (control, "composer-reference-button", "insert",
    Lui_protocol.String_map.of_list ["text", Lui_protocol.StringValue draft;
      "caret-utf16-offset", Lui_protocol.IntValue caret]));
  flush application;
  check_eq (App.model application).composer_draft draft;
  check_eq (App.model application).composer_reference_caret (Some caret);
  check_eq (App.model application).composer_reference_query (Some "");
  send application (Model.ChangeComposerDraft draft);
  check_eq ~msg:"A duplicate native draft echo keeps the inserted caret"
    (App.model application).composer_reference_caret (Some caret);
  send application (Model.ChangeComposerDraft "🙂 before [[Pro]]after");
  check_eq (App.model application).composer_reference_query (Some "Pro");
  send application (Model.ChooseComposerReference "project");
  check_eq (App.model application).composer_draft "🙂 before [[project]]after";
  let completion = Outliner_state.utf16_length "🙂 before [[project]]" in
  check_eq (App.model application).composer_completion_caret (Some completion);
  flush application;
  let editor = extension_node application "composer-input" in
  check_eq (extension_property application editor "caret") (Some (Lui_protocol.IntValue completion))

let kotlin_sidebar_uses_compact_material_drawer_metrics () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "work";
         graph_name = Some "Work";
       });
  send application Model.OpenSidebar;
  flush application;
  let renderer = Lui_app.runtime application in
  let drawer = application_shell_root renderer application in
  let sidebar =
    descendant_with_identifier renderer drawer "sidebar.navigation"
  in
  let viewport = extension_node application "sidebar-scroll" in
  let content = descendant_with_identifier renderer sidebar "sidebar.content" in
  let top_spacer = List.hd (children renderer content) in
  check_eq ~msg:"Android places the sidebar destinations and page sections in one viewport"
    (children renderer viewport) [content];
  check_eq ~msg:"the Android drawer leaves meaningful content visible"
    (property_int renderer drawer Lui_protocol.WidthValue)
    320;
  check_eq ~msg:"SafeArea already owns Android system-bar spacing"
    (property_int renderer top_spacer Lui_protocol.HeightValue)
    8

let composer_camera_preserves_draft () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.ChangeComposerDraft "Unsent note");
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let capture = descendant_with_identifier renderer root "button.composer.expand" in
  dispatch application (Lui_protocol.Press capture);
  flush application;
  let camera = descendant_with_identifier renderer root "button.attachment.camera" in
  check ~msg:"the expanded Capture attachment menu exposes Camera" (camera <> -1);
  let before = App.model application in
  dispatch application (Lui_protocol.Press camera);
  flush application;
  let current = App.model application in
  check_eq current.pending_effects
    (before.pending_effects @ [Model.PresentAttachmentEffect (before.next_effect_id, "camera")]);
  check_eq current.composer_draft "Unsent note"

let ios_navigation_capture_controls_preserve_drafts_and_actions () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.ChangeComposerDraft "Unsent side capture");
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let controls () = List.hd (List.rev (children renderer navigation)) in
  let retained = controls () in
  check_eq ~msg:"the native host receives a stable final capture container"
    (property_string renderer retained Lui_protocol.AccessibilityIdentifier)
    "navigation.capture-controls";
  let camera = descendant_with_identifier renderer retained "button.navigation.camera" in
  let audio = descendant_with_identifier renderer retained "button.navigation.audio" in
  let capture = descendant_with_identifier renderer retained "button.navigation.capture" in
  let search = descendant_with_identifier renderer retained "button.navigation.search" in
  check_eq ~msg:"side actions follow photo, recording, search, capture order"
    (children renderer retained) [camera; audio; search; capture];
  let before = App.model application in
  dispatch application (Lui_protocol.Press camera);
  flush application;
  check_eq ~msg:"the navigation camera uses the existing direct attachment flow"
    (App.model application).pending_effects
    (before.pending_effects
     @ [Model.PresentAttachmentEffect (before.next_effect_id, "camera")]);
  check ~msg:"opening the camera leaves the text composer collapsed"
    (not (App.model application).composer_expanded);
  let before_audio = App.model application in
  dispatch application (Lui_protocol.Press audio);
  flush application;
  check_eq ~msg:"recording uses the existing native recorder without expanding the composer"
    (App.model application).pending_effects
    (before_audio.pending_effects
     @ [Model.PresentAttachmentEffect (before_audio.next_effect_id, "audio")]);
  check ~msg:"recording leaves the capture draft collapsed and intact"
    (not (App.model application).composer_expanded
     && (App.model application).composer_draft = "Unsent side capture");
  dispatch application (Lui_protocol.Press capture);
  flush application;
  check ~msg:"the navigation capture action opens and focuses the text composer"
    ((App.model application).composer_expanded && (App.model application).composer_autofocus);
  check_eq ~msg:"expansion retains the native capture container" (controls ()) retained;
  check_eq ~msg:"switching from the side control preserves the unsent draft"
    (App.model application).composer_draft "Unsent side capture";
  send application Model.DismissComposer;
  dispatch application (Lui_protocol.Press search);
  flush application;
  check ~msg:"the navigation search action opens the existing search presentation"
    (App.model application).search_open;
  check_eq ~msg:"search retains the same native capture controls" (controls ()) retained;
  check_eq ~msg:"search preserves the unsent capture draft"
    (App.model application).composer_draft "Unsent side capture"

let composer_attachment_selection_is_owned_by_lg () =
  let opened =
    Model.update (Model.initial ()) Model.OpenAttachmentPicker
  in
  let selected = Model.update opened (Model.ChooseAttachment "photos") in
  check ~msg:"the composer attachment menu is model-owned"
    opened.attachment_picker_open;
  check ~msg:"choosing an attachment closes the menu"
    (not selected.attachment_picker_open);
  check_eq ~msg:"the chosen system service crosses one typed boundary"
    selected.pending_effects
    [ Model.PresentAttachmentEffect (1, "photos") ];
  check_eq ~msg:"the native bridge preserves the attachment service kind"
    (Native_bridge.encode_effect
       (Model.PresentAttachmentEffect (7, "files")))
    "{\"id\":7,\"kind\":\"present-attachment\",\"text\":\"files\"}"

let composer_attachment_picker_owns_each_presented_action () =
  let check_surface (expanded, trigger_identifier) service =
    let application = App.create (ios_backend ()) in
    start application;
    send application (Model.SelectGraph "Work");
    if expanded then send application Model.ExpandComposer;
    flush application;
    let renderer = Lui_app.runtime application in
    let root = Lui_app.root_node application in
    let identifier = "button.attachment." ^ service in
    let trigger = descendant_with_identifier renderer root trigger_identifier in
    check_eq ~msg:"the attachment trigger displays the plus icon"
      (property_string renderer trigger Lui_protocol.InlineIconName) "app:composer-add";
    let menu = descendant_with_node_kind renderer trigger Lui_protocol.ContextMenu in
    check ~msg:"the attachment button owns a system menu before the tap"
      (menu <> -1);
    let action = descendant_with_identifier renderer trigger identifier in
    check ~msg:"the system menu exposes each attachment service" (action <> -1);
    dispatch application (Lui_protocol.Press action);
    flush application;
    check ~msg:"system menu actions do not open a model-owned popup"
      (not (App.model application).attachment_picker_open);
    check_eq ~msg:"the attachment menu preserves composer expansion"
      (App.model application).composer_expanded expanded;
    check_eq ~msg:"the selected service reaches native presentation exactly once"
      (App.model application).pending_effects
      [Model.PresentAttachmentEffect (1, service)] in
  List.iter (fun surface -> List.iter (check_surface surface) ["files"; "camera"; "photos"; "audio"])
    [true, "button.attachment"]

let composer_attachment_menu_preserves_main_actions () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.ExpandComposer;
  send application Model.OpenAttachmentPicker;
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let files =
    descendant_with_identifier renderer navigation "button.attachment.files"
  in
  let camera =
    descendant_with_identifier renderer navigation "button.attachment.camera"
  in
  let photos =
    descendant_with_identifier renderer navigation "button.attachment.photos"
  in
  let audio =
    descendant_with_identifier renderer navigation "button.attachment.audio"
  in
  List.iter
    (fun action ->
       check_eq ~msg:"attachment actions are native menu items"
         (node renderer action) (Some Lui_protocol.MenuItem))
    [ files; camera; photos; audio ];
  check_eq ~msg:"main uses the singular File action"
    (property_string renderer files Lui_protocol.TextValue)
    "File";
  check_eq ~msg:"main uses the singular Photo action"
    (property_string renderer photos Lui_protocol.TextValue)
    "Photo";
  check_eq ~msg:"File keeps main's menu icon"
    (property_string renderer files Lui_protocol.InlineIconName)
    "app:toolbar-attachment";
  check_eq ~msg:"Camera keeps main's menu icon"
    (property_string renderer camera Lui_protocol.InlineIconName)
    "app:toolbar-camera";
  check_eq ~msg:"Photo keeps main's menu icon"
    (property_string renderer photos Lui_protocol.InlineIconName)
    "app:composer-photo";
  check_eq ~msg:"Audio recording keeps main's menu icon"
    (property_string renderer audio Lui_protocol.InlineIconName)
    "app:toolbar-audio";
  check ~msg:"the attachment menu includes files" (files <> -1);
  check ~msg:"the attachment menu includes camera" (camera <> -1);
  check ~msg:"the attachment menu includes photos" (photos <> -1);
  check ~msg:"the attachment menu includes audio recording" (audio <> -1)

let composer_task_status_selection_and_send_are_owned_by_lg () =
  let todo =
    task_status "todo" (Some "logseq.property/status.todo") "Todo"
      (Some "tabler-icon") (Some "Todo") None
  in
  let projected =
    Model.update (Model.initial ())
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           task_statuses = [ todo ];
         })
  in
  let opened = Model.update projected Model.OpenTaskStatusPicker in
  let selected = Model.update opened (Model.ChooseTaskStatus "todo") in
  let drafted =
    Model.update selected (Model.ChangeComposerDraft " Follow up ")
  in
  let sent = Model.update drafted Model.SendComposer in
  let cleared = Model.update selected Model.ClearTaskStatus in
  check_eq ~msg:"core task statuses enter LG state before fallbacks"
    (List.nth projected.task_statuses 0) todo;
  check ~msg:"the task status menu is model-owned"
    opened.task_status_picker_open;
  check_eq ~msg:"the chosen status remains selected for subsequent captures"
    selected.selected_task_status (Some todo);
  check ~msg:"choosing a status closes the menu"
    (not selected.task_status_picker_open);
  check_eq ~msg:"task capture preserves its full semantic status"
    sent.pending_effects
    [
      Model.PersistComposerDraftEffect (2, "");
      Model.SendTaskEffect (3, "Follow up", todo);
    ];
  check_eq ~msg:"sending a task preserves the selected status like main"
    sent.selected_task_status (Some todo);
  check_eq ~msg:"the status can be cleared without changing the draft"
    cleared.selected_task_status None

let composer_task_status_button_toggles_todo () =
  let application = App.create (ios_backend ()) in
  let todo =
    task_status "todo" (Some "logseq.property/status.todo") "Todo"
      (Some "tabler-icon") (Some "Todo") None
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "test-graph";
         task_statuses = [ todo ];
       });
  send application Model.ExpandComposer;
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let button =
    descendant_with_identifier renderer navigation "button.task-status"
  in
  check ~msg:"the task status button is present" (button <> -1);
  dispatch application (Lui_protocol.Press button);
  flush application;
  check_eq ~msg:"pressing the task button selects TODO"
    (App.model application).selected_task_status (Some todo);
  let scheduled =
    descendant_with_identifier renderer navigation "button.composer.scheduled"
  in
  check ~msg:"selecting TODO reveals the scheduled button" (scheduled <> -1);
  check ~msg:"the task button exposes its selected state"
    (property_bool renderer button Lui_protocol.Selected);
  List.iter (fun id ->
    let control = descendant_with_identifier renderer navigation id in
    check_eq ~msg:"Task mode highlights all task controls"
      (property_string renderer control Lui_protocol.ForegroundValue) "link")
    ["button.task-status"; "button.composer.scheduled"; "button.composer.deadline"];
  dispatch application (Lui_protocol.Press button);
  flush application;
  check_eq ~msg:"pressing the selected task button clears the status"
    (App.model application).selected_task_status None;
  check_eq ~msg:"clearing TODO hides the scheduled button"
    (descendant_with_identifier renderer navigation "button.composer.scheduled")
    (-1);
  check ~msg:"the task button exposes its cleared state"
    (not (property_bool renderer button Lui_protocol.Selected))

let task_capture_has_a_stable_native_effect_payload () =
  let todo =
    task_status "todo" (Some "logseq.property/status.todo") "Todo"
      (Some "tabler-icon") (Some "Todo") None
  in
  check_eq ~msg:"the native task payload preserves semantic status metadata"
    (Native_bridge.encode_effect
       (Model.SendTaskEffect (8, "Follow up", todo)))
    "{\"id\":8,\"kind\":\"send-task\",\"text\":\"Follow up\",\"metadata\":\"{\\\"uuid\\\":\\\"todo\\\",\\\"ident\\\":\\\"logseq.property/status.todo\\\",\\\"title\\\":\\\"Todo\\\",\\\"iconType\\\":\\\"tabler-icon\\\",\\\"iconId\\\":\\\"Todo\\\",\\\"iconColor\\\":null}\"}"

let task_status_choices_respect_configured_catalog_and_unloaded_fallback () =
  let custom =
    task_status "waiting" (Some "user.status/waiting") "Waiting"
      (Some "tabler-icon") (Some "clock") None
  in
  let projected =
    Model.update (Model.initial ())
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           task_statuses = [ custom ];
         })
  in
  check_eq
    ~msg:"the composer offers main's built-in choices before remote refresh"
    (List.map
       (fun (status : Model.task_status) -> status.Model.title)
       (Model.built_in_task_statuses ()))
    [ "Backlog"; "Todo"; "Doing"; "In Review"; "Done"; "Canceled" ];
  check_eq ~msg:"graph-specific statuses remain first"
    (List.nth projected.task_statuses 0) custom;
  check_eq ~msg:"configured choices are not supplemented with unconfigured built-in statuses"
    projected.task_statuses [custom];
  let unloaded = Model.update projected
    (Model.ApplyCoreSnapshot (empty_core_projection ())) in
  check_eq ~msg:"unconfigured sessions retain the built-in fallback"
    unloaded.task_statuses (Model.built_in_task_statuses ())

let native_bridge_renders_restored_authentication_in_the_first_patch () =
  let patch = Native_bridge.initialize 3 1 1 in
  check ~msg:"signed-out initialization renders authentication immediately"
    (contains "screen.authentication" patch);
  check ~msg:"signed-out initialization never constructs the journals tree"
    (not (contains "pane.journals" patch));
  check ~msg:"signed-out initialization excludes main navigation controls"
    (not (contains "button.search" patch))

let native_bridge_selects_the_kotlin_host_profile () =
  check ~msg:"Kotlin Android uses the retained Kotlin backend profile"
    (Native_bridge.host_kind 4 = Lui_protocol.KotlinHost);
  check ~msg:"Apple hosts keep the SwiftUI profile"
    (Native_bridge.host_kind 2 = Lui_protocol.SwiftUIHost);
  let patch = Native_bridge.initialize 3 4 1 in
  check ~msg:"Kotlin renders the shared authentication screen"
    (contains "screen.authentication" patch);
  check ~msg:"Kotlin does not receive SwiftUI-only viewport properties"
    (not (contains "container-relative-frame" patch));
  let patch = Native_bridge.initialize 3 4 3 in
  check ~msg:"signed-in Kotlin renders the Material graph picker controls"
    (contains "menu-trigger" patch);
  check
    ~msg:"signed-in Kotlin excludes every SwiftUI-only viewport property"
    (not (contains "container-relative-frame" patch));
  check ~msg:"signed-in Kotlin excludes unsupported list-item icon placement"
    (not (contains "icon-placement" patch));
  check ~msg:"signed-in Kotlin excludes unsupported list-item heading roles"
    (not (contains "navigation-heading" patch));
  check ~msg:"signed-in Kotlin excludes unsupported list-item navigation roles"
    (not (contains "\"navigation\"" patch));
  let patch =
    Native_bridge.flush_action
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           graph_name = Some "Work";
           selected_graph_id = Some "graph-a";
           graphs = [ graph "graph-a" "Work" false true ];
         })
  in
  check
    ~msg:"graph restoration excludes unsupported list-item icon placement"
    (not (contains "icon-placement" patch));
  check
    ~msg:"graph restoration excludes unsupported list-item heading roles"
    (not (contains "navigation-heading" patch));
  check
    ~msg:"graph restoration excludes unsupported list-item navigation roles"
    (not (contains "\"navigation\"" patch));
  ignore (Native_bridge.dispose ())

let kotlin_search_presentation_owns_an_opaque_background () =
  ignore (Native_bridge.initialize 3 4 3);
  ignore
    (Native_bridge.flush_action
       (Model.ApplyCoreSnapshot
          {
            (empty_core_projection ()) with
            graph_name = Some "Work";
            selected_graph_id = Some "graph-a";
            graphs = [ graph "graph-a" "Work" false true ];
          }));
  let patch = Native_bridge.flush_action Model.OpenSearch in
  check ~msg:"opening Kotlin search mounts the search screen"
    (contains "screen.search" patch);
  check ~msg:"Kotlin search covers the retained journal surface"
    (contains "\"property\":\"background\",\"value\":\"background\"" patch);
  ignore (Native_bridge.dispose ());
  ignore (Native_bridge.initialize 2 2 3);
  ignore
    (Native_bridge.flush_action
       (Model.ApplyCoreSnapshot
          {
            (empty_core_projection ()) with
            graph_name = Some "Work";
            selected_graph_id = Some "graph-a";
            graphs = [ graph "graph-a" "Work" false true ];
          }));
  let patch = Native_bridge.flush_action Model.OpenSearch in
  check ~msg:"the Kotlin-only backdrop does not alter SwiftUI search"
    (not
       (contains "\"property\":\"background\",\"value\":\"background\""
          patch));
  ignore (Native_bridge.dispose ())

let kotlin_node_route_owns_an_opaque_background () =
  let route = node_projection "node-a" "page-a" "Project" [] [] in
  ignore (Native_bridge.initialize 3 4 3);
  ignore (Native_bridge.flush_action (Model.RequestAppNode "node-a"));
  let patch =
    Native_bridge.flush_action
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           graph_name = Some "Work";
           selected_graph_id = Some "graph-a";
           node_routes = [ route ];
         })
  in
  check ~msg:"opening a Kotlin node mounts the node screen"
    (contains "screen.node" patch);
  check ~msg:"Kotlin node routes cover the retained journal surface"
    (contains "\"property\":\"background\",\"value\":\"background\"" patch);
  ignore (Native_bridge.dispose ());
  ignore (Native_bridge.initialize 2 2 3);
  ignore (Native_bridge.flush_action (Model.RequestAppNode "node-a"));
  let patch =
    Native_bridge.flush_action
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           graph_name = Some "Work";
           selected_graph_id = Some "graph-a";
           node_routes = [ route ];
         })
  in
  check
    ~msg:"the Kotlin-only node backdrop does not alter SwiftUI navigation"
    (not
       (contains "\"property\":\"background\",\"value\":\"background\""
          patch));
  ignore (Native_bridge.dispose ())

let native_bridge_drains_and_resolves_typed_effects_once () =
  ignore (Native_bridge.initialize 2 2 0);
  let application = Native_bridge.app () in
  send application Model.ExpandComposer;
  send application
    (Model.ChangeComposerDraft "Project \"alpha\"\nNext");
  send application Model.SendComposer;
  flush application;
  let persist_dispatch = Native_bridge.take_effect () in
  let capture_dispatch = Native_bridge.take_effect () in
  check ~msg:"the bridge clears persisted text before capture"
    (contains
       "\"effect\":{\"id\":2,\"kind\":\"persist-composer-draft\",\"text\":\"\"}"
       persist_dispatch);
  check ~msg:"the bridge emits escaped capture JSON for the host executor"
    (contains
       "\"effect\":{\"id\":3,\"kind\":\"send-capture\",\"text\":\"Project \
        \\\"alpha\\\"\\nNext\"}"
       capture_dispatch);
  check ~msg:"each dispatch explicitly carries its dequeue patch"
    (contains "\"patch\":" persist_dispatch
    && contains "\"patch\":" capture_dispatch);
  check_eq ~msg:"an effect is never dispatched to the host twice"
    (Native_bridge.take_effect ()) "";
  check_eq ~msg:"dequeued effects remain tracked until resolution"
    (App.model application).in_flight_effects
    [
      Model.PersistComposerDraftEffect (2, "");
      Model.SendCaptureEffect (3, "Project \"alpha\"\nNext");
    ];
  ignore (Native_bridge.resolve_effect 2 true "");
  ignore (Native_bridge.resolve_effect 3 false "Network unavailable");
  check_eq ~msg:"resolution retires the matching in-flight effect"
    (App.model application).in_flight_effects [];
  check_eq ~msg:"effect failures return to LG-owned application state"
    (App.model application).effect_error (Some "Network unavailable");
  ignore (Native_bridge.dispose ())

let successful_effect_resolution_preserves_the_core_response_for_projection
    () =
  let drafted =
    Model.update (Model.initial ())
      (Model.ChangeComposerDraft "Project note")
  in
  let queued = Model.update drafted Model.SendComposer in
  let dequeued = Model.update queued (Model.DequeueEffect 3) in
  let resolved =
    Model.update dequeued
      (Model.ResolveEffect (3, true, "{\"ok\":true}"))
  in
  check_eq ~msg:"success retires the in-flight effect"
    resolved.in_flight_effects [];
  check_eq ~msg:"success clears the visible effect failure"
    resolved.effect_error None;
  check_eq
    ~msg:"the LG projection boundary receives the core response"
    resolved.last_core_response (Some "{\"ok\":true}")

let app_navigation_matches_the_main_branch_path_contract () =
  let initial = Model.initial () in
  let first_request =
    Model.update initial (Model.RequestAppNode "page-a")
  in
  let duplicate_request =
    Model.update first_request (Model.RequestAppNode "page-a")
  in
  let nested_request =
    Model.update duplicate_request (Model.RequestAppNode "page-b")
  in
  check_eq ~msg:"the first node request pushes one route"
    first_request.app_navigation_path
    [ Model.NodeRoute "page-a" ];
  check_eq ~msg:"a consecutive duplicate route is not pushed"
    duplicate_request.app_navigation_path
    first_request.app_navigation_path;
  check_eq ~msg:"a distinct nested route is appended"
    nested_request.app_navigation_path
    [ Model.NodeRoute "page-a"; Model.NodeRoute "page-b" ];
  check_eq ~msg:"a resolved route remains presented"
    (Model.update nested_request (Model.ResolveAppNode ("page-b", true)))
      .app_navigation_path
    nested_request.app_navigation_path;
  check_eq ~msg:"an unresolved route is removed"
    (Model.update nested_request (Model.ResolveAppNode ("page-b", false)))
      .app_navigation_path
    [ Model.NodeRoute "page-a" ];
  check_eq ~msg:"the back action removes exactly one route"
    (Model.update nested_request (Model.BackAppNavigation 1))
      .app_navigation_path
    [ Model.NodeRoute "page-a" ]

let native_header_title_follows_the_active_destination () =
  let initial = Model.initial () in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let route = node_projection "node-a" "page-a" "Nested" [] [] in
  let routed =
    {
      initial with
      Model.node_routes = [ route ];
      app_navigation_path = [ Model.NodeRoute "node-a" ];
    }
  in
  check_eq ~msg:"journals do not repeat their destination name in the header"
    (View_base.main_title initial) "";
  check_eq ~msg:"selected pages use their projected title"
    (View_base.main_title
       { initial with Model.selected_page = Some page })
    "Project";
  check_eq ~msg:"native routes use their projected title"
    (View_base.main_title routed) "Nested";
  check_eq ~msg:"flashcards use their destination title"
    (View_base.main_title
       { initial with Model.destination = Model.FlashcardsDestination })
    "Flashcards";
  check_eq ~msg:"graphs use their destination title"
    (View_base.main_title
       { initial with Model.destination = Model.GraphsDestination })
    "Graphs"

let recovered_snapshot_prunes_deleted_navigation_routes () =
  let project = node_projection "project" "project" "Project" [] [] in
  let drafts = node_projection "drafts" "drafts" "Drafts" [] [] in
  let result = { (node_projection "result" "result" "Result" [] []) with
    Model.node_scroll_target = Some "search-hit" } in
  let opened = { (Model.initial ()) with
    Model.selected_graph_id = Some "graph";
    node_routes = [project; drafts; result];
    app_navigation_path = [Model.NodeRoute "project"; Model.NodeRoute "drafts"];
    app_navigation_previews = [project; drafts];
    search_navigation_path = [Model.NodeRoute "search-hit"; Model.NodeRoute "pending"] } in
  let projection = { (empty_core_projection ()) with
    selected_graph_id = Some "graph"; node_routes = [project] } in
  let ordinary = Model.update opened (Model.ApplyCoreSnapshot projection) in
  check_eq ordinary.app_navigation_path opened.app_navigation_path;
  let recovered = Model.update opened (Model.ApplyCoreSnapshot
    { projection with is_graph_snapshot_recovery = true }) in
  check_eq recovered.app_navigation_path [Model.NodeRoute "project"];
  check_eq recovered.app_navigation_previews [project];
  check_eq recovered.search_navigation_path [Model.NodeRoute "pending"];
  let backed = Model.update recovered (Model.BackAppNavigation 1) in
  check_eq backed.app_navigation_path [];
  check_eq backed.pending_effects [Model.CloseAppNodeEffect (1, "project")];
  let reopened = Model.update backed (Model.RequestAppNode "project") in
  check_eq reopened.app_navigation_path [Model.NodeRoute "project"];
  check_eq reopened.pending_effects [Model.CloseAppNodeEffect (1, "project");
    Model.OpenAppNodeEffect (2, "project")]

let recovered_snapshot_keeps_a_zoomed_search_result () =
  let page = { (node_projection "page" "page" "Page" [] []) with
    Model.node_scroll_target = Some "block" } in
  let block = node_projection "block" "page" "Block" [] [] in
  let opened = { (Model.initial ()) with
    Model.selected_graph_id = Some "graph";
    node_routes = [page; block];
    search_navigation_path = [Model.NodeRoute "page"; Model.NodeRoute "block"] } in
  let recovered = Model.update opened (Model.ApplyCoreSnapshot {
    (empty_core_projection ()) with
    selected_graph_id = Some "graph"; node_routes = [page; block];
    is_graph_snapshot_recovery = true }) in
  check_eq recovered.search_navigation_path opened.search_navigation_path;
  let breadcrumb = Model.update recovered (Model.RequestSearchNode "page") in
  check_eq breadcrumb.search_navigation_path
    [Model.NodeRoute "page"; Model.NodeRoute "block"; Model.NodeRoute "page"];
  check_eq breadcrumb.pending_effects [Model.OpenSearchNodeEffect (1, "page")]

let recovered_snapshot_prunes_search_beneath_an_app_link () =
  let drafts = node_projection "drafts" "drafts" "Drafts" [] [] in
  let link = node_projection "link" "link" "Linked page" [] [] in
  let opened = { (Model.initial ()) with
    Model.selected_graph_id = Some "graph"; search_open = true;
    node_routes = [drafts; link];
    app_navigation_path = [Model.NodeRoute "link"];
    search_navigation_path = [Model.NodeRoute "drafts"] } in
  let recovered = Model.update opened (Model.ApplyCoreSnapshot {
    (empty_core_projection ()) with
    selected_graph_id = Some "graph"; node_routes = [link];
    is_graph_snapshot_recovery = true }) in
  check_eq recovered.search_navigation_path [];
  let closed = Model.update recovered Model.CloseSearch in
  check_eq closed.app_navigation_path [Model.NodeRoute "link"];
  check_eq closed.pending_effects []

let native_header_title_follows_the_optimistic_navigation_path () =
  let initial = Model.initial () in
  let route_a = node_projection "node-a" "page-a" "Project" [] [] in
  let route_b = node_projection "node-b" "page-b" "Nested" [] [] in
  let prepared =
    { initial with Model.app_navigation_previews = [ route_a; route_b ] }
  in
  let requested_a =
    Model.update prepared (Model.RequestAppNode "node-a")
  in
  let opened_a =
    { requested_a with Model.node_routes = [ route_a ] }
  in
  let requested_b =
    Model.update opened_a (Model.RequestAppNode "node-b")
  in
  let opened_b =
    { requested_b with Model.node_routes = [ route_a; route_b ] }
  in
  let returned_a =
    Model.update opened_b (Model.BackAppNavigation 1)
  in
  let returned_root =
    Model.update returned_a (Model.BackAppNavigation 1)
  in
  check_eq ~msg:"push uses the preview title before open-node resolves"
    (View_base.main_title requested_a) "Project";
  check_eq ~msg:"push exposes destination actions with the optimistic route"
    (View_base.active_page_actions_visible_ requested_a) true;
  check_eq ~msg:"a nested push immediately uses its requested route title"
    (View_base.main_title requested_b) "Nested";
  check_eq
    ~msg:"one native pop immediately restores the preceding route title"
    (View_base.main_title returned_a) "Project";
  check_eq ~msg:"one native pop keeps the preceding destination actions"
    (View_base.active_page_actions_visible_ returned_a) true;
  check_eq ~msg:"returning to root does not wait for close-node projections"
    (View_base.main_title returned_root) "";
  check_eq ~msg:"returning to root immediately restores settings actions"
    (View_base.active_page_actions_visible_ returned_root) false

let native_back_count_is_reduced_as_one_navigation_transition () =
  let requested_a =
    Model.update (Model.initial ()) (Model.RequestAppNode "page-a")
  in
  let requested_b =
    Model.update requested_a (Model.RequestAppNode "page-b")
  in
  let returned =
    Model.update requested_b (Model.BackAppNavigation 2)
  in
  check_eq ~msg:"one native callback removes its complete returned path"
    returned.app_navigation_path [];
  check_eq
    ~msg:"the one transition retains top-to-root core close ordering"
    returned.pending_effects
    [
      Model.OpenAppNodeEffect (1, "page-a");
      Model.OpenAppNodeEffect (2, "page-b");
      Model.CloseAppNodeEffect (3, "page-b");
      Model.CloseAppNodeEffect (4, "page-a");
    ]

let navigation_requests_and_back_cross_the_core_effect_boundary () =
  let requested =
    Model.update (Model.initial ()) (Model.RequestSearchNode "node-a")
  in
  let returned = Model.update requested (Model.BackSearchNavigation 1) in
  check_eq ~msg:"search navigation remains optimistic"
    requested.search_navigation_path
    [ Model.NodeRoute "node-a" ];
  check_eq ~msg:"opening a search node calls the core"
    requested.pending_effects
    [ Model.OpenSearchNodeEffect (1, "node-a") ];
  check_eq ~msg:"back pops the visible search route"
    returned.search_navigation_path [];
  check_eq ~msg:"back closes the matching core projection"
    returned.pending_effects
    [
      Model.OpenSearchNodeEffect (1, "node-a");
      Model.CloseSearchNodeEffect (2, "node-a");
    ]

let native_search_back_and_dismiss_own_the_full_screen_search_path () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.RequestAppNode "app-node");
  send application (Model.RequestSearchNode "search-node");
  flush application;
  let navigation = extension_node application "native-search-presentation" in
  check_eq ~msg:"native search owns a stable navigation title"
    (extension_property application navigation "title")
    (Some (Lui_protocol.StringValue "Search"));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-search-presentation",
         "back",
         Lui_protocol.String_map.singleton "count"
           (Lui_protocol.IntValue 1) ));
  flush application;
  check_eq ~msg:"native back leaves the underlying app route intact"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "app-node" ];
  check_eq ~msg:"native back first pops the full-screen search route"
    (App.model application).search_navigation_path [];
  check_eq ~msg:"native search back closes the matching core projection"
    (App.model application).pending_effects
    [
      Model.OpenAppNodeEffect (1, "app-node");
      Model.OpenSearchNodeEffect (2, "search-node");
      Model.CloseSearchNodeEffect (3, "search-node");
    ];
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-search-presentation",
         "dismiss",
         Lui_protocol.String_map.empty ));
  flush application;
  check ~msg:"system dismissal closes the LG-owned search presentation"
    (not (App.model application).search_open)

let native_search_query_event_updates_the_lg_search_model () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  flush application;
  let navigation = extension_node application "native-search-presentation" in
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-search-presentation",
         "query-changed",
         Lui_protocol.String_map.singleton "query"
           (Lui_protocol.StringValue "project alpha") ));
  flush application;
  check_eq ~msg:"native searchable text must remain LG-owned state"
    (App.model application).search_query "project alpha"

let destination_navigation_ends_active_outliner_editing () =
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft";
      caret_utf16_offset = 5;
    }
  in
  let current =
    { (Model.initial ()) with Model.outliner_editing = Some editing }
  in
  let node = Model.update current (Model.RequestAppNode "page-a") in
  let sidebar = Model.update current (Model.SelectSidebarPage "page-a") in
  let journals = Model.update current Model.ShowJournals in
  let flashcards = Model.update current Model.ShowFlashcards in
  let graphs = Model.update current Model.ShowGraphs in
  let graph_switch =
    Model.update
      {
        current with
        Model.graphs = [ graph "graph-a" "Work" false true ];
      }
      (Model.RequestOpenGraph "graph-a")
  in
  let nested =
    {
      current with
      Model.app_navigation_path = [ Model.NodeRoute "page-a" ];
    }
  in
  let nested_sidebar =
    Model.update nested (Model.SelectSidebarPage "page-b")
  in
  let nested_journals = Model.update nested Model.ShowJournals in
  let nested_flashcards = Model.update nested Model.ShowFlashcards in
  let nested_graphs = Model.update nested Model.ShowGraphs in
  List.iter
    (fun updated ->
       check_eq
         ~msg:"destination changes clear the retained editor immediately"
         updated.Model.outliner_editing None)
    [ node; sidebar; journals; flashcards; graphs; graph_switch ];
  List.iter
    (fun updated ->
       check_eq
         ~msg:"sidebar destinations return the native stack to its root"
         updated.Model.app_navigation_path [])
    [ nested_sidebar; nested_journals; nested_flashcards; nested_graphs ];
  check_eq ~msg:"node navigation cancels editing before opening the route"
    (List.length node.pending_effects) 2;
  check_eq ~msg:"sidebar navigation cancels editing before selecting the page"
    (List.length sidebar.pending_effects) 2;
  check_eq ~msg:"a local-only destination still cancels core editing"
    (List.length graphs.pending_effects) 1;
  check_eq ~msg:"graph switches cancel editing before opening the graph"
    (List.length graph_switch.pending_effects) 2

let failed_navigation_effects_restore_the_optimistic_path () =
  let requested =
    Model.update (Model.initial ()) (Model.RequestAppNode "node-a")
  in
  let opening = Model.update requested (Model.DequeueEffect 1) in
  let open_failed =
    Model.update opening (Model.ResolveEffect (1, false, "Open failed"))
  in
  let opened_again =
    Model.update open_failed (Model.RequestAppNode "node-a")
  in
  let opened =
    Model.update
      (Model.update opened_again (Model.DequeueEffect 2))
      (Model.ResolveEffect (2, true, "{\"ok\":true}"))
  in
  let returned = Model.update opened (Model.BackAppNavigation 1) in
  let closing = Model.update returned (Model.DequeueEffect 3) in
  let close_failed =
    Model.update closing (Model.ResolveEffect (3, false, "Close failed"))
  in
  check_eq ~msg:"a failed open removes its optimistic route"
    open_failed.app_navigation_path [];
  check_eq ~msg:"a failed close restores the optimistically popped route"
    close_failed.app_navigation_path
    [ Model.NodeRoute "node-a" ]

let active_node_route_renders_a_core_backed_navigation_screen () =
  let application = App.create (ios_backend ()) in
  let row =
    {
      (outline_row "child" "Child") with
      Model.depth = 1;
    }
  in
  let route =
    {
      (node_projection "node-a" "node-a" "Project"
         [
           {
             (outline_row "reference" "Linked from journal") with
             row_breadcrumb = "Journal";
             row_breadcrumbs = [ { Model.uuid = "journal"; title = "Journal"; page_journal_day = None} ];
           };
         ]
         [])
      with
      Model.node_outliner_rows = [ row ];
    }
  in
  start application;
  send application (Model.RequestAppNode "node-a");
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
       [ route ] None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let screen =
    descendant_with_identifier renderer navigation "screen.node"
  in
  let title =
    descendant_with_identifier renderer screen "title.node"
  in
  let title_layout =
    descendant_with_identifier renderer screen "layout.node.title"
  in
  let outliner =
    descendant_with_identifier renderer screen "list.outliner"
  in
  let content = outliner in
  let top_inset = List.nth (children renderer content) 0 in
  let related =
    descendant_with_identifier renderer outliner
      "section.node.linked-references"
  in
  let breadcrumb =
    descendant_with_identifier renderer outliner
      "breadcrumb.related-blocks"
  in
  let journal =
    descendant_with_identifier renderer outliner "button.breadcrumb.journal"
  in
  check_eq ~msg:"the route title comes from the core projection"
    (property_string renderer title Lui_protocol.TextValue)
    "Project";
  check_eq ~msg:"node scrolling surface stays full width like main"
    (property_int renderer content Lui_protocol.PaddingHorizontal)
    (-1);
  check_eq
    ~msg:"node content uses explicit main spacing instead of a global gap"
    (property_int renderer content Lui_protocol.Gap)
    0;
  check_eq ~msg:"node content starts at main's native-navigation inset"
    (property_int renderer top_inset Lui_protocol.HeightValue)
    16;
  check_eq ~msg:"node section titles use main's title2 typography"
    (property_int renderer title Lui_protocol.HeadingLevel)
    3;
  check_eq (descendant_with_identifier renderer title_layout "journal.weekday") (-1);
  check_eq ~msg:"node section titles add main's inner horizontal inset"
    (property_int renderer title_layout Lui_protocol.PaddingHorizontal)
    16;
  check_eq ~msg:"node page titles leave room before their children"
    (property_int renderer (descendant_with_identifier renderer outliner "spacer.page-title") Lui_protocol.HeightValue)
    20;
  check ~msg:"node routes render their linked references section"
    (related <> -1);
  check ~msg:"related rows reuse the breadcrumb component with native separators"
    (node renderer breadcrumb = Some Lui_protocol.Breadcrumb);
  let heading =
    descendant_with_identifier renderer related "title.related-section"
  in
  check_eq ~msg:"related section labels are smaller than page titles"
    (property_string renderer heading Lui_protocol.StyleClass)
    "subheadline";
  check_eq ~msg:"related section labels use secondary text color"
    (property_string renderer heading Lui_protocol.ForegroundValue)
    "muted-foreground";
  check ~msg:"each structured breadcrumb remains independently navigable"
    (journal <> -1);
  dispatch application (Lui_protocol.Press journal);
  flush application;
  check_eq ~msg:"pressing a breadcrumb opens its retained node identity"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "node-a"; Model.NodeRoute "journal" ];
  send application (Model.BackAppNavigation 1);
  flush application;
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-navigation-stack",
         "back",
         Lui_protocol.String_map.singleton "count"
           (Lui_protocol.IntValue 1) ));
  flush application;
  check_eq ~msg:"native back removes the presented route"
    (App.model application).app_navigation_path []

let ios_node_navigation_is_owned_by_the_native_stack () =
  let application = App.create (ios_backend ()) in
  let route = node_projection "node-a" "page-a" "Project" [] [] in
  start application;
  send application (Model.RequestAppNode "node-a");
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
       [ route ] None None [] [] [] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let screen =
    descendant_with_identifier renderer navigation "screen.node"
  in
  let chrome = native_bottom_chrome renderer application in
  check_eq
    ~msg:"SwiftUI node navigation does not receive Kotlin flex sizing"
    (property_float renderer screen Lui_protocol.GrowValue)
    0.0;
  check_eq ~msg:"the retained node does not duplicate the system back button"
    (child_with_identifier renderer screen "BackButton")
    (-1);
  check_eq ~msg:"node content does not contain a duplicate composer"
    (descendant_with_identifier renderer screen "surface.composer.root")
    (-1);
  check ~msg:"the global bottom slot keeps Capture on node pages like main"
    (descendant_with_identifier renderer chrome "button.composer.expand"
    <> -1);
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-navigation-stack",
         "back",
         Lui_protocol.String_map.singleton "count"
           (Lui_protocol.IntValue 1) ));
  flush application;
  check_eq ~msg:"the native iOS back action pops the LG route"
    (App.model application).app_navigation_path []

let kotlin_navigation_and_search_own_composed_standard_children () =
  let application = App.create (kotlin_backend ()) in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "test-graph";
         graph_name = Some "Work";
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let search = extension_node application "native-search-presentation" in
  let navigation_children = children renderer navigation in
  let search_children = children renderer search in
  check_eq ~msg:"Kotlin navigation receives content plus bottom chrome"
    (List.length navigation_children) 2;
  check_eq ~msg:"Kotlin search receives one composed child"
    (List.length search_children) 1;
  let navigation_content = List.nth navigation_children 0 in
  let navigation_chrome = List.nth navigation_children 1 in
  let search_content = List.nth search_children 0 in
  let navigation_title =
    descendant_with_identifier renderer navigation_content "title.main"
  in
  let capture_row =
    descendant_with_identifier renderer navigation_chrome
      "row.bottom.capture"
  in
  check_eq ~msg:"the composed Kotlin child uses iOS headline text"
    (node renderer navigation_title)
    (Some Lui_protocol.Text);
  check_eq ~msg:"the Kotlin navigation title maps to the iOS headline class"
    (property_string renderer navigation_title Lui_protocol.StyleClass)
    "headline navigation-title";
  check ~msg:"the composed Kotlin child owns the bottom controls"
    (descendant_with_identifier renderer navigation_chrome "button.search"
    <> -1);
  check ~msg:"the closed Kotlin search child retains journal content"
    (descendant_with_identifier renderer search_content "list.outliner"
    <> -1);
  check_eq
    ~msg:"Kotlin capture fills the bottom dock like iOS"
    (property_float renderer capture_row Lui_protocol.GrowValue)
    1.0;
  send application (Model.ApplyViewportWidth 320);
  flush application;
  let capture_row = descendant_with_identifier renderer navigation_chrome "row.bottom.capture" in
  let tabs = descendant_with_identifier renderer capture_row "group.bottom.tabs" in
  let actions = descendant_with_identifier renderer capture_row "group.bottom.actions" in
  let controls = children renderer actions in
  check_eq (List.length (children renderer tabs)) 3;
  check_eq (List.length controls) 2;
  check_eq (property_int renderer tabs Lui_protocol.WidthValue) 170;
  check_eq (property_int renderer actions Lui_protocol.WidthValue) 108;
  check_eq (property_string renderer (List.nth controls 1) Lui_protocol.InlineIconName) "app:capture-circle";
  send application Model.ShowTasks;
  flush application;
  let capture = descendant_with_identifier renderer navigation_chrome "button.composer.expand" in
  dispatch application (Lui_protocol.Press capture);
  flush application;
  check ((App.model application).selected_task_status <> None);
  check_eq (extension_property application navigation "composer-dismissal-enabled")
    (Some (Lui_protocol.BoolValue true));
  let expanded_row =
    descendant_with_identifier renderer navigation_chrome
      "row.composer.placement"
  in
  check_eq
    ~msg:"Kotlin expanded Capture uses intrinsic height inside the bottom overlay"
    (property_float renderer expanded_row Lui_protocol.GrowValue)
    (-1.0)

let kotlin_navigation_renders_each_active_node_row_once () =
  let application = App.create (kotlin_backend ()) in
  let row =
    journal_outline_row "route-child" "route-page" "Route child" "" 0 0
  in
  let route =
    {
      (node_projection "node-a" "page-a" "Project" [] []) with
      Model.node_outliner_rows = [ row ];
    }
  in
  start application;
  send application (Model.RequestAppNode "node-a");
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Work";
         selected_graph_id = Some "test-graph";
         node_routes = [ route ];
         outliner_rows = [ row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let screen =
    descendant_with_identifier renderer navigation "screen.node"
  in
  let back_button =
    descendant_with_identifier renderer navigation "button.navigation.back"
  in
  check
    ~msg:"Kotlin node destinations expose a Material top-app-bar back action"
    (back_button <> -1);
  check_eq ~msg:"the Android back action remains available to TalkBack"
    (property_string renderer back_button Lui_protocol.AccessibilityLabel)
    "Back";
  check_eq ~msg:"Kotlin node content receives a bounded flex height"
    (property_float renderer screen Lui_protocol.GrowValue)
    1.0;
  check_eq
    ~msg:
      "Kotlin keeps the journal as the stack root instead of duplicating \
       the active node route"
    (descendant_count_with_identifier renderer navigation
       "outliner.block.route-child")
    1;
  dispatch application (Lui_protocol.Press back_button);
  flush application;
  check_eq ~msg:"the visible Android back action pops exactly one route"
    (App.model application).app_navigation_path []

let kotlin_navigation_places_only_the_latest_page () =
  List.iter (fun search ->
  let app = App.create (kotlin_backend ()) in
  start app;
  let route uuid = { (node_projection uuid uuid uuid [] []) with
    Model.node_outliner_rows = [journal_outline_row (uuid ^ "-child") uuid uuid "" 0 0] } in
  let renderer = Lui_app.runtime app in
  let rec visible_screens id =
    if property_string renderer id Lui_protocol.DisplayValue = "none" then begin
      if node renderer id = Some Lui_protocol.Box
         && descendant_with_identifier renderer id "screen.node" <> -1 then
        check_eq ~msg:"Hidden navigation pages must not reserve a flex slot"
          (property_float renderer id Lui_protocol.GrowValue) 0.0;
      0
    end else (if property_string renderer id Lui_protocol.AccessibilityIdentifier = "screen.node" then 1 else 0)
      + List.fold_left (fun n child -> n + visible_screens child) 0 (children renderer id) in
    if search then send app Model.OpenSearch;
    List.iter (fun path ->
      List.iter (fun uuid -> send app (if search then Model.RequestSearchNode uuid else Model.RequestAppNode uuid)) path;
      send app (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
        graph_name = Some "Work"; selected_graph_id = Some "test-graph";
        node_routes = List.map route path });
      flush app;
      check_eq ~msg:"Android must place one page instead of concatenating its navigation history"
        (visible_screens (extension_node app "native-search-presentation")) 1
    ) [["date"; "formula"]; ["date"; "formula"; "date"]]
  ) [false; true]

let kotlin_selected_pages_retain_the_hidden_journal_pane () =
  let application = App.create (kotlin_backend ()) in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let row =
    journal_outline_row "selected-row" "page-a" "Selected row" "" 0 0
  in
  let journal_row =
    journal_outline_row "journal-row" "journal-page" "Journal row" "Journal"
      20260901 0
  in
  let sidebar =
    {
      (empty_sidebar_projection ()) with
      Model.favorites = [ page ];
      selected_page = Some page;
    }
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Work";
         selected_graph_id = Some "test-graph";
         sidebar;
         outliner_rows = [ row ];
         journal_outliner_rows = [ journal_row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  check ~msg:"Kotlin renders the selected page"
    (descendant_with_identifier renderer navigation "pane.selected-page"
    <> -1);
  let journal = descendant_with_identifier renderer navigation "pane.journals" in
  check ~msg:"Kotlin retains the journal's scroll state behind the selected page" (journal <> -1);
  let list = descendant_with_identifier renderer journal "list.outliner" in
  check ~msg:"the retained journal is not placed or interactive" (not (property_bool renderer list Lui_protocol.Selected))

let editor_pickers_own_focus_without_unmounting_the_block () =
  List.iter (fun backend ->
    let app = App.create backend in
    start app;
    let editing = {Model.editing_uuid = "focus-block"; editing_is_task = None; editing_title = "/"; caret_utf16_offset = 1} in
    let row = journal_outline_row "focus-block" "journal" "/" "Today" 20261023 0 in
    List.iter (fun (kind, enabled) ->
      send app (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
        graph_name = Some "Work"; selected_graph_id = Some "test-graph";
        outliner_rows = [row]; journal_outliner_rows = [row];
        projection_outliner_editing = Some editing;
        projection_outliner_autocomplete = Option.map (fun autocomplete_kind ->
          {Model.autocomplete_kind; autocomplete_query = ""}) kind });
      flush app;
      let editor = extension_node app "outliner-editor" in
      check ~msg:"opening a picker retains the underlying editor" (editor <> -1);
      check_eq ~msg:"picker inputs own focus while inline suggestions keep block focus"
        (extension_property app editor "focus-enabled") (Some (Lui_protocol.BoolValue enabled)))
      ([None, true; Some Model.CommandAutocomplete, true; Some Model.NodeAutocomplete, true;
        Some Model.TagAutocomplete, true; Some Model.PropertyAutocomplete, true]
       @ List.map (fun kind -> Some (Model.PickerAutocomplete kind), false)
         ["link"; "image"; "embed"; "template"; "date"; "deadline"; "scheduled"; "youtube"]))
    [ios_backend (); kotlin_backend ()]

let android_composing_event_preserves_title_and_caret () =
  let editing = {Model.editing_uuid = "focus-block"; editing_is_task = None; editing_title = "/"; caret_utf16_offset = 1} in
  let model = { (Model.initial ()) with outliner_editing = Some editing } in
  let app = Lui_app.create_with_extensions (kotlin_backend ()) (View.extension_registry ()) model App.update
    (fun _ source send ->
      View_outliner.outliner_editor_view source
        (Signal.map (fun _ -> editing.editing_uuid) source)
        (Signal.map View_base.editing_title source)
        (Signal.map View_base.editing_caret source) send) in
  ignore (Native_bridge.start_application app);
  Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () ->
    let editor = extension_node app "outliner-editor" in
    check ~msg:"the fixture mounts a real editor" (editor <> -1);
    ignore (Native_bridge.extension_event editor "outliner-editor" "composing-text-change" "/date" 5);
    check_eq (App.model app).Model.outliner_editing
      (Some {editing with editing_title = "/date"; caret_utf16_offset = 5}))

let android_toolbar_event_crosses_the_native_abi_with_its_current_draft () =
  List.iter (fun (encoded, action, composing) ->
    let editing = {Model.editing_uuid = "keyboard-block"; editing_is_task = None;
      editing_title = "Draft"; caret_utf16_offset = 5} in
    let model = { (Model.initial ()) with outliner_editing = Some editing } in
    let app = Lui_app.create_with_extensions (kotlin_backend ()) (View.extension_registry ()) model App.update
      (fun _ source send ->
        View_outliner.outliner_editor_view source
          (Signal.map (fun _ -> editing.editing_uuid) source)
          (Signal.map View_base.editing_title source)
          (Signal.map View_base.editing_caret source) send) in
    ignore (Native_bridge.start_application app);
    Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () ->
      let editor = extension_node app "outliner-editor" in
      check ~msg:"the ABI fixture mounts a registered editor" (editor <> -1);
      (* Match Android's single text slot, with a different integer to ensure
         the caret is decoded from the complete event payload. *)
      ignore (Native_bridge.extension_event editor "outliner-editor" "toolbar-action" encoded 99);
      check_eq ~msg:"the ABI preserves Unicode input and its actual UTF-16 caret"
        (App.model app).outliner_editing
        (Some {editing with editing_title = "Draft 中文 📝"; caret_utf16_offset = 8});
      let input = if composing then Model.ComposeOutlinerTextEffect (1, "keyboard-block", "Draft 中文 📝", 8)
        else Model.ChangeOutlinerTextEffect (1, "keyboard-block", "Draft 中文 📝", 8) in
      check_eq ~msg:"the ABI preserves composition and dispatches input before the toolbar move"
        (App.model app).pending_effects [input; Model.OutlinerToolbarEffect (2, action)]))
    [ {|{"action":"indent","title":"Draft \u4e2d\u6587 📝","caret-utf16-offset":8,"composing":false}|}, "indent", false;
      {|{"action":"outdent","title":"Draft \u4e2d\u6587 📝","caret-utf16-offset":8,"composing":true}|}, "outdent", true ]

let android_indentation_does_not_reprocess_unchanged_stored_syntax () =
  List.iter (fun title ->
    let editing = {Model.editing_uuid = "keyboard-block"; editing_is_task = None;
      editing_title = title; caret_utf16_offset = String.length title} in
    let model = { (Model.initial ()) with outliner_editing = Some editing } in
    let app = Lui_app.create_with_extensions (kotlin_backend ()) (View.extension_registry ()) model App.update
      (fun _ source send -> View_outliner.outliner_editor_view source
        (Signal.map (fun _ -> editing.editing_uuid) source)
        (Signal.map View_base.editing_title source) (Signal.map View_base.editing_caret source) send) in
    ignore (Native_bridge.start_application app);
    Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () ->
      let editor = extension_node app "outliner-editor" in
      List.iter (fun action ->
        let encoded = Yojson.Basic.to_string (`Assoc ["action", `String action; "title", `String title;
          "caret-utf16-offset", `Int editing.caret_utf16_offset; "composing", `Bool false]) in
        ignore (Native_bridge.extension_event editor "outliner-editor" "toolbar-action" encoded 0))
        ["indent"; "outdent"];
      check_eq ~msg:"saved tag/quote text stays unchanged across Tab and Shift-Tab"
        (App.model app).outliner_editing (Some editing);
      check_eq ~msg:"structural moves do not open completion for existing syntax"
        (App.model app).outliner_autocomplete None;
      check_eq ~msg:"unchanged syntax reaches the core only as structural actions"
        (App.model app).pending_effects [Model.OutlinerToolbarEffect (1, "indent"); Model.OutlinerToolbarEffect (2, "outdent")]))
    ["#tag"; ">"]

let retained_panes_mount_only_the_visible_editor () =
  List.iter (fun backend ->
    let application = App.create backend in
    let row = journal_outline_row "shared-block" "journal-page" "Hello world" "Today" 20261023 0 in
    let editing = { Model.editing_uuid = "shared-block"; editing_is_task = None; editing_title = "Hello world"; caret_utf16_offset = 5 } in
    let projection sidebar routes =
      { (empty_core_projection ()) with
        graph_name = Some "Work"; selected_graph_id = Some "test-graph";
        sidebar; outliner_rows = [row]; journal_outliner_rows = [row];
        node_routes = routes; projection_outliner_editing = Some editing }
    in
    let editor_count () =
      Hashtbl.fold (fun _ identifier count ->
        if identifier = "outliner-editor" then count + 1 else count)
        (Lui_app.runtime application).Lui_runtime.runtime_extension_nodes 0
    in
    start application;
    send application (Model.ApplyCoreSnapshot (projection (empty_sidebar_projection ()) []));
    flush application;
    check_eq ~msg:"the visible journal owns exactly one native editor" (editor_count ()) 1;
    let sidebar = { (empty_sidebar_projection ()) with Model.selected_page = Some { Model.uuid = "journal-page"; title = "Today"; page_journal_day = None} } in
    send application (Model.ApplyCoreSnapshot (projection sidebar []));
    flush application;
    check_eq ~msg:"opening a journal as a page must not focus a hidden duplicate editor" (editor_count ()) 1;
    send application (Model.RequestAppNode "journal-page");
    let route = { (node_projection "journal-page" "journal-page" "Today" [] []) with
      Model.node_outliner_rows = [row]; node_outliner_editing = Some editing } in
    send application (Model.ApplyCoreSnapshot (projection sidebar [route]));
    flush application;
    check_eq ~msg:"a pushed page owns the editor while its retained root is read-only" (editor_count ()) 1;
    send application (Model.RequestAppNode "shared-block");
    let child = {route with Model.node_uuid = "shared-block"} in
    send application (Model.ApplyCoreSnapshot (projection sidebar [route; child]));
    flush application;
    check_eq ~msg:"only the active route may mount the shared block's editor" (editor_count ()) 1)
    [ios_backend (); kotlin_backend ()]

let kotlin_selected_page_navigation_renders_the_opened_node () =
  let application = App.create (kotlin_backend ()) in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let selected_row =
    journal_outline_row "selected-row" "page-a" "Selected row" "" 0 0
  in
  let route_row =
    journal_outline_row "route-row" "route-page" "Opened row" "" 0 0
  in
  let route =
    {
      (node_projection "node-a" "route-page" "Opened page" [] []) with
      Model.node_outliner_rows = [ route_row ];
    }
  in
  let sidebar =
    {
      (empty_sidebar_projection ()) with
      Model.favorites = [ page ];
      selected_page = Some page;
    }
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Work";
         selected_graph_id = Some "test-graph";
         sidebar;
         outliner_rows = [ selected_row ];
       });
  send application (Model.RequestAppNode "node-a");
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Work";
         selected_graph_id = Some "test-graph";
         sidebar;
         node_routes = [ route ];
         outliner_rows = [ route_row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  check_eq ~msg:"Kotlin renders the opened route above an existing selected page"
    (descendant_count_with_identifier renderer navigation
       "outliner.block.route-row")
    1;
  check ~msg:"Kotlin retains the source page beneath the opened node"
    (descendant_with_identifier renderer navigation "pane.selected-page" <> -1)

let native_navigation_retains_the_journal_and_every_node_route () =
  let application = App.create (ios_backend ()) in
  let journal_row =
    journal_outline_row "journal" "journal-page" "Journal" "Aug 27th, 2026"
      20260827 0
  in
  let first_row =
    journal_outline_row "first-child" "first-page" "First child" "" 0 0
  in
  let second_row =
    journal_outline_row "second-child" "second-page" "Second child" "" 0 0
  in
  let first_route =
    {
      (node_projection "node-a" "page-a" "First" [] []) with
      Model.node_outliner_rows = [ first_row ];
    }
  in
  let second_route =
    {
      (node_projection "node-b" "page-b" "Second" [] []) with
      Model.node_outliner_rows = [ second_row ];
    }
  in
  let projection =
    {
      (empty_core_projection ()) with
      graph_name = Some "Work";
      selected_graph_id = Some "test-graph";
      node_routes = [ first_route; second_route ];
      journal_outliner_rows = [ journal_row ];
      outliner_rows = [ second_row ];
    }
  in
  start application;
  send application (Model.RequestAppNode "node-a");
  send application (Model.RequestAppNode "node-b");
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  check ~msg:"the Outliner is hosted by the native navigation extension"
    (navigation <> -1);
  check_eq ~msg:"the native path depth follows LG state"
    (extension_property application navigation "depth")
    (Some (Lui_protocol.IntValue 2));
  let nav_children = children renderer navigation in
  check_eq ~msg:"native chrome slots remain separate from retained routes"
    (List.length nav_children) 9;
  check ~msg:"the navigation root retains the journal Outliner"
    (descendant_with_identifier renderer (List.nth nav_children 0)
       "outliner.block.journal"
    <> -1);
  check_eq
    ~msg:"the journal stays visible underneath an interactive pop"
    (property_bool renderer
       (descendant_with_identifier renderer (List.nth nav_children 0)
          "list.outliner")
       Lui_protocol.Selected)
    true;
  check_eq ~msg:"the retained root keeps its sidebar ready for interactive pop"
    (List.length (children renderer (List.nth nav_children 1)))
    1;
  check_eq ~msg:"LG supplies the native title"
    (property_string renderer (List.nth nav_children 2)
       Lui_protocol.AccessibilityIdentifier)
    "title.main";
  let primary = List.nth nav_children 3 in
  check_eq ~msg:"a pushed page has no extra primary toolbar action" (children renderer primary) [];
  check ~msg:"LG supplies the native trailing menu"
    (descendant_with_node_kind renderer
       (List.nth (children renderer (List.nth nav_children 4)) 0)
       Lui_protocol.MenuTrigger
    <> -1);
  check_eq
    ~msg:
      "the internal bottom chrome slot does not override its active \
       control identifier"
    (property_string renderer (List.nth nav_children 5)
       Lui_protocol.AccessibilityIdentifier)
    "<missing>";
  check ~msg:"the first pushed route retains its own Outliner"
    (descendant_with_identifier renderer (List.nth nav_children 6)
       "outliner.block.first-child"
    <> -1);
  check ~msg:"the active route renders the deepest Outliner"
    (descendant_with_identifier renderer (List.nth nav_children 7)
       "outliner.block.second-child"
    <> -1);
  check_eq ~msg:"the incoming retained page owns its native title"
    (extension_property application (List.nth nav_children 6) "title")
    (Some (Lui_protocol.StringValue "First"));
  check_eq ~msg:"the outgoing page owns a separate native title"
    (extension_property application (List.nth nav_children 7) "title")
    (Some (Lui_protocol.StringValue "Second"));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-navigation-stack",
         "back",
         Lui_protocol.String_map.singleton "count"
           (Lui_protocol.IntValue (-1)) ));
  flush application;
  check_eq ~msg:"an invalid native back count does not mutate the path"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "node-a"; Model.NodeRoute "node-b" ];
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( navigation,
         "native-navigation-stack",
         "back",
         Lui_protocol.String_map.singleton "count"
           (Lui_protocol.IntValue 5) ));
  flush application;
  check_eq ~msg:"a native multi-pop is safely clamped to the LG path"
    (App.model application).app_navigation_path []

let native_navigation_retains_repeated_node_visits () =
  let application = App.create (ios_backend ()) in
  let route_a = node_projection "node-a" "page-a" "Tag" [] [] in
  let route_b = node_projection "node-b" "page-b" "Block" [] [] in
  start application;
  send application (Model.RequestAppNode "node-a");
  send application (Model.RequestAppNode "node-b");
  send application
    (Model.ApplyCoreSnapshot
       { (empty_core_projection ()) with
         selected_graph_id = Some "test-graph";
         node_routes = [ route_a; route_b ] });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let retained = Model.sub_list 6 8 (children renderer navigation) in
  send application (Model.RequestAppNode "node-a");
  flush application;
  check_eq ~msg:"revisiting an ancestor pushes another destination"
    (extension_property application navigation "depth")
    (Some (Lui_protocol.IntValue 3));
  let visits = Model.sub_list 6 9 (children renderer navigation) in
  check_eq ~msg:"each visit owns a distinct retained native screen"
    (List.length (List.sort_uniq compare visits)) 3;
  check_eq ~msg:"pushing a revisit preserves preceding native screens"
    (Model.sub_list 0 2 visits) retained;
  send application (Model.BackAppNavigation 1);
  flush application;
  check_eq ~msg:"back removes only the newest visit"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "node-a"; Model.NodeRoute "node-b" ];
  check_eq ~msg:"back restores the preceding native screens unchanged"
    (Model.sub_list 6 8 (children renderer navigation)) retained

let journal_navigation_exposes_an_immediate_preview_route () =
  let row =
    journal_outline_row "journal-block" "journal-page" "Journal row"
      "Aug 27th, 2026" 20260827 0
  in
  let current =
    {
      (Model.initial ()) with
      Model.journal_outliner_rows = [ row ];
      outliner_section_markers = Model.journal_section_markers [ row ];
    }
  in
  let requested = Model.update current (Model.RequestAppNode "journal-page") in
  let routes = Model.app_node_routes requested in
  let returned = Model.update requested (Model.BackAppNavigation 1) in
  check_eq ~msg:"the model publishes a route before core resolution"
    (List.length routes) 1;
  check_eq ~msg:"the preview route keeps the requested page identity"
    (List.hd routes).Model.node_uuid "journal-page";
  check_eq ~msg:"the preview route uses the visible journal title"
    (List.hd routes).Model.node_title "Aug 27th, 2026";
  check_eq ~msg:"the preview route reuses the already projected journal rows"
    (List.hd routes).Model.node_outliner_rows [ row ];
  check_eq ~msg:"leaving the route releases its optimistic preview"
    returned.app_navigation_previews []

let journal_home_places_today_references_before_older_days () =
  let today =
    journal_outline_row "today-block" "today-page" "Today" "Today" 20261116 0 in
  let older =
    journal_outline_row "older-block" "older-page" "Older" "Yesterday" 20261115 0 in
  let reference = outline_row "today-reference" "Linked from another page" in
  let current = { (Model.initial ()) with
    selected_graph_id = Some "graph";
    outliner_rows = [today; older]; journal_outliner_rows = [today; older];
    related_rows = [reference] } in
  let entries = View_rows.page_entries (View_rows.retained_outliner_rows current) current in
  let ids = List.map View_rows.page_entry_identifier entries in
  let rec index target at = function
    | [] -> -1
    | value :: rest -> if value = target then at else index target (at + 1) rest in
  let reference_index = index "reference.related.today-reference" 0 ids in
  let older_index = index "outline.older-block" 0 ids in
  check ~msg:"today's linked references stay with today instead of trailing the feed"
    (reference_index >= 0 && reference_index < older_index);
  let applied = Model.update current (Model.ApplyCoreSnapshot {
    (empty_core_projection ()) with selected_graph_id = Some "graph";
    reference_update = Some ("today-page", [reference]) }) in
  check_eq ~msg:"journal home accepts the deferred reference result for its first day"
    applied.related_rows [reference]

let journal_placeholders_only_follow_their_own_page_editor () =
  List.iter (fun (backend, bullet_color) ->
    let app = App.create (backend ()) in
    let renderer = Lui_app.runtime app in
    let today = journal_outline_row "today-block" "today" "Draft" "Today" 20261116 0 in
    let older = journal_outline_row "older-block" "older" "Previous" "Yesterday" 20261115 0 in
    let projection = { (empty_core_projection ()) with
      selected_graph_id = Some "graph";
      outliner_rows = [today; older];
      journal_outliner_rows = [today; older];
      empty_journals = [({uuid = "empty"; title = "Earlier"; page_journal_day = None}, 20261114)] } in
    let apply projection = send app (Model.ApplyCoreSnapshot projection); flush app in
    let button page = descendant_with_identifier renderer (Lui_app.root_node app)
      ("button.outliner.placeholder." ^ page) in
    start app;
    apply projection;
    let older_button = button "older" and empty_button = button "empty" in
    let bullet = descendant_with_identifier renderer empty_button "outliner.placeholder.bullet.empty" in
    check_eq (property_string renderer bullet Lui_protocol.ForegroundValue) bullet_color;
    check_eq (property_string renderer empty_button Lui_protocol.AccessibilityLabel) "Add block";
    check ~msg:"all three dates initially offer Add block"
      (List.for_all (fun page -> button page <> -1) ["today"; "older"; "empty"]);
    let editing = Some {Model.editing_uuid = today.row_uuid; editing_is_task = None;
      editing_title = today.row_title; caret_utf16_offset = 0} in
    apply {projection with projection_outliner_editing = editing};
    check_eq ~msg:"the edited date hides its own Add block control" (button "today") (-1);
    check_eq ~msg:"editing another date keeps the populated date's Add block control" (button "older") older_button;
    check_eq ~msg:"editing another date keeps the empty date's Add block control" (button "empty") empty_button;
    let code = {today with row_display_type = Some "code"} in
    apply {projection with outliner_rows = [code; older]; journal_outliner_rows = [code; older];
      projection_outliner_editing = editing};
    check ~msg:"editing a code block keeps its date's Add block control" (button "today" <> -1);
    let embed child = {today with row_is_embed = true; row_embed_children = [child]} in
    let apply_embed child editing =
      let rows = [embed child; older] in
      apply {projection with outliner_rows = rows; journal_outliner_rows = rows;
        projection_outliner_editing = editing} in
    apply_embed older None;
    let scope = View_rows.embedded_edit_scope ~parent_scope:None ~page:"today" ~row:today.row_uuid ~mount_id:1 in
    send app (Model.BeginEmbeddedOutlinerEdit (scope, older.row_uuid, None));
    let embedded_editing = Some {Model.editing_uuid = older.row_uuid; editing_is_task = None;
      editing_title = older.row_title; caret_utf16_offset = 0} in
    apply_embed older embedded_editing;
    check_eq ~msg:"the date hosting the embedded editor hides Add block" (button "today") (-1);
    check_eq ~msg:"the source date keeps Add block during an embed edit" (button "older") older_button;
    check_eq ~msg:"an unrelated empty date keeps Add block during an embed edit" (button "empty") empty_button;
    apply_embed {older with row_display_type = Some "math"} embedded_editing;
    check ~msg:"an embedded math block keeps Add block available on its host date" (button "today" <> -1)
  ) [ios_backend, "muted-foreground"; kotlin_backend, "outliner-bullet"]

let block_navigation_exposes_an_immediate_outliner_preview_route () =
  let parent =
    {
      (journal_outline_row "parent" "journal-page" "Parent" "Sep 14th, 2026"
         20260914 0)
      with
      Model.has_children = true;
    }
  in
  let child =
    journal_outline_row "child" "journal-page" "Child" "Sep 14th, 2026"
      20260914 1
  in
  let sibling =
    journal_outline_row "sibling" "journal-page" "Sibling" "Sep 14th, 2026"
      20260914 0
  in
  let editing =
    {
      Model.editing_uuid = "child";
      editing_is_task = None;
      editing_title = "Child";
      caret_utf16_offset = 5;
    }
  in
  let current =
    {
      (Model.initial ()) with
      Model.journal_outliner_rows = [ parent; child; sibling ];
      outliner_rows = [ parent; child; sibling ];
      outliner_editing = Some editing;
    }
  in
  let requested = Model.update current (Model.RequestAppNode "parent") in
  let routes = Model.app_node_routes requested in
  check_eq ~msg:"block zoom publishes a native route before core resolution"
    (List.length routes) 1;
  check_eq ~msg:"the preview route keeps the requested block identity"
    (List.hd routes).Model.node_uuid "parent";
  check_eq ~msg:"the preview route keeps the containing page identity"
    (List.hd routes).Model.node_page_uuid "journal-page";
  check_eq ~msg:"the preview route owns the selected subtree"
    (List.hd routes).Model.node_outliner_rows [ parent; child ];
  check_eq ~msg:"opening a block route exits inline editing"
    requested.outliner_editing None

let popped_native_path_restores_root_before_core_route_cleanup () =
  let route = node_projection "node-a" "page-a" "Project" [] [] in
  let current =
    {
      (Model.initial ()) with
      Model.destination = Model.JournalsDestination;
      selected_graph_id = Some "test-graph";
      graph_loading = false;
      node_routes = [ route ];
      app_navigation_path = [];
    }
  in
  check
    ~msg:"the visible navigation layer follows the already-popped native path"
    (View_base.node_navigation_inactive_ current);
  check ~msg:"the journal root is restored during the native pop transition"
    (View_base.journal_root_visible_ current);
  check ~msg:"the root header returns before delayed core route cleanup"
    (View_base.primary_sidebar_button_visible_ current)

let search_routes_mount_their_own_editor_toolbar () =
  List.iter (fun (route_id, is_page) ->
    let application = App.create (ios_backend ()) in
    let projection editing =
      let state = if editing then
        {|,"outlinerState":{"editing":{"uuid":"child","title":"Draft #pr","caretUTF16Offset":9},"autocomplete":{"kind":"tag","query":"pr"}},"outlinerAutocompleteCandidates":[{"label":"Project","value":"project"}]|}
        else "" in
      let routes = if editing then Printf.sprintf
        {|,"nodeRoutes":[{"uuid":"%s","page":{"uuid":"page","title":"Page"},"outlinerRows":[{"depth":0,"block":{"uuid":"child","title":"Draft #pr","pageId":"page"}}]%s}]|}
        route_id state else "" in
      let json = Printf.sprintf
        {|{"ok":true,"result":{"graphName":"Work","selectedGraphId":"work","searchQuery":"Draft","searchResults":[{"uuid":"%s","title":"Draft","isPage":%b}]%s}}|}
        route_id is_page routes in
      match Response_snapshot.decode_response json with Ok p -> p | Error e -> failwith e in
    start application;
    send application (Model.ApplyAuthentication ("signedIn", None));
    send application (Model.ApplyCoreSnapshot (projection false));
    send application Model.OpenSearch;
    send application (Model.ChangeSearchQuery "Draft");
    send application (Model.ApplyCoreSnapshot (projection false));
    flush application;
    let renderer = Lui_app.runtime application in
    let search = extension_node application "native-search-presentation" in
    let result = descendant_with_identifier renderer search ("search.result." ^ route_id) in
    check ~msg:"the result is rendered before opening it" (result <> -1);
    dispatch application (Lui_protocol.Press result);
    flush application;
    send application (Model.ApplyCoreSnapshot (projection true));
    flush application;
    let chrome = List.nth (children renderer search) 2 in
    let toolbar = descendant_with_identifier renderer chrome "toolbar.outliner.editor" in
    check ~msg:"editing a search result mounts its toolbar inside the search presentation" (toolbar <> -1);
    check_eq ~msg:"the search editor reserves space above its keyboard"
      (extension_property application search "bottom-occupies-layout-space")
      (Some (Lui_protocol.BoolValue true));
    check ~msg:"search editing keeps autocomplete with the toolbar"
      (descendant_with_identifier renderer chrome "toolbar.outliner.autocomplete" <> -1);
    let hide = descendant_with_identifier renderer chrome "button.outliner.editor.hideKeyboard" in
    dispatch application (Lui_protocol.Press hide);
    flush application;
    check ~msg:"the search toolbar uses the existing editor action pipeline"
      (List.exists (function Model.OutlinerToolbarEffect (_, "hideKeyboard") -> true | _ -> false)
        (App.model application).pending_effects);
    send application (Model.BackSearchNavigation 1);
    flush application;
    check_eq ~msg:"returning to results removes the editor inset"
      (extension_property application search "bottom-occupies-layout-space")
      (Some (Lui_protocol.BoolValue false));
    check_eq ~msg:"returning to results keeps the search query" (App.model application).search_query "Draft";
    check_eq ~msg:"stale editing state cannot show a toolbar over results"
      (descendant_with_identifier renderer (List.nth (children renderer search) 2) "toolbar.outliner.editor") (-1)
  ) ["page", true; "block", false]

let app_and_search_routes_are_retained_by_distinct_native_stacks () =
  let application = App.create (ios_backend ()) in
  let app_row =
    journal_outline_row "app-child" "app-page" "App child" "" 0 0
  in
  let search_row =
    journal_outline_row "search-child" "search-page" "Search child" "" 0 0
  in
  let app_route =
    {
      (node_projection "app-node" "app-page" "App" [] []) with
      Model.node_outliner_rows = [ app_row ];
    }
  in
  let search_route =
    {
      (node_projection "search-node" "search-page" "Search" [] []) with
      Model.node_outliner_rows = [ search_row ];
    }
  in
  start application;
  send application (Model.RequestAppNode "app-node");
  send application Model.OpenSearch;
  send application (Model.RequestSearchNode "search-node");
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Work";
         selected_graph_id = Some "test-graph";
         node_routes = [ app_route; search_route ];
         outliner_rows = [ search_row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let app_navigation = extension_node application "native-navigation-stack" in
  let search_navigation =
    extension_node application "native-search-presentation"
  in
  let app_children = children renderer app_navigation in
  let search_children = children renderer search_navigation in
  check_eq ~msg:"the app stack owns only the app route depth"
    (extension_property application app_navigation "depth")
    (Some (Lui_protocol.IntValue 1));
  check_eq ~msg:"the full-screen search stack owns only its route depth"
    (extension_property application search_navigation "depth")
    (Some (Lui_protocol.IntValue 1));
  check_eq ~msg:"the app stack retains chrome, its root, and app route"
    (List.length app_children) 8;
  check_eq
    ~msg:"search retains its app surface, search root, editor chrome, page menu, and search route"
    (List.length search_children) 5;
  check ~msg:"the app route remains behind the search presentation"
    (descendant_with_identifier renderer (List.nth app_children 6)
       "outliner.block.app-child"
    <> -1);
  check ~msg:"the search route is retained only by the search stack"
    (descendant_with_identifier renderer (List.nth search_children 4)
       "outliner.block.search-child"
    <> -1)

let closed_search_does_not_render_core_node_routes () =
  let route = node_projection "node-a" "page-a" "Node" [] [] in
  let closed =
    {
      (Model.initial ()) with
      Model.node_routes = [ route ];
      search_open = false;
    }
  in
  let opened = { closed with Model.search_open = true } in
  check_eq ~msg:"closed search never overlays core node routes on the app"
    (View_base.search_node_routes closed) [];
  check_eq ~msg:"open search retains its unresolved route suffix"
    (View_base.search_node_routes opened) [ route ]

let empty_node_routes_add_the_first_block_through_the_core () =
  let application = App.create (ios_backend ()) in
  let route = node_projection "page-a" "page-a" "Empty page" [] [] in
  start application;
  send application (Model.RequestAppNode "page-a");
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
       [ route ] None None [] [] [] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let screen =
    descendant_with_identifier renderer navigation "screen.node"
  in
  let add_button =
    descendant_with_identifier renderer screen
      "button.outliner.placeholder.page-a"
  in
  dispatch application (Lui_protocol.Press add_button);
  flush application;
  check_eq ~msg:"empty pages reuse the core addRootBlock outliner action"
    (App.model application).pending_effects
    [
      Model.OpenAppNodeEffect (1, "page-a");
      Model.AddRootBlockEffect (2, "page-a");
    ]

let older_journals_use_an_invisible_scroll_sentinel () =
  let application = App.create (ios_backend ()) in
  let projection =
    {
      (empty_core_projection ()) with
      selected_graph_id = Some "test-graph";
      has_older_journals = true;
    }
  in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let sentinel =
    descendant_with_identifier renderer root
      "outliner.load-older-sentinel"
  in
  let outliner_children = children renderer outliner in
  let bottom_spacer =
    List.nth outliner_children (List.length outliner_children - 1)
  in
  check_eq ~msg:"main does not expose load-more as a visible button"
    (descendant_with_identifier renderer root
       "button.outliner.load-older-journals")
    (-1);
  check ~msg:"journals expose an invisible end-of-scroll sentinel"
    (sentinel <> -1);
  check_eq ~msg:"the sentinel remains inside the virtualized Outliner"
    (descendant_with_identifier renderer outliner
       "outliner.load-older-sentinel")
    sentinel;
  check_eq ~msg:"the sentinel matches main's one-point marker"
    (property_int renderer sentinel Lui_protocol.HeightValue)
    1;
  check_eq ~msg:"main keeps bottom padding after the pagination marker"
    (extension_property application bottom_spacer "height")
    (Some (Lui_protocol.IntValue 120));
  check
    ~msg:"pagination begins before the user reaches the absolute scroll edge"
    (sentinel <> bottom_spacer);
  check_eq ~msg:"retained rendering alone does not eagerly load journals"
    (App.model application).pending_effects [];
  send application
    (Model.ApplyCoreSnapshot
       { projection with has_older_journals = false });
  flush application;
  check_eq
    ~msg:"the sentinel disappears when the core reaches the oldest journal"
    (descendant_with_identifier renderer (main_root renderer application)
       "outliner.load-older-sentinel")
    (-1)

let encrypted_graph_creation_requests_and_confirms_account_password () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    start application;
    send application Model.OpenCreateGraph;
    send application (Model.ChangeNewGraphName "Private");
    flush application;
    let renderer = Lui_app.runtime application in
    let find id = descendant_with_identifier renderer (main_root renderer application) id in
    check_eq ~msg:"existing accounts are not asked to replace their password"
      (find "field.graph-create.password") (-1);
    send application Model.SubmitCreateGraph;
    send application (Model.DequeueEffect 1);
    send application (Model.ResolveEffect (1, false,
      "e2ee_password_required\nSet an E2EE password before creating your first encrypted graph."));
    flush application;
    let password = find "field.graph-create.password" in
    let confirmation = find "field.graph-create.password-confirmation" in
    check ~msg:"first encrypted graph offers account encryption setup" (password <> -1 && confirmation <> -1);
    check ~msg:"setup requires a password" (View_base.graph_create_disabled_ (App.model application));
    dispatch application (Lui_protocol.TextChanged (password, "strong password"));
    dispatch application (Lui_protocol.TextChanged (confirmation, "different"));
    flush application;
    check ~msg:"mismatched passwords cannot initialize encryption" (View_base.graph_create_disabled_ (App.model application));
    dispatch application (Lui_protocol.TextChanged (confirmation, "strong password"));
    flush application;
    check ~msg:"a confirmed password permits encrypted creation" (not (View_base.graph_create_disabled_ (App.model application)));
    send application Model.SubmitCreateGraph;
    flush application;
    let request = Native_bridge.encode_effect (List.hd (App.model application).pending_effects)
      |> Yojson.Basic.from_string in
    check_eq ~msg:"confirmed setup reaches the native graph creation effect"
      (Yojson.Basic.Util.member "metadata" request) (`String "strong password");
    send application Model.DismissCreateGraph;
    send application Model.OpenCreateGraph;
    flush application;
    check_eq ~msg:"dismissing creation clears password setup" (find "field.graph-create.password") (-1)
  ) [ios_backend; kotlin_backend]

let short_journals_rearm_pagination_after_each_response () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let today = journal_outline_row "today" "today-page" "Short" "Today" 20260829 0 in
    let yesterday = journal_outline_row "yesterday" "yesterday-page" "Older" "Yesterday" 20260828 0 in
    let oldest = journal_outline_row "oldest" "oldest-page" "Last" "Earlier" 20260827 0 in
    let projection = { (empty_core_projection ()) with
      graph_name = Some "Lambda"; selected_graph_id = Some "lambda";
      outliner_rows = [today]; has_older_journals = true } in
    start application;
    let project projection = send application (Model.ApplyCoreSnapshot projection); flush application in
    project projection;
    let renderer = Lui_app.runtime application in
    let sentinel () = descendant_with_identifier renderer (main_root renderer application)
      "outliner.load-older-sentinel" in
    let first = sentinel () in
    check ~msg:"a short journal exposes pagination" (first <> -1);
    project projection;
    check_eq ~msg:"unrelated snapshots retain the current marker" (sentinel ()) first;
    dispatch application (Lui_protocol.Appear first);
    flush application;
    check_eq ~msg:"appearance requests older journals" (App.model application).pending_effects
      [Model.LoadOlderJournalsEffect 1];
    check_eq ~msg:"the marker retires while its request is pending" (sentinel ()) (-1);
    send application (Model.DequeueEffect 1);
    project { projection with outliner_rows = [today; yesterday] };
    check_eq ~msg:"a response cannot reappear before its request resolves" (sentinel ()) (-1);
    send application (Model.ResolveEffect (1, true, ""));
    flush application;
    let second = sentinel () in
    check ~msg:"short content gets a fresh appearance after pagination" (second <> -1 && second <> first);
    dispatch application (Lui_protocol.Appear second);
    flush application;
    check_eq ~msg:"the still-visible boundary can request the next batch"
      (App.model application).pending_effects [Model.LoadOlderJournalsEffect 2];
    send application (Model.DequeueEffect 2);
    project { projection with outliner_rows = [today; yesterday; oldest]; has_older_journals = false };
    send application (Model.ResolveEffect (2, true, ""));
    flush application;
    check_eq ~msg:"all journal dates remain visible" (App.model application).journal_outliner_rows
      [today; yesterday; oldest];
    check_eq ~msg:"pagination stops at the oldest journal" (sentinel ()) (-1)
  ) [ios_backend; kotlin_backend]

let journal_prefetches_before_reaching_its_loaded_end () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let today = List.init 32 (fun index ->
      journal_outline_row (string_of_int index) "today-page" "Journal block" "Today" 20260829 0) in
    let projection = { (empty_core_projection ()) with
      graph_name = Some "Lambda"; selected_graph_id = Some "lambda";
      outliner_rows = today; has_older_journals = true } in
    start application;
    send application (Model.ApplyCoreSnapshot projection);
    flush application;
    let renderer = Lui_app.runtime application in
    let window = descendant_with_identifier renderer (main_root renderer application) "outliner.window" in
    let report first last =
      dispatch application (Lui_protocol.VisibleRange (window, first, last));
      flush application in
    report 0 12;
    check_eq ~msg:"a distant history boundary needs no request" (App.model application).pending_effects [];
    report 10 22;
    check_eq ~msg:"prefetch starts with rows still below the viewport"
      (App.model application).pending_effects [Model.LoadOlderJournalsEffect 1];
    report 10 23;
    check_eq ~msg:"visible range updates coalesce with the in-flight request"
      (App.model application).pending_effects [Model.LoadOlderJournalsEffect 1]
  ) [ios_backend; kotlin_backend]

let downloaded_graph_rearms_initially_exhausted_journals () =
  List.iter (fun backend ->
    List.iter (fun expanded_snapshot ->
      let application = App.create (backend ()) in
      let today = journal_outline_row "today" "today-page" "Today block" "Today" 20260829 0 in
      let older = journal_outline_row "older" "older-page" "Older block" "Yesterday" 20260828 0 in
      let initial = { (empty_core_projection ()) with
        graph_name = Some "Lambda"; selected_graph_id = Some "lambda";
        outliner_rows = [today]; has_older_journals = false } in
      start application;
      let project projection = send application (Model.ApplyCoreSnapshot projection); flush application in
      project initial;
      let renderer = Lui_app.runtime application in
      let sentinel () = descendant_with_identifier renderer (main_root renderer application)
        "outliner.load-older-sentinel" in
      check_eq ~msg:"the pre-download journal has no history yet" (sentinel ()) (-1);
      send application (Model.ApplyGraphLoading true);
      project { initial with
        outliner_rows = (if expanded_snapshot then [today; older] else [today]);
        has_older_journals = not expanded_snapshot };
      check_eq ~msg:"pagination waits for download to finish" (sentinel ()) (-1);
      send application (Model.ApplyGraphLoading false);
      flush application;
      let marker = sentinel () in
      check ~msg:"downloaded history rearms pagination for the same graph" (marker <> -1);
      check_eq ~msg:"download preserves the current visible journal position"
        (App.model application).journal_outliner_rows [today];
      dispatch application (Lui_protocol.Appear marker);
      flush application;
      check_eq ~msg:"scrolling after download requests historical journals"
        (App.model application).pending_effects [Model.LoadOlderJournalsEffect 1];
      send application (Model.DequeueEffect 1);
      project { initial with outliner_rows = [today; older] };
      send application (Model.ResolveEffect (1, true, ""));
      flush application;
      check_eq ~msg:"the next page restores both downloaded journal days"
        (App.model application).journal_outliner_rows [today; older];
      check_eq ~msg:"pagination stops after all downloaded journals are visible" (sentinel ()) (-1)
    ) [false; true]
  ) [ios_backend; kotlin_backend]

let graph_switch_rearms_journal_pagination () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let row = journal_outline_row "today" "today-page" "Short" "Today" 20260829 0 in
    let projection graph_id = { (empty_core_projection ()) with
      graph_name = Some graph_id; selected_graph_id = Some graph_id;
      outliner_rows = [row]; has_older_journals = true } in
    start application;
    let project graph_id = send application (Model.ApplyCoreSnapshot (projection graph_id)); flush application in
    project "work";
    let renderer = Lui_app.runtime application in
    let sentinel () = descendant_with_identifier renderer (main_root renderer application)
      "outliner.load-older-sentinel" in
    let previous = sentinel () in
    check ~msg:"the outgoing graph has a pagination marker" (previous <> -1);
    project "lambda";
    let current = sentinel () in
    check ~msg:"switching graphs renews the marker even with equally short journals"
      (current <> -1 && current <> previous);
    send application (Model.ApplyGraphLoading true);
    flush application;
    check_eq ~msg:"opening storage suspends pagination from retained content" (sentinel ()) (-1);
    send application Model.LoadOlderJournals;
    flush application;
    check_eq ~msg:"late appearance events cannot paginate the graph being replaced"
      (App.model application).pending_effects [];
    send application (Model.ApplyGraphLoading false);
    flush application;
    let ready = sentinel () in
    check ~msg:"opening storage renews the visible pagination marker" (ready <> -1 && ready <> current);
    dispatch application (Lui_protocol.Appear ready);
    flush application;
    check_eq ~msg:"the selected graph can load older journals"
      (App.model application).pending_effects [Model.LoadOlderJournalsEffect 1]
  ) [ios_backend; kotlin_backend]

let journal_agenda_is_retained_across_navigation () =
  List.iter (fun (ios, backend) ->
    let app = App.create (backend ()) in
    let renderer = Lui_app.runtime app in
    let apply action = send app action; flush app in
    let graph_ids = ["work"; "notes"] in
    let graphs = List.map (fun id -> graph id id false true) graph_ids in
    let day = 20261123 in
    let task id page date =
      let millis = Int64.to_int (Dev_query.Date_time_util.journal_day_to_local_ms date) in
      `Assoc ["uuid", `String id; "page", `String page; "block", `Assoc [
          "uuid", `String id; "pageId", `String page; "title", `String id];
        "scheduled", `Int millis; "deadline", `Int millis] in
    let journal id =
      let row = journal_outline_row (id ^ "-journal") "today" "Journal" "Today" day 0 in
      { (empty_core_projection ()) with graph_name = Some id; selected_graph_id = Some id;
        graphs; outliner_rows = [row]; journal_outliner_rows = [row];
        journal_tasks = `Assoc ["graphId", `String id; "day", `Int day;
          "today", `List [task (id ^ "-overdue") "inbox" 20261122; task (id ^ "-due") "project" day];
          "upcoming", `List []; "all", `List [task (id ^ "-all-only") "project" 20260901]] } in
    let snapshot data = apply (Model.ApplyCoreSnapshot data) in
    let root = Lui_app.root_node app in
    let find parent id = descendant_with_identifier renderer parent id in
    let tap parent id = dispatch app (Lui_protocol.Press (find parent id)); flush app in
    let work = journal "work" in
    start app;
    snapshot work;
    apply (Model.ApplyLocalGraphIds graph_ids);
    check_eq ~msg:"Home keeps task query rows out of the outliner" (find root "journal-task.work-overdue") (-1);
    tap root "tab.bottom.tasks";
    check (find root "button.tasks.more" <> -1);
    tap root "tasks.menu.ungrouped";
    check (not (App.model app).tasks_view.group_by_page);
    tap root "tasks.menu.group-page";
    check (App.model app).tasks_view.group_by_page;
    tap root "tasks.menu.deadline";
    check_eq (App.model app).tasks_view.sort_tasks Model.DeadlineDate;
    tap root "tasks.menu.scheduled";
    tap root "tasks.menu.compact";
    check (App.model app).tasks_view.compact;
    tap root "tasks.menu.expanded";
    let all_chip = find root "tasks.tab.all" in
    tap root "tasks.tab.upcoming";
    check_eq (find root "tasks.tab.all") all_chip;
    check_eq (find root "tasks.menu.past") (-1);
    if ios then check (find root "tasks.window" <> -1);
    let chip_property section = property renderer (find root ("tasks.tab." ^ section)) in
    let chip_selected section = chip_property section Lui_protocol.Selected = Some (Lui_protocol.BoolValue true) in
    let chip_icon_color section =
      let glyph = descendant_with_node_kind renderer (find root ("tasks.tab." ^ section)) Lui_protocol.Icon in
      property_string renderer glyph Lui_protocol.ForegroundValue in
    check (chip_selected "upcoming");
    check (not (chip_selected "all"));
    check_eq (chip_icon_color "upcoming") "link";
    check_eq (chip_icon_color "all") "foreground";
    check_eq (chip_property "all" Lui_protocol.AccessibilityLabel) (Some (Lui_protocol.StringValue "All"));
    tap root "tasks.tab.all";
    let loading_window = find root "tasks.window" in
    if ios then check (loading_window <> -1);
    let refresh_id = match List.find_map (function
      | Model.NodePropertyEffect (id, "journal-tasks.refresh", _) -> Some id
      | _ -> None) (App.model app).pending_effects with
      | Some id -> id
      | None -> fail "Expected All to load its task projection" in
    apply (Model.DequeueEffect refresh_id);
    snapshot work;
    apply (Model.ResolveEffect (refresh_id, true, ""));
    if ios then
      check_eq ~msg:"keep the SwiftUI list window mounted while All loads"
        (find root "tasks.window") loading_window;
    check (chip_selected "all");
    check (not (chip_selected "upcoming"));
    check_eq (chip_icon_color "all") "link";
    check_eq (chip_icon_color "upcoming") "foreground";
    check_eq (find root "tasks.menu.past") (-1);
    let all_group = Journal_task_dates.task_group_key "all" "project" in
    let all_task () = find root "journal-task.work-all-only" in
    check (find root all_group <> -1);
    check_eq (all_task ()) (-1);
    tap root all_group;
    check (all_task () <> -1);
    tap root all_group;
    check_eq (all_task ()) (-1);
    let group_enabled () = property renderer (find root all_group) Lui_protocol.Enabled <> Some (Lui_protocol.BoolValue false) in
    tap root "tasks.menu.select";
    check (App.model app).tasks_selection_mode;
    check (group_enabled ());
    tap root all_group;
    check (all_task () <> -1);
    check (not (group_enabled ()));
    let task_row = descendant_with_extension renderer app (all_task ()) "outliner-block-row" in
    check (task_row <> -1);
    dispatch app (Lui_protocol.ExtensionEvent (task_row, "outliner-block-row", "toggle-selection",
      Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "work-all-only")));
    flush app;
    check (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
      Yojson.Basic.Util.member "type" (Yojson.Basic.from_string payload) = `String "toggleBlockSelection"
      | _ -> false) (App.model app).pending_effects);
    let selection = (App.model app).pending_effects |> List.find_map (function
      | Model.EditorOutlinerEventEffect (id, _) -> Some id | _ -> None) in
    let id = Option.get selection in
    apply (Model.DequeueEffect id);
    apply (Model.ResolveEffect (id, true, ""));
    apply (Model.PerformOutlinerToolbarAction "unselect");
    tap root all_group;
    check_eq (all_task ()) (-1);
    tap root "tasks.tab.today";
    check (chip_selected "today");
    check_eq (all_task ()) (-1);
    check (find root "tasks.menu.past" <> -1);
    let pane () = find root "screen.tasks" in
    let group = Journal_task_dates.task_group_key "today" "project" in
    let overdue () = find (pane ()) "journal-task.work-overdue" in
    let due () = find (pane ()) "journal-task.work-due" in
    let heading () = find (pane ()) group in
    let original_heading = heading () and original_overdue = overdue () in
    check (original_heading <> -1 && original_overdue <> -1 && due () <> -1);
    let date_color id = property_string renderer (find (pane ()) ("journal-task." ^ id)) Lui_protocol.ForegroundValue in
    check_eq (date_color "deadline.work-overdue") "deadline-overdue";
    check_eq (date_color "scheduled.work-overdue") "muted-foreground";
    check_eq (date_color "deadline.work-due") "muted-foreground";
    tap (pane ()) group;
    check_eq ~msg:"collapsing a page hides its tasks" (due ()) (-1);
    check_eq ~msg:"another page keeps its task mounted" (overdue ()) original_overdue;
    let page = {Model.uuid = "other-page"; title = "Project"; page_journal_day = None} in
    snapshot {work with
      sidebar = {(empty_sidebar_projection ()) with selected_page = Some page};
      outliner_rows = [outline_row "project-block" "Project"]; journal_tasks = `Null};
    check_eq ~msg:"a page snapshot without tasks keeps the task list" (heading ()) original_heading;
    snapshot work;
    tap root "tab.bottom.home";
    check_eq (App.model app).destination Model.JournalsDestination;
    check_eq (find root "journal-task.work-overdue") (-1);
    tap root "tab.bottom.tasks";
    check (overdue () <> -1);
    check_eq ~msg:"Tasks remembers collapsed pages when reopened" (due ()) (-1);
    apply (Model.ApplyGraphLoading true);
    let notes = journal "notes" in
    snapshot {notes with journal_tasks = work.journal_tasks};
    check_eq ~msg:"a provisional graph snapshot cannot show another graph's tasks"
      (App.model app).journal_tasks `Null;
    snapshot notes;
    apply (Model.ApplyGraphLoading false);
    check_eq (Model.journal_task_disclosed_groups (App.model app)) [];
    check_eq (overdue ()) (-1);
    snapshot work;
    check_eq (Model.journal_task_disclosed_groups (App.model app)) [group];
    let failure = `Assoc (["error", `Bool true; "retained", `Bool true] @
      Yojson.Basic.Util.to_assoc work.journal_tasks) in
    snapshot {work with journal_tasks = failure};
    let retry () = find (pane ()) "journal-tasks.retry" in
    check (retry () <> -1 && overdue () <> -1);
    tap (pane ()) "journal-tasks.retry";
    let retry_id = List.find_map (function
      | Model.NodePropertyEffect (id, "journal-tasks.refresh", _) -> Some id
      | _ -> None) (App.model app).pending_effects in
    let id = match retry_id with Some id -> id | None -> fail "Expected task retry to enqueue a query" in
    apply (Model.DequeueEffect id);
    snapshot work;
    apply (Model.ResolveEffect (id, true, ""));
    check_eq (retry ()) (-1);
    check_eq (due ()) (-1)
  ) [true, ios_backend; false, kotlin_backend]

let tasks_sort_by_status_uses_configured_order () =
  let todo, done_ = match Model.built_in_task_statuses () with
    | _ :: todo :: _ :: _ :: done_ :: _ -> todo, done_
    | _ -> fail "Missing built-in task statuses" in
  let custom uuid title = task_status uuid None title None None None in
  let waiting = custom "waiting" "Waiting" in
  let tasks =
    let task ?(status = `Null) uuid page scheduled =
      `Assoc ["uuid", `String uuid; "page", `String page; "scheduled", `Int scheduled;
        "block", `Assoc ["uuid", `String uuid; "pageId", `String page;
          "title", `String uuid; "status", status]] in
    let status (choice : Model.task_status) =
      `Assoc ["uuid", `String choice.uuid; "title", `String choice.title;
         "ident", Option.fold ~none:`Null ~some:(fun ident -> `String ident) choice.ident] in
    let legacy_todo = status {todo with uuid = "legacy-todo"} in
    `List [task ~status:(status done_) "done" "A" 1;
      task ~status:legacy_todo "todo-later" "A" 5;
      task ~status:(status todo) "todo-earlier" "A" 2;
      task ~status:(status waiting) "waiting" "A" 4;
      task "missing" "A" 1;
      task ~status:(status (custom "paused" "Paused")) "paused" "B" 1;
      task ~status:(status (custom "blocked" "Blocked")) "blocked" "B" 6] in
  let agenda = `Assoc ["today", tasks; "upcoming", tasks; "all", tasks] in
  let projection = { (empty_core_projection ()) with selected_graph_id = Some "work";
    graph_name = Some "Work"; journal_tasks = agenda; task_statuses = [todo; waiting; done_] } in
  List.iter (fun backend ->
    let app = App.create (backend ()) in
    start app;
    let apply action = send app action; flush app in
    apply (Model.ApplyCoreSnapshot projection);
    let renderer = Lui_app.runtime app and root = Lui_app.root_node app in
    let find = descendant_with_identifier renderer root in
    let tap id = dispatch app (Lui_protocol.Press (find id)); flush app in
    let rec rendered_tasks node =
      let identifier = property_string renderer node Lui_protocol.AccessibilityIdentifier in
      let prefix = "journal-task." in
      if String.starts_with ~prefix identifier then
        [String.sub identifier (String.length prefix) (String.length identifier - String.length prefix)]
      else List.concat_map rendered_tasks (children renderer node) in
    let order () = rendered_tasks (find "screen.tasks") in
    tap "tab.bottom.tasks";
    tap "tasks.menu.status";
    check_eq (App.model app).tasks_view.sort_tasks Model.Status;
    check (property_bool renderer (find "tasks.menu.status") Lui_protocol.Selected);
    check_eq ~msg:"page sorting still controls the order of groups" (order ())
      ["todo-earlier"; "todo-later"; "waiting"; "done"; "missing"; "blocked"; "paused"];
    tap "tasks.menu.ungrouped";
    let expected = ["todo-earlier"; "todo-later"; "waiting"; "done"; "blocked"; "paused"; "missing"] in
    check_eq (order ()) expected;
    tap "tasks.tab.upcoming";
    check_eq (order ()) expected;
    tap "tasks.tab.all";
    check_eq (order ()) expected;
    apply (Model.ApplyCoreSnapshot {projection with task_statuses = [waiting; todo; done_]});
    check_eq ~msg:"changing only the status catalog reorders visible tasks" (order ())
      ["waiting"; "todo-earlier"; "todo-later"; "done"; "blocked"; "paused"; "missing"]
  ) [ios_backend; kotlin_backend]

let journal_task_results_edit_and_select_the_source_block () =
  List.iter (fun (ios, backend) ->
    let app = App.create (backend ()) in
    let uuid = "agenda-task" in
    let agenda title = `Assoc ["day", `Int 20261123; "today", `List [`Assoc ["uuid", `String uuid; "block", `Assoc [
        "uuid", `String uuid; "title", `String title; "pageId", `String "source"; "isTask", `Bool true]]]] in
    let today = journal_outline_row "today-note" "today" "Note" "Today" 20261123 0 in
    let normal = journal_outline_row uuid "source" "Task" "Yesterday" 20261122 0 in
    let projection = { (empty_core_projection ()) with selected_graph_id = Some "test-graph";
      graph_name = Some "Test"; outliner_rows = [today; normal]; journal_outliner_rows = [today; normal];
      journal_tasks = agenda "Task" } in
    let apply data = send app (Model.ApplyCoreSnapshot data); flush app in
    let runtime = Lui_app.runtime app and root = Lui_app.root_node app in
    let find id = descendant_with_identifier runtime root id in
    let row () = find ("journal-task." ^ uuid) in
    let trigger name =
      let _ = ios in
      let identifier = "outliner-block-row" in
      let node = descendant_with_extension runtime app (row ()) identifier in
      check ~msg:"agenda uses the native block event target" (node <> -1);
      dispatch app (Lui_protocol.ExtensionEvent (node, identifier, name,
        Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue uuid)));
      flush app in
    let editing_node parent = descendant_with_extension runtime app parent "outliner-editor" in
    start app;
    apply projection;
    dispatch app (Lui_protocol.Press (find "tab.bottom.tasks"));
    flush app;
    trigger "edit";
    check ~msg:"tapping an agenda task sends an edit request for the original UUID"
      (List.exists (function Model.TapOutlinerBlockEffect (_, id) -> id = uuid | _ -> false)
        (App.model app).pending_effects);
    check_eq ~msg:"tapping the task title keeps the journal open" (App.model app).app_navigation_path [];
    let editing = Some {Model.editing_uuid = uuid; editing_is_task = None; editing_title = "Draft"; caret_utf16_offset = 3} in
    let active = {projection with projection_outliner_editing = editing} in
    apply active;
    let editor = editing_node (row ()) in
    check ~msg:"editing opens in the clicked result" (editor <> -1);
    check_eq ~msg:"the duplicate source row stays in read mode"
      (editing_node (find ("outliner.entry." ^ uuid))) (-1);
    if ios then begin
      let anchor parent =
        let node = descendant_with_extension runtime app parent "outliner-block-row" in
        match extension_property app node "payload" with
        | Some (Lui_protocol.StringValue json) -> Yojson.Basic.Util.member "scrollAnchorID" (Yojson.Basic.from_string json)
        | _ -> `Null in
      check_eq ~msg:"the agenda task has its own scroll anchor occurrence"
        (anchor (row ())) (`String ("journal-task." ^ uuid ^ "/" ^ uuid));
      check_eq ~msg:"the source task has its own scroll anchor occurrence"
        (anchor (find ("outliner.entry." ^ uuid))) (`String uuid)
    end;
    check ~msg:"the scoped Task editor retains the date toolbar"
      (find "button.outliner.editor.scheduled" <> -1 && find "button.outliner.editor.deadline" <> -1);
    apply {active with journal_tasks = agenda "Updated task"};
    check_eq ~msg:"updates to the agenda data keep the inline editor mounted" (editing_node (row ())) editor;
    apply projection;
    check_eq ~msg:"leaving a result editor releases its edit scope" (App.model app).outliner_edit_scope None;
    trigger (if ios then "long-press" else "drag-start");
    check ~msg:"long-press starts normal block selection"
      (List.exists (function Model.LongPressOutlinerBlockEffect (_, id) -> id = uuid | _ -> false)
        (App.model app).pending_effects);
    let selected = {projection with projection_outliner_selected_block_ids = [uuid]} in
    let scheduled () = find "button.outliner.selection.scheduled" in
    let deadline () = find "button.outliner.selection.deadline" in
    apply selected;
    check ~msg:"ordinary selections hide date actions" (scheduled () = -1 && deadline () = -1);
    check ~msg:"ordinary selections still expose Status"
      (find "button.outliner.selection.status" <> -1);
    let targets = [uuid] in
    apply {selected with projection_outliner_selected_block_ids = [uuid; "ordinary-block"];
      projection_outliner_selected_task_block_ids = targets};
    check ~msg:"mixed selections expose both date actions"
      (scheduled () <> -1 && deadline () <> -1);
    List.iter (fun (field, image, button) ->
      check_eq (property_string runtime button Lui_protocol.InlineIconName) ("app:" ^ image);
      dispatch app (Lui_protocol.Press button);
      flush app;
      check ~msg:"the date editor captures only the selected Tasks"
        (Option.exists (fun (editor : Model.task_date_editor) ->
          editor.task_date_targets = targets && editor.task_date_field = field)
          (App.model app).task_date_editor);
      send app Model.CloseTaskDates;
      flush app)
      ["scheduled", "calendar", scheduled (); "deadline", "deadline", deadline ()]
  ) [true, ios_backend; false, kotlin_backend]

let task_view_changes_settle_the_editor_and_respect_selection () =
  let task = `Assoc ["uuid", `String "task"; "block", `Assoc ["pageId", `String "page"];
    "past", `Bool true] in
  let editing = Some {Model.editing_uuid = "task"; editing_is_task = Some true;
    editing_title = "Draft"; caret_utf16_offset = 2} in
  let current = { (Model.initial ()) with destination = Model.TasksDestination;
    outliner_editing = editing; outliner_edit_scope = Some ("journal-task.task", "task");
    journal_tasks = `Assoc ["today", `List [task]; "upcoming", `List []] } in
  let upcoming = {current.tasks_view with tab = Model.TasksUpcoming} in
  let update model options = Model.update model (Model.SetTasksView options) in
  List.iter (fun options ->
    let updated = update current options in
    check_eq updated.outliner_edit_scope None;
    check_eq updated.outliner_editing None;
    check (List.exists (function Model.CancelOutlinerEditingEffect _ -> true | _ -> false)
      updated.pending_effects))
    [upcoming; {current.tasks_view with show_past = false}];
  let selecting = {current with outliner_selected_block_ids = ["task"]} in
  check_eq (update selecting upcoming) selecting;
  let selecting = Model.update {current with outliner_editing = None} (Model.ToggleOutlinerSelection "task") in
  check_eq ~msg:"switching tabs cannot race an in-flight selection"
    (update selecting upcoming) selecting

let older_journals_only_appear_at_the_journal_root () =
  let available =
    {
      (Model.initial ()) with
      Model.selected_graph = Some "Work";
      has_older_journals = true;
    }
  in
  let selected_page =
    {
      available with
      Model.selected_page =
        Some { Model.uuid = "page-a"; title = "Page"; page_journal_day = None};
    }
  in
  let nested =
    {
      available with
      Model.node_routes = [ node_projection "node-a" "page-a" "Node" [] [] ];
      app_navigation_path = [ Model.NodeRoute "node-a" ];
    }
  in
  check ~msg:"older journals appear at the journal root"
    (View_base.older_journals_visible_ available);
  check ~msg:"older journals hide on selected pages"
    (not (View_base.older_journals_visible_ selected_page));
  check ~msg:"older journals hide on nested routes"
    (not (View_base.older_journals_visible_ nested))

let journal_section_markers_preserve_boundaries_and_stable_pages () =
  let unsectioned =
    {
      (journal_outline_row "draft" "" "Draft" "" 0 0) with
      Model.journal_title = None;
      journal_day = None;
    }
  in
  let first_root =
    journal_outline_row "day-a-root" "page-a" "First" "August 27th" 20260827
      0
  in
  let first_child =
    journal_outline_row "day-a-child" "page-a" "Child" "August 27th"
      20260827 1
  in
  let second_root =
    journal_outline_row "day-b-root" "page-b" "Second" "August 28th"
      20260828 0
  in
  let markers =
    Model.journal_section_markers
      [ unsectioned; first_root; first_child; second_root ]
  in
  check_eq ~msg:"only the first row of each journal starts a section"
    (List.map (fun marker -> marker.Model.block_id) markers)
    [ "day-a-root"; "day-b-root" ];
  check_eq ~msg:"journal navigation keeps the page identity"
    (List.map (fun marker -> marker.Model.page_id) markers)
    [ "page-a"; "page-b" ];
  check_eq ~msg:"only later journal sections receive a divider"
    (List.map (fun marker -> marker.Model.has_divider) markers)
    [ false; true ]

let journal_section_markers_recompute_after_row_splices () =
  let day_a =
    journal_outline_row "day-a" "page-a" "A" "August 27th" 20260827 0
  in
  let day_b =
    journal_outline_row "day-b" "page-b" "B" "August 28th" 20260828 0
  in
  let day_c =
    journal_outline_row "day-c" "page-c" "C" "August 29th" 20260829 0
  in
  let initial =
    Model.update (Model.initial ())
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           graph_name = Some "Work";
           selected_graph_id = Some "graph-a";
           has_older_journals = true;
           outliner_rows = [ day_a; day_c ];
         })
  in
  let splice =
    {
      Model.splice_start = Some 1;
      after_block_id = None;
      before_block_id = None;
      delete_count = 0;
      splice_rows = [ day_b ];
    }
  in
  let updated =
    Model.update initial
      (Model.ApplyCoreSnapshot
         {
           (empty_core_projection ()) with
           is_outliner_patch = true;
           outliner_row_splices = [ splice ];
         })
  in
  check_eq ~msg:"splice application recomputes all journal boundaries"
    (List.map (fun marker -> marker.Model.page_id)
       updated.outliner_section_markers)
    [ "page-a"; "page-b"; "page-c" ];
  check_eq ~msg:"inserted sections keep exactly one divider per boundary"
    (List.map (fun marker -> marker.Model.has_divider)
       updated.outliner_section_markers)
    [ false; true; true ];
  check_eq ~msg:"outliner patches preserve the selected graph"
    updated.selected_graph_id (Some "graph-a");
  check_eq ~msg:"outliner patches preserve the graph title"
    updated.selected_graph (Some "Work");
  check ~msg:"outliner patches preserve journal pagination state"
    updated.has_older_journals

let journal_test_year () = Cache_model.journal_day_for_ms (Session_types.now_ms ()) / 10000

let journal_date_headings_open_their_page_on_both_hosts () =
  List.iter (fun backend ->
    let application = App.create backend in
    start application;
    send application (Model.ApplyCoreSnapshot {
      (empty_core_projection ()) with
      selected_graph_id = Some "test-graph";
      outliner_rows = [journal_outline_row "day" "journal-page" "Entry" "October 21st" 20261021 0] });
    flush application;
    let renderer = Lui_app.runtime application in
    let heading = descendant_with_identifier renderer (main_root renderer application)
      "button.journal.journal-page" in
    check ~msg:"the journal date is visible" (heading <> -1);
    check_eq ~msg:"journal date buttons satisfy the native accessible-name contract"
      (property_string renderer heading Lui_protocol.AccessibilityLabel)
      "Open Oct 21st, 2026";
    dispatch application (Lui_protocol.Press heading);
    flush application;
    check_eq ~msg:"the date opens its journal page on each native host"
      (App.model application).pending_effects [Model.OpenAppNodeEffect (1, "journal-page")])
    [ios_backend (); kotlin_backend ()]

let discussion_rows_align_with_task_dates () =
  let status = Model.task_status "todo" "logseq.property/status.todo" "Todo" "Todo" in
  let priority = Model.task_status "high" "logseq.property/priority.high" "High" "High" in
  let task id depth = {
    (journal_outline_row id "journal-page" "Task" "Oct 21st, 2026" 20261021 depth) with
    row_status = Some status;
    row_priority = Some priority;
    row_task_dates_json = Printf.sprintf
      {|{"ownerUuid":"%s","properties":[{"attr":"logseq.property/scheduled","title":"Scheduled","text":"Oct 21"}]}|} id;
    row_metadata_json =
      {|{"reactions":[{"id":"+1","count":1}],"commentThreads":[{"id":"thread","comments":[{"id":"comment","text":"Looks good"}]}]}|};
  } in
  List.iter (fun (backend, inset) ->
    let application = App.create (backend ()) in
    start application;
    send application (Model.ApplyCoreSnapshot {
      (empty_core_projection ()) with
      selected_graph_id = Some "test-graph";
      outliner_rows = [task "parent-task" 0; task "child-task" 1];
    });
    flush application;
    let runtime = Lui_app.runtime application in
    let root = main_root runtime application in
    let padding identifier =
      let parent = parent_with_child_identifier runtime root identifier in
      check ~msg:identifier (parent <> -1);
      property_int runtime parent Lui_protocol.PaddingLeft in
    List.iteri (fun depth id ->
      let discussion = descendant_with_identifier runtime root ("discussion.inline." ^ id) in
      check ~msg:"The comment toggle is part of the discussion row"
        (descendant_with_identifier runtime discussion ("comments.toggle." ^ id) <> -1);
      let date_padding = padding ("properties." ^ id) in
      check_eq ~msg:"Task dates follow the block depth" date_padding (inset + depth * 22);
      check_eq ~msg:"Reactions and comments use the same inset as task dates"
        (padding ("discussion.inline." ^ id)) date_padding)
      ["parent-task"; "child-task"])
    [ios_backend, 24; kotlin_backend, 30]

let notification_time_uses_local_date_and_time () =
  let model = { (Model.initial ()) with Model.language = "en" } in
  let now = 1795600000. in
  let expect seconds include_year =
    let local = Unix.localtime (float_of_int seconds) in
    let clock = Printf.sprintf "%02d:%02d" local.Unix.tm_hour local.tm_min in
    let year = if include_year then Printf.sprintf ", %d" (local.tm_year + 1900) else "" in
    check_eq (View_collaboration.notification_datetime ~now model (seconds * 1000))
      (Printf.sprintf "Nov %d%s %s" local.tm_mday year clock) in
  expect 1795600000 false;
  expect 1795392000 false;
  expect 1764009600 true

let notifications_filter_month_and_preserve_read_history () =
  let item id age =
    let time = Session_types.now_ms () - age * 86_400_000 in
    `Assoc ["id", `String id; "target", `String "test-block"; "createdAt", `Int time] in
  let recent = item "recent" 20 and older = item "older" 270 and archived = item "archived" 420 in
  let model = { (Model.initial ()) with
    Model.selected_graph_id = Some "test-graph";
    collaboration = `Assoc ["account", `String "member"; "inbox", `List [recent; older; archived]] } in
  check_eq (Model.notification_items model) [recent];
  let show_all = Model.update model Model.ToggleRecentNotifications in
  check_eq (Model.notification_items show_all) [recent; older];
  (match show_all.pending_effects with
   | [Model.PersistUISessionEffect (_, session)] ->
     let restored = Model.update model (Model.RestoreUISession session) in
     check_eq (Model.notification_items restored) [recent; older]
   | _ -> Alcotest.fail "Changing the notification filter must save it immediately");
  let older_read = Model.update show_all (Model.ReadNotification "older") in
  let recent_only = Model.update older_read Model.ToggleRecentNotifications in
  let all_read = Model.update recent_only Model.ReadAllNotifications in
  let widened = Model.update all_read Model.ToggleRecentNotifications in
  check_eq (Model.notification_count widened) 0

let localized_calendar_dates () =
  let format language day = Localization.journal_date ~language ~system_language:"en" ~current_year:2026 day in
  check_eq (format "zh-CN" 20260101) ("1月1日", "星期四");
  check_eq (format "zh-CN" 20260102) ("1月2日", "星期五");
  check_eq (format "zh-CN" 20251231) ("2025年12月31日", "星期三");
  check_eq (format "zh-CN" 20271231) ("2027年12月31日", "星期五");
  check_eq (format "en" 20251231) ("Dec 31, 2025", "Wed");
  check_eq (format "en" 20260101) ("Jan 1", "Thu");
  check_eq (format "nb-NO" 20251231) ("31. des. 2025", "ons.");
  check_eq (format "pt-BR" 20251231) ("31 de dez. de 2025", "qua.");
  check_eq (format "pt-PT" 20251231) ("31/12/2025", "quarta");
  check_eq (format "ar" 20251231) ("٣١ ديسمبر ٢٠٢٥", "الأربعاء");
  check_eq (format "fa" 20251231) ("۳۱ دسامبر ۲۰۲۵", "چهارشنبه")

let journal_titles_follow_the_graph_format () =
  List.iter (fun backend ->
    let app = App.create (backend ()) in
    start app;
    let row = journal_outline_row "entry" "journal-page" "Entry" "Nov 23rd, 2026" 20261123 0 in
    let empty : Model.sidebar_page = {uuid = "empty-day"; title = "Nov 22nd, 2025"; page_journal_day = None} in
    let projection = {(empty_core_projection ()) with selected_graph_id = Some "test-graph";
      outliner_rows = [row]; empty_journals = [empty, 20251122]} in
    let apply projection = send app (Model.ApplyCoreSnapshot projection); flush app in
    apply projection;
    send app (Model.ChooseSettingsLanguage "zh-CN");
    flush app;
    let renderer = Lui_app.runtime app in
    let root = main_root renderer app in
    let check_heading id title =
      let heading = descendant_with_identifier renderer root ("button.journal." ^ id) in
      check (heading <> -1);
      check_eq (descendant_count_with_property_string renderer heading Lui_protocol.TextValue title) 1;
      check_eq (property_string renderer heading Lui_protocol.AccessibilityLabel) ("打开 " ^ title) in
    check_heading "journal-page" "Nov 23rd, 2026";
    check_heading "empty-day" "Nov 22nd, 2025";
    let projection = {projection with journal_title_format = Some "yyyy-MM-dd EEEE"} in
    let title = "2026-11-23 Monday" in
    apply projection;
    check_heading "journal-page" title;
    check_heading "empty-day" "2025-11-22 Saturday";
    let heading = descendant_with_identifier renderer root "button.journal.journal-page" in
    dispatch app (Lui_protocol.Press heading);
    flush app;
    let routes = Model.app_node_routes (App.model app) in
    check_eq (List.map (fun (route : Model.node_projection) -> route.node_journal_day) routes) [Some 20261123];
    apply {projection with node_routes = routes};
    let detail = descendant_with_identifier renderer (Lui_app.root_node app) "layout.node.title" in
    let heading = descendant_with_identifier renderer detail "title.node" in
    check_eq (property_string renderer heading Lui_protocol.TextValue) title;
    check_eq (View_base.active_node_title (App.model app)) title;
    let updated_format = "EEE, dd-MM-yyyy" in
    apply {projection with node_routes = routes; journal_title_format = Some updated_format};
    check_eq (property_string renderer heading Lui_protocol.TextValue) "Mon, 23-11-2026";
    check_eq (View_base.active_node_title (App.model app)) "Mon, 23-11-2026")
    [ios_backend; kotlin_backend]

let android_blank_space_uses_journal_edges_and_explicit_caret_offsets () =
  let application = App.create (kotlin_backend ()) in
  start application;
  let first = journal_outline_row "first" "page" "First" "December 15th" 20261215 0 in
  let last = journal_outline_row "last" "page" "Last 📝" "December 15th" 20261215 0 in
  send application (Model.ApplyCoreSnapshot {
    (empty_core_projection ()) with selected_graph_id = Some "test-graph";
    outliner_rows = [first; last] });
  flush application;
  let image = {(outline_row "image" "") with is_asset = true} in
  let model = { (App.model application) with outliner_rows = [first; image; last] } in
  let anchor = ref None in
  let move selected command = View_outliner.keyboard_move
    {model with outliner_selected_block_ids = selected} anchor command "" 0 in
  let selection ids = Some (Model.SelectOutlinerBlocks ids) in
  check_eq (move ["last"] "extendUp") (selection ["image"; "last"]);
  check_eq (move ["image"; "last"] "extendUp") (selection ["first"; "image"; "last"]);
  check_eq (move ["first"; "image"; "last"] "extendDown") (selection ["image"; "last"]);
  check_eq (move ["image"; "last"] "unselect") (Some (Model.KeyboardEdit ("last", -1)));
  check_eq (move ["last"] "selectAll") (selection ["first"; "image"; "last"]);
  let surface = extension_node application "outliner-blank-space" in
  check ~msg:"the journal has a native blank-space surface" (surface <> -1);
  check_eq ~msg:"extensions receive no unsupported standard grow property"
    (property (Lui_app.runtime application) surface Lui_protocol.GrowValue) None;
  let edges = match extension_property application surface "edges" with
    | Some (Lui_protocol.StringValue value) -> Yojson.Basic.from_string value
    | _ -> `Null in
  check_eq ~msg:"journal mode supplies the actual first and last block IDs" edges
    (`List [`Assoc ["first", `String "first"; "last", `String "last"]]);
  List.iter (fun (edge, uuid, caret) ->
    let values = Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue uuid)
      |> Lui_protocol.String_map.add "edge" (Lui_protocol.StringValue edge) in
    dispatch application (Lui_protocol.ExtensionEvent (surface, "outliner-blank-space", "edit", values));
    flush application;
    check ~msg:("blank-space " ^ edge ^ " reaches the editor with its UTF-16 offset")
      (List.exists (function
        | Model.EditorOutlinerEventEffect (_, payload) ->
          let open Yojson.Basic.Util in
          let value = Yojson.Basic.from_string payload in
          member "type" value = `String "tapBlock" && member "uuid" value = `String uuid
          && member "caretUTF16Offset" value = `Int caret
        | _ -> false) (App.model application).pending_effects)
  ) ["first", "first", 0; "last", "last", 7];
  let key json =
    let values = Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue json) in
    dispatch application (Lui_protocol.ExtensionEvent (surface, "outliner-blank-space", "keyboard", values));
    flush application in
  key {|{"command":"read"}|};
  let request = List.find_map (function
    | Model.DocumentTitlesEffect (id, ["first";"last"]) -> Some id
    | _ -> None) (App.model application).pending_effects |> Option.get in
  let reply () =
    send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
      selected_graph_id = Some "test-graph"; is_outliner_content_patch = true;
      document_result = Some (request, {|[["first","First"],["last","Last 📝"]]|}) });
    flush application in
  reply ();
  check (match extension_property application surface "document" with
     | Some (Lui_protocol.StringValue text) -> Yojson.Basic.from_string text =
        `List [`List [`String "first"; `String "First"]; `List [`String "last"; `String "Last 📝"]]
     | _ -> false);
  key {|{"command":"release"}|};
  reply ();
  check_eq (extension_property application surface "document") (Some (Lui_protocol.StringValue ""));
  key {|{"command":"up","source":"last"}|};
  check (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
    (match Rpc_wire.outliner_message payload with
     | Ok (Outliner_state.Select_blocks ["first"]) -> true | _ -> false)
    | _ -> false) (App.model application).pending_effects)

let journal_home_keeps_first_day_viewport_and_later_block_items_flat () =
  let application = App.create (ios_backend ()) in
  let day_a =
    journal_outline_row "day-a" "page-a" "A" "August 27th" 20260827 0
  in
  let day_b =
    journal_outline_row "day-b" "page-b" "B" "August 28th" 20260828 0
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "test-graph";
         outliner_rows = [ day_a; day_b ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let horizontal_inset =
    descendant_with_identifier renderer root
      "layout.outliner.horizontal-inset"
  in
  let first_heading =
    descendant_with_identifier renderer root "button.journal.page-a"
  in
  let second_heading =
    descendant_with_identifier renderer root "button.journal.page-b"
  in
  let first_section =
    descendant_with_identifier renderer outliner "outliner.window"
  in
  let first_entry =
    descendant_with_identifier renderer outliner "outliner.entry.day-a"
  in
  let second_entry =
    descendant_with_identifier renderer outliner "outliner.entry.day-b"
  in
  let first_entry_children = children renderer first_entry in
  let first_block =
    descendant_with_identifier renderer first_entry "outliner.block.day-a"
  in
  let heading_children = children renderer first_heading in
  let heading_surface =
    if heading_children = [] then -1 else List.nth heading_children 0
  in
  let heading_surface_children =
    if heading_surface = -1 then [] else children renderer heading_surface
  in
  let heading_top_space =
    if heading_surface_children = [] then -1
    else List.nth heading_surface_children 0
  in
  let heading_content =
    if List.length heading_surface_children < 2 then -1
    else List.nth heading_surface_children 1
  in
  check_eq
    ~msg:"journal content is inset inside the full-width scroll surface"
    (property_int renderer first_entry Lui_protocol.PaddingHorizontal)
    8;
  check_eq ~msg:"the scroll indicator reaches the screen edge"
    (property_int renderer horizontal_inset Lui_protocol.PaddingHorizontal)
    (-1);
  check_eq ~msg:"the native virtual list does not add vertical padding"
    (property_int renderer outliner Lui_protocol.PaddingValue)
    (-1);
  check ~msg:"the first journal heading is visible" (first_heading <> -1);
  check ~msg:"the second journal heading is visible" (second_heading <> -1);
  check_eq
    ~msg:"journal headings announce their title"
    (descendant_count_with_property_string renderer heading_content Lui_protocol.TextValue "Aug 27th, 2026")
    1;
  check ~msg:"the first day's row stays inside the virtualized collection"
    (descendant_with_identifier renderer outliner "outliner.block.day-a"
    <> -1);
  check ~msg:"the second day's row stays inside the virtualized collection"
    (descendant_with_identifier renderer outliner "outliner.block.day-b"
    <> -1);
  check_eq ~msg:"journal rows share one bounded native row source"
    (node renderer first_section)
    (Some Lui_protocol.ListContainer);
  check_eq ~msg:"later journal blocks keep independent lazy entries"
    (node renderer second_entry)
    (Some Lui_protocol.Column);
  check_eq ~msg:"the first block entry owns the journal heading"
    (List.nth first_entry_children 0) first_heading;
  check_eq ~msg:"the journal block follows its heading in one lazy item"
    (descendant_with_identifier renderer (List.nth first_entry_children 1) "outliner.block.day-a") first_block;
  let metadata = Lui_protocol.data_attrs_decode
    (property_string renderer first_section Lui_protocol.DataAttrs) in
  check_eq ~msg:"the native collection fills the viewport after the first journal"
    (List.assoc "data-first-section-count" metadata) "2";
  check_eq ~msg:"viewport retention leaves room for native chrome"
    (List.assoc "data-first-section-inset" metadata) "136";
  check_eq ~msg:"later journal blocks use their intrinsic height"
    (property_string renderer second_entry
       Lui_protocol.ContainerRelativeFrameValue)
    "<missing>";
  check_eq ~msg:"journal headings render their native heading content"
    (node renderer first_heading)
    (Some Lui_protocol.Box);
  check ~msg:"journal heading containers retain their navigation action"
    (property_bool renderer first_heading Lui_protocol.PressEnabled);
  check_eq ~msg:"the interactive heading row does not add a native inset"
    (property_int renderer first_heading Lui_protocol.PaddingValue)
    0;
  check_eq ~msg:"journal heading spacing is owned by one intrinsic surface"
    (if heading_surface = -1 then None else node renderer heading_surface)
    (Some Lui_protocol.Box);
  check_eq ~msg:"journal titles keep main's inner horizontal inset"
    (property_int renderer heading_surface Lui_protocol.PaddingHorizontal)
    8;
  check_eq ~msg:"journal titles keep their bottom inset separate from top spacing"
    (property_int renderer (List.nth heading_surface_children 2) Lui_protocol.HeightValue)
    20;
  check_eq ~msg:"journal titles express their extra top inset as layout"
    (if heading_top_space = -1 then None
     else node renderer heading_top_space)
    (Some Lui_protocol.Box);
  check_eq
    ~msg:"the first journal title uses only the list's top inset"
    (property_int renderer heading_top_space Lui_protocol.HeightValue)
    0;
  let second_surface = List.hd (children renderer second_heading) in
  check_eq ~msg:"later journal titles retain balanced spacing below the divider"
    (property_int renderer (List.hd (children renderer second_surface)) Lui_protocol.HeightValue)
    26;
  let heading_text = descendant_with_node_kind renderer heading_content Lui_protocol.Heading in
  check_eq ~msg:"journal titles retain semantic heading typography"
    (if heading_text = -1 then None else node renderer heading_text)
    (Some Lui_protocol.Heading);
  check_eq ~msg:"journal titles map main's title2 scale"
    (property_int renderer heading_text Lui_protocol.HeadingLevel)
    3;
  check ~msg:"the loaded journal graph renders the journal pane"
    (descendant_with_identifier renderer root "pane.journals"
    <> -1);
  check_eq ~msg:"later journal sections render main's native divider"
    (descendant_count_with_identifier renderer root "journal.divider")
    1;
  check_eq ~msg:"the first journal block keeps its navigation action"
    (Yojson.Basic.Util.member "journalBullet" (native_row_payload application first_block))
    (`Bool false);
  dispatch application (Lui_protocol.Press second_heading);
  flush application;
  check_eq ~msg:"a journal date heading navigates to that journal page"
    (App.model application).pending_effects
    [ Model.OpenAppNodeEffect (1, "page-b") ]

let journal_rows_stay_flat_while_retaining_the_first_viewport () =
  let application = App.create (ios_backend ()) in
  let day_a_root =
    journal_outline_row "day-a-root" "page-a" "A" "August 27th" 20260827 0
  in
  let day_a_child =
    journal_outline_row "day-a-child" "page-a" "Child" "August 27th"
      20260827 1
  in
  let day_b =
    journal_outline_row "day-b" "page-b" "B" "August 28th" 20260828 0
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         selected_graph_id = Some "test-graph";
         outliner_rows = [ day_a_root; day_a_child; day_b ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let first_section =
    descendant_with_identifier renderer outliner "outliner.window"
  in
  let first_entry =
    descendant_with_identifier renderer outliner "outliner.entry.day-a-root"
  in
  let child_entry =
    descendant_with_identifier renderer outliner
      "outliner.entry.day-a-child"
  in
  let next_entry =
    descendant_with_identifier renderer outliner "outliner.entry.day-b"
  in
  check ~msg:"blocks from one large journal remain independent lazy items"
    (first_entry <> child_entry);
  check ~msg:"journal boundaries do not change block-level virtualization"
    (child_entry <> next_entry);
  check_eq ~msg:"the first block entry owns its journal heading"
    (node renderer first_entry)
    (Some Lui_protocol.Column);
  check_eq ~msg:"first-journal blocks keep independent entry wrappers"
    (node renderer child_entry)
    (Some Lui_protocol.Column);
  check_eq ~msg:"only the first block repeats the journal heading"
    (descendant_with_identifier renderer child_entry
       "button.journal.page-a")
    (-1);
  let metadata = Lui_protocol.data_attrs_decode
    (property_string renderer first_section Lui_protocol.DataAttrs) in
  check_eq ~msg:"the first journal's two rows determine its viewport fill boundary"
    (List.assoc "data-first-section-count" metadata) "3";
  check ~msg:"all journal rows use the same bounded source"
    (List.for_all (fun entry ->
       List.exists (fun item -> item = entry || List.mem entry (children renderer item))
         (children renderer first_section)) [first_entry; child_entry; next_entry]);
  check_eq ~msg:"later journals do not create nested section containers"
    (descendant_with_identifier renderer outliner "journal.section.page-b")
    (-1);
  check_eq ~msg:"later journal blocks remain intrinsic lazy entries"
    (property_string renderer next_entry
       Lui_protocol.ContainerRelativeFrameValue)
    "<missing>"

let selected_pages_do_not_render_journal_home_headings () =
  let application = App.create (ios_backend ()) in
  let row =
    journal_outline_row "day-a" "page-a" "A" "August 27th" 20260827 0
  in
  let selected_sidebar =
    {
      (empty_sidebar_projection ()) with
      Model.selected_page =
        Some { Model.uuid = "page-a"; title = "August 27th"; page_journal_day = None};
    }
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         sidebar = selected_sidebar;
         outliner_rows = [ row ];
       });
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  check_eq
    ~msg:"journal navigation headings stay specific to journal home"
    (descendant_with_identifier renderer root "button.journal.page-a")
    (-1)

let search_navigation_is_isolated_and_cleared_with_the_presentation () =
  let open_model = Model.update (Model.initial ()) Model.OpenSearch in
  let app_model =
    Model.update open_model (Model.RequestAppNode "journal")
  in
  let search_model =
    Model.update app_model (Model.RequestSearchNode "search-result")
  in
  let failed_model =
    Model.update search_model
      (Model.ResolveSearchNode ("search-result", false))
  in
  let reopened_model =
    Model.update
      (Model.update failed_model (Model.RequestSearchNode "search-result"))
      (Model.ChangeSearchQuery "project alpha")
  in
  let closed_model = Model.update reopened_model Model.CloseSearch in
  check_eq ~msg:"search navigation does not mutate the app path"
    search_model.app_navigation_path
    [ Model.NodeRoute "journal" ];
  check_eq ~msg:"search owns a separate navigation path"
    search_model.search_navigation_path
    [ Model.NodeRoute "search-result" ];
  check_eq ~msg:"a failed search route is removed"
    failed_model.search_navigation_path [];
  check_eq ~msg:"closing search clears its navigation history"
    closed_model.search_navigation_path [];
  check_eq
    ~msg:"closing search closes every core-backed search route from the top"
    closed_model.pending_effects
    [
      Model.OpenAppNodeEffect (1, "journal");
      Model.OpenSearchNodeEffect (2, "search-result");
      Model.OpenSearchNodeEffect (3, "search-result");
      Model.CloseSearchNodeEffect (5, "search-result");
    ];
  check_eq ~msg:"closing search preserves the app navigation history"
    closed_model.app_navigation_path
    [ Model.NodeRoute "journal" ];
  check_eq ~msg:"closing search clears its transient query"
    closed_model.search_query ""

let search_query_publishes_a_core_effect_and_rejects_stale_results () =
  let queried =
    Model.update (Model.initial ())
      (Model.ChangeSearchQuery "project alpha")
  in
  let hit =
    {
      Model.hit_uuid = "page-a";
      hit_title = "Project Alpha"; hit_journal_day = None; hit_tags = [];
      breadcrumb = "";
      breadcrumbs = [];
      is_page = true;
    }
  in
  let stale =
    Model.update queried
      (Model.ApplySearchResults ("older", [ hit ]))
  in
  let current =
    Model.update queried
      (Model.ApplySearchResults ("project alpha", [ hit ]))
  in
  check_eq ~msg:"typing publishes one typed search request"
    queried.pending_effects
    [ Model.SearchNodesEffect (1, "project alpha") ];
  check ~msg:"the query visibly remains in progress"
    queried.search_loading;
  check_eq ~msg:"a response for an older query is ignored"
    stale.search_result_pages [];
  check_eq ~msg:"the current query accepts its projected hits"
    current.search_result_pages [[ hit ]];
  check ~msg:"the current result ends the loading state"
    (not current.search_loading)

let native_search_accepts_nonempty_unicode_queries () =
  let queries = ["", false; "a", true; "ab", true; "abc", true;
    "中", true; "中文", true; "中文页", true;
    "😀", true; "😀😀", true; "😀😀😀", true;
    "éé", true; "ééé", true; "中a", true; "中a😀", true;
    "   ", false; "  中文  ", true; "  中文页  ", true] in
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    start application;
    send application (Model.SelectGraph "Work");
    send application Model.OpenSearch;
    flush application;
    let renderer = Lui_app.runtime application in
    let find id = descendant_with_identifier renderer (main_root renderer application) id in
    let search = extension_node application "native-search-presentation" in
    List.iter (fun (query, ready) ->
      dispatch application (Lui_protocol.ExtensionEvent (search,
        "native-search-presentation", "query-changed",
        Lui_protocol.String_map.singleton "query" (Lui_protocol.StringValue query)));
      flush application;
      let model = App.model application in
      let requests = List.filter (function Model.SearchNodesEffect _ -> true | _ -> false)
        model.pending_effects in
      check_eq ~msg:("native input preserves the query: " ^ query) model.search_query query;
      check_eq ~msg:("every nonempty query starts a search: " ^ query)
        (List.length requests) (if ready then 1 else 0);
      check_eq ~msg:("loading starts only for a searchable query: " ^ query)
        model.search_loading ready;
      if not ready then (
        check_eq ~msg:"blank queries retain the search entry state"
          (property_string renderer (find "search.empty") Lui_protocol.TextValue) "Search your graph";
        check_eq ~msg:"search status is not repeated in the content"
          (find "search.status") (-1);
        check_eq ~msg:"blank queries keep the search entry guidance"
          (property_string renderer (find "search.empty.supporting") Lui_protocol.TextValue)
          "Find pages and blocks by title or content.")) queries
  ) [ios_backend; kotlin_backend]

let shortening_search_clears_results_and_queued_requests () =
  let hit = {Model.hit_uuid = "found"; hit_title = "Found"; hit_journal_day = None; hit_tags = [];
    breadcrumb = ""; breadcrumbs = []; is_page = false} in
  let queried = Model.update (Model.initial ()) (Model.ChangeSearchQuery "中文页") in
  let loaded = Model.update queried (Model.ApplySearchResults ("中文页", [hit])) in
  let loaded = {loaded with pending_effects = loaded.pending_effects @ [Model.RefreshGraphsEffect 99];
    search_has_more = true; search_loading_more = true} in
  let short_query = Model.update loaded (Model.ChangeSearchQuery "中") in
  check ~msg:"shortening to one character starts a fresh search" short_query.search_loading;
  check ~msg:"the one-character request replaces the queued longer request"
    (List.exists (function Model.SearchNodesEffect (_, "中") -> true | _ -> false) short_query.pending_effects
     && not (List.exists (function Model.SearchNodesEffect (_, "中文页") -> true | _ -> false) short_query.pending_effects));
  check_eq ~msg:"a shorter query clears stale results" short_query.search_result_pages [];
  let short_loaded = Model.update short_query (Model.ApplySearchResults ("中", [hit])) in
  check_eq ~msg:"one-character results are accepted" short_loaded.search_result_pages [[hit]];
  let paged = Model.update {short_loaded with search_has_more = true} Model.LoadMoreSearchResults in
  check ~msg:"one-character results can load another page"
    (List.exists (function Model.LoadSearchPageEffect (_, "中", 1) -> true | _ -> false) paged.pending_effects);
  let shortened = Model.update paged (Model.ChangeSearchQuery "") in
  check_eq ~msg:"shortening clears old search results" shortened.search_result_pages [];
  check_eq shortened.search_result_count 0;
  check ~msg:"shortening resets all loading and pagination state"
    (not shortened.search_loading && not shortened.search_loading_more && not shortened.search_has_more);
  check_eq ~msg:"shortening cancels queued search while preserving unrelated work"
    shortened.pending_effects [Model.RefreshGraphsEffect 99];
  let stale = Model.update shortened (Model.ApplySearchResults ("中文页", [hit])) in
  check_eq ~msg:"late results cannot reappear after clearing" stale.search_result_pages [];
  let paged = Model.update {shortened with search_has_more = true} Model.LoadMoreSearchResults in
  check_eq ~msg:"scroll callbacks cannot page an empty query" paged.pending_effects shortened.pending_effects

let search_results_render_as_keyed_native_rows () =
  let application = App.create (ios_backend ()) in
  let hit =
    {
      Model.hit_uuid = "block-a";
      hit_title = "Project note"; hit_journal_day = None; hit_tags = [];
      breadcrumb = "Journal › Parent";
      breadcrumbs = [];
      is_page = false;
    }
  in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  send application (Model.ChangeSearchQuery "project");
  send application (Model.ApplySearchResults ("project", [ hit ]));
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let search_panel = child_with_identifier renderer root "screen.search" in
  let row =
    descendant_with_identifier renderer search_panel "search.result.block-a"
  in
  check_eq ~msg:"the row keeps main's stable search result identifier"
    (property_string renderer row Lui_protocol.AccessibilityIdentifier)
    "search.result.block-a";
  check_eq
    ~msg:"block search results have no bullet or reserved icon space"
    (property renderer row Lui_protocol.InlineIconName)
    None;
  let title =
    descendant_with_identifier renderer row "search.result.title.block-a"
  in
  let context =
    descendant_with_identifier renderer row
      "search.result.context.block-a"
  in
  check_eq
    ~msg:"result previews emphasize matches and bound multiline content"
    (property_string renderer title Lui_protocol.StyleClass)
    "search-match line-clamp-3";
  check_eq ~msg:"result ancestry uses a compact secondary line"
    (property_string renderer context Lui_protocol.StyleClass)
    "caption single-line";
  check_eq ~msg:"result ancestry is visually distinct from the matching text"
    (property_string renderer context Lui_protocol.ForegroundValue)
    "muted-foreground";
  dispatch application (Lui_protocol.Press row);
  flush application;
  check_eq ~msg:"pressing a result requests navigation in LG state"
    (App.model application).search_navigation_path
    [ Model.NodeRoute "block-a" ]

let search_renders_main_empty_states_and_result_sections () =
  let application = App.create (ios_backend ()) in
  let page =
    {
      Model.hit_uuid = "page-a";
      hit_title = "Project"; hit_journal_day = None; hit_tags = [];
      breadcrumb = "";
      breadcrumbs = [];
      is_page = true;
    }
  in
  let block =
    {
      Model.hit_uuid = "block-a";
      hit_title = "Project note"; hit_journal_day = None; hit_tags = [];
      breadcrumb = "Journal";
      breadcrumbs = [];
      is_page = false;
    }
  in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  flush application;
  let renderer = Lui_app.runtime application in
  let panel =
    child_with_identifier renderer (main_root renderer application)
      "screen.search"
  in
  let empty_state =
    descendant_with_identifier renderer panel "search.empty"
  in
  let empty_icon =
    descendant_with_identifier renderer panel "search.empty.icon"
  in
  let empty_supporting =
    descendant_with_identifier renderer panel "search.empty.supporting"
  in
  check_eq ~msg:"native search content fills the presentation viewport"
    (property_float renderer panel Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"an empty query explains the search entry state"
    (property_string renderer empty_state Lui_protocol.TextValue)
    "Search your graph";
  check_eq ~msg:"search empty states use the shared search icon"
    (node renderer empty_icon)
    (Some Lui_protocol.Icon);
  check_eq ~msg:"search empty states explain what can be found"
    (property_string renderer empty_supporting Lui_protocol.TextValue)
    "Find pages and blocks by title or content.";
  send application (Model.ChangeSearchQuery "missing");
  flush application;
  let search = extension_node application "native-search-presentation" in
  check_eq ~msg:"pending queries show progress in the topbar title"
    (extension_property application search "status-title") (Some (Lui_protocol.StringValue "Searching…"));
  check_eq ~msg:"search has no separate status row"
    (descendant_with_identifier renderer panel "search.status") (-1);
  check_eq ~msg:"search has no separate loading row"
    (descendant_with_identifier renderer panel "search.loading") (-1);
  check_eq ~msg:"a pending query must not flash a false no-results state"
    (descendant_with_identifier renderer panel "search.empty")
    (-1);
  send application (Model.ApplySearchResults ("missing", []));
  flush application;
  check_eq
    ~msg:"an empty result set is distinguished from an empty query"
    (property_string renderer
       (descendant_with_identifier renderer panel "search.empty")
       Lui_protocol.TextValue)
    "No results";
  send application (Model.ChangeSearchQuery "project");
  send application (Model.ApplySearchResults ("project", [ block; page ]));
  flush application;
  check
    ~msg:
      "search results use a native list surface for safe-area and \
       scrolling behavior"
    (descendant_with_identifier renderer panel "screen.search.results"
    <> -1);
  check_eq ~msg:"completed search puts its result count in the topbar title"
    (extension_property application search "status-title") (Some (Lui_protocol.StringValue "2 results"));
  check ~msg:"page results have the main section label"
    (descendant_with_identifier renderer panel "search.section.pages"
    <> -1);
  check ~msg:"block results have the main section label"
    (descendant_with_identifier renderer panel "search.section.blocks"
    <> -1);
  check ~msg:"page results remain addressable"
    (descendant_with_identifier renderer panel "search.result.page-a"
    <> -1);
  check ~msg:"block results remain addressable"
    (descendant_with_identifier renderer panel "search.result.block-a"
    <> -1)

let native_page_title_waits_for_the_content_heading_to_scroll () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.RequestAppNode "page-a");
  let route = { (node_projection "page-a" "page-a" "Project" [] []) with
    Model.node_outliner_rows = [outline_row "child" "Child"] } in
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with graph_name = Some "Work"; node_routes = [route] });
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let destination = List.nth (children renderer navigation) 6 in
  check_eq ~msg:"a page with a content heading starts without a fixed toolbar title"
    (extension_property application destination "title") (Some (Lui_protocol.StringValue ""));
  let list = descendant_with_identifier renderer destination "list.outliner" in
  check_eq ~msg:"page scrolling reports headings to the native title tracker"
    (property_string renderer list Lui_protocol.StyleClass) "scroll-section-titles";
  let heading = descendant_with_identifier renderer list "title.node" in
  check_eq (property_string renderer heading Lui_protocol.StyleClass) "scroll-section-title"

let search_uses_a_regular_list_and_paginates_on_scroll () =
  List.iter (fun (backend, android) ->
    let application = App.create (backend ()) in
    start application;
    send application (Model.SelectGraph "Work");
    send application Model.OpenSearch;
    send application (Model.ChangeSearchQuery "needle");
    let hit i = { Model.hit_uuid = Printf.sprintf "hit-%03d" i;
      hit_title = "Needle"; hit_journal_day = None; hit_tags = []; breadcrumb = ""; breadcrumbs = []; is_page = false } in
    send application (Model.ApplySearchResults ("needle", List.init 500 hit));
    flush application;
    let renderer = Lui_app.runtime application in
    let root () = main_root renderer application in
    let results () = descendant_with_identifier renderer (root ()) "screen.search.results" in
    let list_id = results () in
    check_eq ~msg:"search uses a native scrolling surface"
      (node renderer list_id)
      (Some (if android then Lui_protocol.VirtualList else Lui_protocol.ListContainer));
    let viewport () = if android then
        descendant_with_identifier renderer (root ()) "search.results.window"
      else results () in
    if android then begin
      dispatch application (Lui_protocol.VisibleRange (viewport (), 395, 410));
      flush application
    end;
    check ~msg:"scrolled fetched results are addressable"
      (descendant_with_identifier renderer (root ()) "search.result.hit-400" <> -1);
    let patch offset has_more rows =
      match Response_snapshot.decode_response (Yojson.Basic.to_string (`Assoc ["ok", `Bool true;
        "result", `Assoc ["isSearchPatch", `Bool true; "searchQuery", `String "needle";
          "searchOffset", `Int offset; "searchHasMore", `Bool has_more;
          "searchResults", `List (List.map (fun i -> `Assoc ["uuid", `String (hit i).hit_uuid;
            "title", `String "Needle"; "isPage", `Bool false]) rows)]])) with
      | Ok projection -> Model.ApplyCoreSnapshot projection | Error e -> failwith e in
    send application (patch 0 true (List.init 20 Fun.id));
    flush application;
    check_eq ~msg:"paging updates keep the same native scroll surface" (results ()) list_id;
    let before = List.length (App.model application).pending_effects in
    dispatch application (Lui_protocol.VisibleRange (viewport (), 14, 19));
    dispatch application (Lui_protocol.VisibleRange (viewport (), 14, 19));
    flush application;
    check_eq ~msg:"repeated visible-range events enqueue only one next page"
      (List.length (App.model application).pending_effects) (before + 1);
    send application (patch 20 true (List.init 20 (fun i -> i + 20)));
    send application (patch 20 true (List.init 20 (fun i -> i + 20)));
    flush application;
    check_eq ~msg:"duplicate pages cannot duplicate results"
      (App.model application).search_result_count 40;
    dispatch application (Lui_protocol.VisibleRange (viewport (), 34, 39));
    flush application;
    check ~msg:"scrolling the second page requests offset 40"
      (List.exists (function Model.LoadSearchPageEffect (_, "needle", 40) -> true | _ -> false)
        (App.model application).pending_effects);
    send application (patch 40 false (List.init 9 (fun i -> i + 40)));
    flush application;
    check_eq ~msg:"all 49 matches are loaded" (App.model application).search_result_count 49;
    let before = List.length (App.model application).pending_effects in
    dispatch application (Lui_protocol.VisibleRange (viewport (), 44, 48));
    flush application;
    check_eq ~msg:"the final page stops paging"
      (List.length (App.model application).pending_effects) before;
    send application (Model.ChangeSearchQuery "new query");
    send application (patch 25 false [25]);
    flush application;
    check_eq ~msg:"late pages cannot leak old hits into a new query"
      (App.model application).search_result_pages []
  ) [ios_backend, false; kotlin_backend, true]

let search_navigation_preserves_the_result_list () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  send application (Model.ChangeSearchQuery "needle");
  let hit i = { Model.hit_uuid = Printf.sprintf "hit-%03d" i;
    hit_title = "Needle"; hit_journal_day = None; hit_tags = []; breadcrumb = "Journal"; breadcrumbs = []; is_page = false } in
  send application (Model.ApplySearchResults ("needle", List.init 500 hit));
  flush application;
  let renderer = Lui_app.runtime application in
  let find id = descendant_with_identifier renderer (main_root renderer application) id in
  let list_id = find "screen.search.results" in
  check_eq ~msg:"search uses the native list that owns the scroll position"
    (node renderer list_id) (Some Lui_protocol.ListContainer);
  let visible_hit = find "search.result.hit-400" in
  check ~msg:"the scrolled search row is mounted" (visible_hit <> -1);
  send application (Model.RequestSearchResult "hit-400");
  flush application;
  check_eq ~msg:"opening a result retains the native search scroll surface"
    (find "screen.search.results") list_id;
  check_eq ~msg:"opening a result retains the scrolled row's identity"
    (find "search.result.hit-400") visible_hit;
  send application (Model.BackSearchNavigation 1);
  flush application;
  check_eq ~msg:"returning to search restores the same native scroll surface"
    (find "screen.search.results") list_id;
  check_eq ~msg:"returning does not replace the previously visible result"
    (find "search.result.hit-400") visible_hit;
  let query_copy = Bytes.to_string (Bytes.of_string "needle") in
  send application (Model.ChangeSearchQuery query_copy);
  flush application;
  check_eq ~msg:"native query reactivation does not clear retained results"
    (App.model application).search_result_count 500;
  check_eq ~msg:"equal query values do not replace the native list"
    (find "screen.search.results") list_id;
  send application (Model.ChangeSearchQuery "new query");
  flush application;
  send application (Model.ApplySearchResults ("new query", List.init 500 hit));
  flush application;
  check ~msg:"a genuinely new query starts at its first result"
    (find "search.result.hit-000" <> -1);
  check ~msg:"a new query receives a fresh native scroll surface"
    (find "screen.search.results" <> list_id)

let duplicate_search_query_events_preserve_completed_results () =
  let hit = { Model.hit_uuid = "found"; hit_title = "Found"; hit_journal_day = None; hit_tags = [];
    breadcrumb = ""; breadcrumbs = []; is_page = false } in
  let queried = Model.update (Model.initial ()) (Model.ChangeSearchQuery "needle") in
  let loaded = Model.update queried (Model.ApplySearchResults ("needle", [hit])) in
  let reopened = Model.update loaded
    (Model.ChangeSearchQuery (Bytes.to_string (Bytes.of_string "needle"))) in
  check_eq ~msg:"reactivating native search retains completed results"
    reopened.search_result_pages [[hit]];
  check_eq ~msg:"equal native query callbacks do not enqueue duplicate searches"
    reopened.pending_effects loaded.pending_effects;
  check ~msg:"reactivating an unchanged query does not flash loading" (not reopened.search_loading)

let native_search_clear_updates_lg_owned_query () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  send application (Model.ChangeSearchQuery "project");
  flush application;
  let search_extension =
    extension_node application "native-search-presentation"
  in
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( search_extension,
         "native-search-presentation",
         "query-changed",
         Lui_protocol.String_map.singleton "query"
           (Lui_protocol.StringValue "") ));
  flush application;
  check_eq ~msg:"the platform clear affordance updates LG state"
    (App.model application).search_query ""

let saving_nested_block_preserves_native_row_indentation () =
  let module R = Rpc_test in
  let root = R.synced_block "parent" "Parent" in
  let nested = { (R.synced_block "nested" "Before") with parent_id = Some "parent" } in
  let blocks = ref [root; nested] in
  let session = R.configure_plain_session (Rpc_session.create_session {
    Rpc_session.default_options with
    graph_blocks = Some (fun () -> Some !blocks);
    sync_cursor = Some (fun () -> Some 42);
    prepare_operation = Some R.prepare_operation;
    stage_operation = Some (fun operation ->
      (match operation.Pending_ops.intent with
       | Pending_ops.Save_title fields ->
         blocks := List.map (fun (block : Cache_model.block) ->
           if block.uuid = fields.uuid then { block with title = fields.title } else block) !blocks
       | _ -> ()); Ok ());
  }) in
  let application = App.create (ios_backend ()) in
  start application;
  let apply result =
    let encoded = Yojson.Basic.to_string (`Assoc ["ok", `Bool true; "result", result]) in
    let projection = match Response_snapshot.decode_response encoded with
      | Ok projection -> projection | Error message -> failwith message in
    send application (Model.ApplyCoreSnapshot projection);
    flush application in
  apply (R.response_result (Yojson.Basic.from_string (Rpc_session.snapshot_visible session)));
  let rendered_payload () =
    let renderer = Lui_app.runtime application in
    let row = descendant_with_identifier renderer (Lui_app.root_node application) "outliner.block.nested" in
    native_row_payload application row in
  let assert_depth message =
    check_eq ~msg:message (Yojson.Basic.Util.member "depth" (rendered_payload ())) (`Int 1) in
  assert_depth "the initial child is indented";
  apply (R.outliner_block_event session "tapBlock" "nested");
  apply (R.outliner_event session {|{"type":"textChanged","title":"After","caretUTF16Offset":5}|});
  apply (R.outliner_event session {|{"type":"saveEditing"}|});
  assert_depth "autosave updates content without resetting the native row to depth zero";
  check_eq (Yojson.Basic.Util.member "title" (rendered_payload ())) (`String "After");
  apply (R.outliner_block_event session "tapBlock" "nested");
  assert_depth "resuming editing retains the saved hierarchy";
  apply (R.outliner_event session {|{"type":"toolbar","action":"outdent"}|});
  check_eq ~msg:"structural edits still update indentation"
    (Yojson.Basic.Util.member "depth" (rendered_payload ())) (`Int 0)

let native_editor_indentation_publishes_the_current_draft_before_moving () =
  List.iter (fun (action, composing) ->
    let application = App.create (kotlin_backend ()) in
    Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose application)) (fun () ->
      start application;
      let row = outline_row "block-a" "Draft" in
      let editing = Some {Model.editing_uuid = "block-a"; editing_is_task = None;
        editing_title = "Draft"; caret_utf16_offset = 5} in
      send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
        editing None [] [] [row] false []);
      flush application;
      let editor = extension_node application "outliner-editor" in
      check_eq ~msg:"ordinary editing does not reserve Tab for completion"
        (extension_property application editor "completion-active")
        (Some (Lui_protocol.BoolValue false));
      let emit action = dispatch application (Lui_protocol.ExtensionEvent
        (editor, "outliner-editor", "toolbar-action", Lui_protocol.String_map.empty
          |> Lui_protocol.String_map.add "action" (Lui_protocol.StringValue action)
          |> Lui_protocol.String_map.add "title" (Lui_protocol.StringValue "Draft 中文")
          |> Lui_protocol.String_map.add "caret-utf16-offset" (Lui_protocol.IntValue 8)
          |> Lui_protocol.String_map.add "composing" (Lui_protocol.BoolValue composing))) in
      emit "delete";
      flush application;
      check_eq ~msg:"the keyboard contract only permits indentation actions"
        (App.model application).pending_effects [];
      emit action;
      flush application;
      let change = if composing then Model.ComposeOutlinerTextEffect (1, "block-a", "Draft 中文", 8)
        else Model.ChangeOutlinerTextEffect (1, "block-a", "Draft 中文", 8) in
      check_eq ~msg:"the current draft reaches the core before the structural action"
        (App.model application).pending_effects [change; Model.OutlinerToolbarEffect (2, action)]))
    ["indent", false; "outdent", true]

let native_editor_reserves_tab_while_completion_is_open () =
  let application = App.create (kotlin_backend ()) in
  Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose application)) (fun () ->
    start application;
    let row = outline_row "block-a" "/date" in
    let editing = Some {Model.editing_uuid = "block-a"; editing_is_task = None;
      editing_title = "/date"; caret_utf16_offset = 5} in
    let show autocomplete =
      send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
        editing autocomplete [] [] [row] false []);
      flush application in
    let completion = Some {Model.autocomplete_kind = Model.CommandAutocomplete; autocomplete_query = "date"} in
    show completion;
    let editor = extension_node application "outliner-editor" in
    check_eq ~msg:"the native field sees completion before handling Tab"
      (extension_property application editor "completion-active") (Some (Lui_protocol.BoolValue true));
    show None;
    check_eq ~msg:"closing completion restores the structural Tab action"
      (extension_property application editor "completion-active") (Some (Lui_protocol.BoolValue false)))

let core_snapshot_renders_keyed_outliner_rows () =
  let application = App.create (ios_backend ()) in
  let row =
    {
      (outline_row "block-a" "Project note") with
      Model.depth = 2;
      has_children = true;
    }
  in
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Project note";
      caret_utf16_offset = 4;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       (Some editing) None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let rendered_row =
    descendant_with_identifier renderer outliner "outliner.block.block-a"
  in
  check_eq ~msg:"rows retain their stable block identifier"
    (property_string renderer rendered_row Lui_protocol.AccessibilityIdentifier)
    "outliner.block.block-a";
  let payload = native_row_payload application rendered_row in
  check_eq (Yojson.Basic.Util.member "uuid" payload) (`String "block-a");
  check_eq (Yojson.Basic.Util.member "depth" payload) (`Int 2);
  check_eq (Yojson.Basic.Util.member "title" payload) (`String "Project note");
  let editor =
    descendant_with_extension renderer application rendered_row
      "outliner-editor"
  in
  check_eq ~msg:"editing uses the registered native editor service"
    (extension_kind renderer editor)
    (Some "outliner-editor");
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( editor,
         "outliner-editor",
         "text-change",
         Lui_protocol.String_map.empty
         |> Lui_protocol.String_map.add "title"
              (Lui_protocol.StringValue "Updated")
         |> Lui_protocol.String_map.add "caret-utf16-offset"
              (Lui_protocol.IntValue 7) ));
  flush application;
  check_eq ~msg:"native editor events return to the typed LG reducer"
    (App.model application).pending_effects
    [ Model.ChangeOutlinerTextEffect (1, "block-a", "Updated", 7) ];
  check_eq ~msg:"typing hides stale synced state immediately"
    (App.model application).sync_state Model.SyncingState

let outliner_rows_live_inside_a_native_virtual_list () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let list_node =
    descendant_with_identifier renderer root "list.outliner"
  in
  let horizontal_inset =
    descendant_with_identifier renderer root
      "layout.outliner.horizontal-inset"
  in
  check_eq ~msg:"journal blocks use one native lazy scrolling collection"
    (node renderer list_node)
    (Some Lui_protocol.VirtualList);
  check_eq ~msg:"the journal collection owns the remaining viewport"
    (property_float renderer list_node Lui_protocol.GrowValue)
    1.0;
  check_eq ~msg:"the scrolling surface has no outer inset"
    (property_int renderer horizontal_inset Lui_protocol.PaddingHorizontal)
    (-1);
  check_eq ~msg:"the journal collection does not add a vertical inset"
    (property_int renderer list_node Lui_protocol.PaddingVertical)
    (-1);
  check_eq ~msg:"journal content starts at main's native outliner inset"
    (property_int renderer (List.nth (children renderer list_node) 0)
       Lui_protocol.HeightValue)
    16;
  check_eq ~msg:"the virtual list does not retain a redundant scroll wrapper"
    (descendant_with_identifier renderer root "scroll.outliner")
    (-1)

let reference_breadcrumbs_keep_their_navigation_context () =
  List.iter (fun backend ->
    List.iter (fun search ->
      let application = App.create (backend ()) in
      let source = { Model.uuid = "source"; title = "Source page"; page_journal_day = None} in
      let parent = { Model.uuid = "parent"; title = "Parent block"; page_journal_day = None} in
      let reference = { (outline_row "reference" "Linked note") with
        Model.page_id = "source";
        Model.row_breadcrumb = "Source page › Parent block";
        row_breadcrumbs = [source; parent] } in
      let route = node_projection "target" "target" "Target" [reference] [] in
      start application;
      if search then begin
        send application Model.OpenSearch;
        send application (Model.RequestSearchNode "target")
      end else send application (Model.RequestAppNode "target");
      send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] [route]
        None None [] [] [] false []);
      flush application;
      let renderer = Lui_app.runtime application in
      let root = descendant_with_identifier renderer (Lui_app.root_node application) "screen.node" in
      let breadcrumbs = descendant_with_identifier renderer root "breadcrumb.related-blocks" in
      check ~msg:"linked references render their source ancestry" (breadcrumbs <> -1);
      send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
        Model.is_outliner_content_patch = true;
        selected_graph_id = Some "test-graph";
        hydrated_rows = [outline_row "reference" "Updated linked note"] });
      flush application;
      let breadcrumbs = descendant_with_identifier renderer root "breadcrumb.related-blocks" in
      check ~msg:"plain body hydration cannot erase existing reference ancestry" (breadcrumbs <> -1);
      let page = descendant_with_identifier renderer root "button.breadcrumb.source" in
      let ancestor = descendant_with_identifier renderer breadcrumbs "button.breadcrumb.parent" in
      check_eq ~msg:"the source page keeps its label"
        (property_string renderer page Lui_protocol.TextValue) source.title;
      check_eq ~msg:"the parent block keeps its label"
        (property_string renderer ancestor Lui_protocol.TextValue) parent.title;
      dispatch application (Lui_protocol.Press ancestor);
      flush application;
      let current = App.model application in
      let expected = [Model.NodeRoute "target"; Model.NodeRoute "parent"] in
      check_eq ~msg:"reference ancestors navigate within the originating stack"
        (if search then current.search_navigation_path else current.app_navigation_path) expected;
      check_eq ~msg:"search breadcrumbs leave the underlying app stack unchanged"
        (if search then current.app_navigation_path else current.search_navigation_path) []
    ) [false; true]
  ) [ios_backend; kotlin_backend]

let linked_reference_groups_and_disclosure_reach_native_rows () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    let source : Model.sidebar_page = {uuid = "source"; title = "Source"; page_journal_day = None} in
    let ancestor : Model.sidebar_page = {uuid = "ancestor"; title = "Ancestor"; page_journal_day = None} in
    let base uuid = {(outline_row uuid uuid) with Model.page_id = source.uuid;
      row_breadcrumbs = [source; ancestor]; row_breadcrumb = "Source › Ancestor"} in
    let parent = {(base "parent") with has_children = true} in
    let child = {(base "child") with depth = 1; has_children = true; is_collapsed = true} in
    let sibling = base "sibling" in
    start application;
    send application (Model.RequestAppNode "target");
    send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
      [node_projection "target" "target" "Target" [parent; child; sibling] []]
      None None [] [] [] false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let root = descendant_with_identifier renderer (Lui_app.root_node application) "screen.node" in
    let count id = descendant_count_with_identifier renderer root id in
    check_eq ~msg:"a source page gets one linked-reference heading" (count "reference.page.source") 1;
    check_eq ~msg:"siblings share their ancestor breadcrumb and nested children do not repeat it"
      (count "breadcrumb.related-blocks") 1;
    let row = descendant_with_identifier renderer root "outliner.block.child" in
    if native_row application row <> -1 then
      check_eq ~msg:"the native child row retains its relative indent"
        (Yojson.Basic.Util.member "depth" (native_row_payload application row)) (`Int 1);
    let collapse = descendant_with_identifier renderer row "button.outliner.collapse.child" in
    if collapse <> -1 then dispatch application (Lui_protocol.Press collapse)
    else begin
      let native = native_row application row in
      check ~msg:"the child has a native disclosure action" (native <> -1);
      dispatch application (Lui_protocol.ExtensionEvent (native, "outliner-block-row", "collapse",
        Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "child")))
    end;
    flush application;
    check ~msg:"reference disclosure carries its scope across the core effect boundary"
      (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
        Yojson.Basic.Util.member "reference" (Yojson.Basic.from_string payload) = `Bool true
        | _ -> false) (App.model application).pending_effects)
  ) [ios_backend; kotlin_backend]

let switching_graphs_resets_the_journal_viewport () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    start application;
    let apply graph_id =
      let rows = List.init 250 (fun index ->
        journal_outline_row (graph_id ^ "-" ^ string_of_int index) "today"
          "Journal block" "Today" 20261021 0) in
      send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
        Model.graph_name = Some "Same graph name"; selected_graph_id = Some graph_id;
        outliner_rows = rows; journal_outliner_rows = rows });
      flush application in
    let renderer = Lui_app.runtime application in
    let collection () = descendant_with_identifier renderer
      (main_root renderer application) "list.outliner" in
    let window () = descendant_with_identifier renderer (collection ()) "outliner.window" in
    let start_index () = Lui_protocol.data_attrs_decode
      (property_string renderer (window ()) Lui_protocol.DataAttrs)
      |> List.assoc "data-virtual-start" |> int_of_string in
    apply "graph-a";
    let first = collection () in
    dispatch application (Lui_protocol.VisibleRange (window (), 200, 219));
    flush application;
    check ~msg:"the original journal is scrolled away from the top" (start_index () > 0);
    apply "graph-a";
    check_eq ~msg:"ordinary refreshes retain the native scroll container" (collection ()) first;
    check ~msg:"same-graph refreshes preserve the visible window" (start_index () > 0);
    apply "graph-b";
    check ~msg:"a different graph gets a fresh native scroll container" (collection () <> first);
    check_eq ~msg:"the new graph starts at the first journal window" (start_index ()) 0;
    check ~msg:"the newest block is immediately mounted"
      (descendant_with_identifier renderer (collection ()) "outliner.block.graph-b-0" <> -1);
    let second = collection () in
    dispatch application (Lui_protocol.VisibleRange (window (), 100, 119));
    flush application;
    apply "graph-a";
    check ~msg:"returning to an earlier graph also resets the native scroll container" (collection () <> second);
    check_eq ~msg:"returning to a graph starts its journals at the top" (start_index ()) 0
  ) [ios_backend; kotlin_backend]

let tagged_nodes_keep_the_linked_references_section () =
  List.iter (fun backend ->
    List.iter (fun destination ->
      List.iter (fun is_tag ->
        List.iter (fun has_tagged_nodes ->
          let application = App.create (backend ()) in
          let related = if has_tagged_nodes then [outline_row "tagged" "Tagged book"] else [] in
          let linked = [outline_row "reference" "Mentions Book"] in
          let page = { Model.uuid = "book"; title = "Book"; page_journal_day = None} in
          let sidebar = { (empty_sidebar_projection ()) with
            Model.selected_page = Some page;
            selected_page_is_tag = is_tag;
            related_rows = related; linked_reference_rows = linked } in
          let routes = if destination = "main" then [] else
            [{ (node_projection "book" "book" "Book" related linked) with
               Model.node_is_tag = is_tag }] in
          start application;
          if destination = "node" then send application (Model.RequestAppNode "book")
          else if destination = "search" then begin
            send application Model.OpenSearch;
            send application (Model.RequestSearchNode "book")
          end;
          send application (apply_core_snapshot None sidebar [] false "" [] routes
            None None [] [] [] false []);
          flush application;
          let renderer = Lui_app.runtime application in
          let root = if destination = "main" then main_root renderer application
            else descendant_with_identifier renderer (Lui_app.root_node application) "screen.node" in
          check ~msg:"the active page is rendered" (root <> -1);
          let tagged = descendant_with_identifier renderer root "section.tag.tagged-nodes" in
          let references = descendant_with_identifier renderer root "section.node.linked-references" in
          check_eq ~msg:"tag pages show their Tagged nodes section" (tagged <> -1) is_tag;
          check ~msg:"tag pages retain Linked references alongside their objects" (references <> -1)
        ) [false; true]
      ) [false; true]
    ) ["main"; "node"; "search"]
  ) [ios_backend; kotlin_backend]

let tag_and_property_pages_hide_blocks_but_keep_objects () =
  List.iter (fun backend ->
    List.iter (fun destination ->
      List.iter (fun kind ->
        List.iter (fun populated ->
          let application = App.create (backend ()) in
          Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose application)) (fun () ->
            let rows = if populated then [{(outline_row "hidden-child" "Page child") with Model.page_id = "book"}] else [] in
            let views = {|{"ownerUuid":"book","featureType":"tagged","views":[{"uuid":"objects-view","type":"list","name":"All","rows":[{"block":{"uuid":"object-result","title":"Object result","pageId":"elsewhere"}}]}]}|} in
            let sidebar = {(empty_sidebar_projection ()) with
              Model.selected_page = Some {uuid = "book"; title = "Book"; page_journal_day = None};
              selected_page_is_tag = kind = "tag"; selected_page_is_property = kind = "property";
              result_views_json = views} in
            let routes = if destination = "main" then [] else
              [{(node_projection "book" "book" "Book" [] []) with
                Model.node_is_tag = kind = "tag"; node_is_property = kind = "property";
                node_outliner_rows = rows; node_result_views_json = views}] in
            start application;
            if destination = "node" then send application (Model.RequestAppNode "book")
            else if destination = "search" then begin
              send application Model.OpenSearch;
              send application (Model.RequestSearchNode "book")
            end;
            send application (apply_core_snapshot None sidebar [] false "" [] routes
              None None [] [] rows false []);
            flush application;
            let renderer = Lui_app.runtime application in
            let root = if destination = "main" then main_root renderer application
              else descendant_with_identifier renderer (Lui_app.root_node application) "screen.node" in
            check ~msg:"the destination is mounted" (root <> -1);
            let find id = descendant_with_identifier renderer root id in
            check_eq ~msg:(kind ^ " page child visibility via " ^ destination)
              (find "outliner.block.hidden-child" <> -1) (kind = "page" && populated);
            check_eq ~msg:(kind ^ " page placeholder visibility via " ^ destination)
              (find "button.outliner.placeholder.book" <> -1) (kind = "page");
            check ~msg:"objects remain rendered without the page blocks area"
              (find "outliner.block.object-result" <> -1))) [false; true]
      ) ["tag"; "property"; "page"]
    ) ["main"; "node"; "search"]
  ) [ios_backend; kotlin_backend]

let thousand_nested_rows () =
  List.init 1_000 (fun index ->
    { (outline_row ("large-" ^ string_of_int index) "Nested block") with
      Model.depth = index mod 4;
      has_children = index mod 4 < 3 })

let check_flat_lazy_rows renderer collection rows =
  check_eq ~msg:"the collection owns one native lazy scrolling surface"
    (node renderer collection) (Some Lui_protocol.VirtualList);
  let identifiers = Hashtbl.create (List.length rows) in
  List.iter (fun (row : Model.outline_row) ->
    Hashtbl.replace identifiers ("outliner.block." ^ row.row_uuid) ()) rows;
  let rec count_rows id =
    let own = if Hashtbl.mem identifiers
      (property_string renderer id Lui_protocol.AccessibilityIdentifier)
      then 1 else 0 in
    List.fold_left (fun count child -> count + count_rows child) own
      (children renderer id)
  in
  let items = List.fold_left (fun result child ->
    if property_string renderer child Lui_protocol.AccessibilityIdentifier = "outliner.window" then
      List.rev_append (children renderer child) result
    else child :: result) [] (children renderer collection) |> List.rev in
  let counts = List.map count_rows items in
  check ~msg:"every block, including nested children, is an independent lazy item"
    (List.for_all (fun count -> count <= 1) counts);
  check ~msg:"only the initial native window is materialized"
    (let mounted = List.fold_left (+) 0 counts in mounted > 0 && mounted <= 32);
  let window = descendant_with_identifier renderer collection "outliner.window" in
  let attributes = Lui_protocol.data_attrs_decode
    (property_string renderer window Lui_protocol.DataAttrs) in
  check ~msg:"the native collection retains the complete scrollable row count"
    (int_of_string (List.assoc "data-virtual-count" attributes) >= List.length rows)

let scrolling_prefetches_content_before_mounting_the_next_window () =
  let application = App.create (ios_backend ()) in
  start application;
  let rows = List.init 100 (fun index ->
    { (outline_row ("prefetch-" ^ string_of_int index) (if index < 32 then "Loaded" else "")) with
      Model.row_loaded = index < 32 }) in
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    selected_graph_id = Some "graph"; outliner_rows = rows });
  flush application;
  let requests = List.filter_map (function Model.HydrateOutlinerRowsEffect (_, ids) -> Some ids | _ -> None)
    (App.model application).pending_effects in
  check ~msg:"adjacent content loads before its rows enter the visible window"
    (List.exists (List.mem "prefetch-40") requests);
  check ~msg:"prefetch respects the core's 32-row request limit"
    (List.for_all (fun ids -> List.length ids <= 32) requests);
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  check_eq ~msg:"prefetch does not mount offscreen native rows"
    (descendant_with_identifier renderer root "outliner.block.prefetch-40") (-1);
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    selected_graph_id = Some "graph"; is_outliner_content_patch = true;
    hydrated_rows = List.init 16 (fun index -> outline_row ("prefetch-" ^ string_of_int (index + 32)) "Prefetched content") });
  flush application;
  let window = descendant_with_identifier renderer root "outliner.window" in
  dispatch application (Lui_protocol.VisibleRange (window, 25, 45));
  flush application;
  let row = descendant_with_identifier renderer root "outliner.block.prefetch-40" in
  check ~msg:"scrolling mounts already loaded destination content" (row <> -1);
  check_eq (Yojson.Basic.Util.member "title" (native_row_payload application row)) (`String "Prefetched content")

let large_node_pages_virtualize_each_nested_block () =
  let application = App.create (ios_backend ()) in
  let rows = thousand_nested_rows () in
  let route = { (node_projection "page-a" "page-a" "Large page" [] []) with
    Model.node_outliner_rows = rows } in
  start application;
  send application (Model.RequestAppNode "page-a");
  send application (apply_core_snapshot None (empty_sidebar_projection ()) []
    false "" [] [ route ] None None [] [] rows false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let screen = descendant_with_identifier renderer
    (Lui_app.root_node application) "screen.node" in
  let collection = descendant_with_identifier renderer screen "list.outliner" in
  check_flat_lazy_rows renderer collection rows

let large_tag_and_reference_sections_virtualize_each_block () =
  List.iter (fun is_tag ->
    let application = App.create (ios_backend ()) in
    let rows = thousand_nested_rows () in
    let sidebar = { (empty_sidebar_projection ()) with
      Model.selected_page = Some { Model.uuid = "page-a"; title = "Large page"; page_journal_day = None};
      selected_page_is_tag = is_tag;
      related_rows = rows } in
    start application;
    send application (apply_core_snapshot None sidebar [] false "" [] [] None
      None [] [] [] false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let collection = descendant_with_identifier renderer
      (main_root renderer application) "list.outliner" in
    check_flat_lazy_rows renderer collection rows
  ) [ false; true ]

let ten_thousand_blocks_mount_only_the_requested_window () =
  List.iter (fun destination ->
    let application = App.create (ios_backend ()) in
    let rows = List.init 10_000 (fun index ->
      { (outline_row ("window-" ^ string_of_int index) "Nested block") with
        Model.depth = index mod 4; has_children = index mod 4 < 3;
        page_id = "page-a"; journal_title = Some "Journal"; journal_day = Some 20261019 }) in
    let page = { Model.uuid = "page-a"; title = "Large page"; page_journal_day = None} in
    let sidebar = { (empty_sidebar_projection ()) with
      Model.selected_page = (if destination = "journals" then None else Some page); selected_page_is_tag = destination = "tag";
      related_rows = if (destination = "tag" || destination = "mixed") then rows else [] } in
    let routes = if destination = "node" then
      [{ (node_projection "page-a" "page-a" "Large page" [] []) with
          Model.node_outliner_rows = rows }] else [] in
    start application;
    if destination = "node" then send application (Model.RequestAppNode "page-a");
    send application (apply_core_snapshot None sidebar [] false "" [] routes None
      None [] [] (if destination = "tag" then [] else if destination = "mixed" then thousand_nested_rows () else rows) false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let root () = if destination = "node" then
      descendant_with_identifier renderer (Lui_app.root_node application) "screen.node"
      else main_root renderer application in
    let count_rows () =
      let rec loop id =
        (if extension_kind renderer id = Some "outliner-block-row" then 1 else 0)
        + List.fold_left (fun count child -> count + loop child) 0 (children renderer id)
      in loop (root ()) in
    check ~msg:"10k rows must not create 10k protocol subtrees" (count_rows () <= 32);
    check ~msg:"the initial window contains actual blocks" (count_rows () > 0);
    let window = descendant_with_identifier renderer (root ()) "outliner.window" in
    check ~msg:"the collection exposes a bounded row source" (window <> -1);
    dispatch application (Lui_protocol.VisibleRange (window, (if destination = "mixed" then 10_980 else 9_980), (if destination = "mixed" then 10_999 else 9_999)));
    flush application;
    check ~msg:"scrolling can reach the final nested block"
      (descendant_with_identifier renderer (root ()) "outliner.block.window-9999" <> -1);
    check ~msg:"scrolling evicts distant row subtrees" (count_rows () <= 32);
    check_eq ~msg:"rows far above the viewport are unmounted"
      (descendant_with_identifier renderer (root ()) (if destination = "mixed" then "outliner.block.large-0" else "outliner.block.window-0")) (-1);
    dispatch application (Lui_protocol.VisibleRange (window, 0, 19));
    flush application;
    check ~msg:"scrolling back restores the first block"
      (descendant_with_identifier renderer (root ()) (if destination = "mixed" then "outliner.block.large-0" else "outliner.block.window-0") <> -1);
    check ~msg:"the window stays bounded after reverse scrolling" (count_rows () <= 32)
  ) ["root"; "node"; "tag"; "mixed"; "journals"]

let scrolling_keeps_the_active_editor_outside_the_visible_window () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    start application;
    let rows = List.init 10_000 (fun index ->
      { (outline_row ("retained-" ^ string_of_int index) "Block") with Model.page_id = "page" }) in
    let editing = { Model.editing_uuid = "retained-8"; editing_is_task = None; editing_title = "Unsaved draft"; caret_utf16_offset = 4 } in
    send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
      (Some editing) None [] [] rows false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let root = main_root renderer application in
    let window = descendant_with_identifier renderer root "outliner.window" in
    let editor = extension_node application "outliner-editor" in
    check ~msg:"the fixture mounts a real editor" (editor <> -1);
    List.iter (fun first ->
      dispatch application (Lui_protocol.VisibleRange (window, first, first + 19));
      flush application;
      check_eq ~msg:"scrolling must not dispose and recreate the active editor"
        (extension_node application "outliner-editor") editor;
      check_eq ~msg:"the retained editor keeps its unsaved text"
        (extension_property application editor "title") (Some (Lui_protocol.StringValue "Unsaved draft"));
      check ~msg:"only the window and one pinned editor may stay mounted"
        (List.length (children renderer window) <= 33)) [100; 9_980; 0];
    dispatch application (Lui_protocol.VisibleRange (window, 8, 9999));
    flush application;
    check ~msg:"an outlying pinned row cannot block the viewport from mounting the last block"
      (descendant_with_identifier renderer root "outliner.block.retained-9999" <> -1);
    check_eq ~msg:"the viewport and the pinned editor remain independent"
      (extension_node application "outliner-editor") editor
  ) [ios_backend; kotlin_backend]

let kotlin_large_pages_mount_only_the_requested_window () =
  let application = App.create (kotlin_backend ()) in
  start application;
  let rows = List.init 10_000 (fun index ->
    { (outline_row ("android-window-" ^ string_of_int index) "Nested block") with
      Model.depth = index mod 4; has_children = index mod 4 < 3;
      page_id = "page-a" }) in
  send application (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
    None None [] [] rows false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let window = descendant_with_identifier renderer root "outliner.window" in
  check ~msg:"Android uses the same bounded collection as iOS" (window <> -1);
  check ~msg:"the first Android block is mounted"
    (descendant_with_identifier renderer root "outliner.block.android-window-0" <> -1);
  check_eq ~msg:"distant Android rows are not mounted eagerly"
    (descendant_with_identifier renderer root "outliner.block.android-window-9999") (-1);
  dispatch application (Lui_protocol.VisibleRange (window, 9980, 9999));
  flush application;
  check ~msg:"Android can reach the final nested block"
    (descendant_with_identifier renderer root "outliner.block.android-window-9999" <> -1);
  check_eq ~msg:"the old Android window is evicted"
    (descendant_with_identifier renderer root "outliner.block.android-window-0") (-1)

let distant_outline_contents_are_loaded_without_replacing_the_page () =
  List.iter (fun is_tag ->
    let application = App.create (ios_backend ()) in
    let rows = List.init 10_000 (fun index ->
      { (outline_row ("content-" ^ string_of_int index) (if index < 32 then "Loaded" else "")) with
        Model.row_loaded = index < 32; depth = index mod 4;
        has_children = index mod 4 < 3 }) in
    let projection = { (empty_core_projection ()) with
      Model.graph_name = Some "Work"; selected_graph_id = Some "graph";
      sidebar = { (empty_sidebar_projection ()) with
        selected_page = Some { Model.uuid = "page"; title = "Large page"; page_journal_day = None};
        selected_page_is_tag = is_tag; related_rows = if is_tag then rows else [] };
      outliner_rows = if is_tag then [] else rows } in
    start application;
    send application (Model.ApplyCoreSnapshot projection);
    flush application;
    let renderer = Lui_app.runtime application in
    let root () = main_root renderer application in
    let window = descendant_with_identifier renderer (root ()) "outliner.window" in
    dispatch application (Lui_protocol.VisibleRange (window, 9_980, 9_999));
    flush application;
    let requests = List.filter_map (function
      | Model.HydrateOutlinerRowsEffect (_, ids) -> Some ids | _ -> None) (App.model application).pending_effects in
    let requested = List.concat requests in
    check ~msg:"scrolling bounds visible and adjacent content to small requests"
      (List.length requested > 0 && List.length requested <= 80
       && List.for_all (fun ids -> List.length ids <= 32) requests);
    check ~msg:"the final nested block is included in the content request" (List.mem "content-9999" requested);
    let content = List.map (fun id -> { (outline_row id "Hydrated block") with Model.row_loaded = true }) requested in
    send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
      Model.selected_graph_id = Some "graph"; is_outliner_content_patch = true; hydrated_rows = content });
    flush application;
    let current = App.model application in
    let final_rows = if is_tag then current.related_rows else current.outliner_rows in
    check_eq ~msg:"content patches retain the complete outline topology" (List.length final_rows) 10_000;
    let last = List.nth final_rows 9_999 in
    check_eq last.row_title "Hydrated block";
    check_eq ~msg:"hydration preserves nested indentation" last.depth 3;
    check ~msg:"hydrated content becomes available to the mounted row" last.row_loaded;
    check_eq ~msg:"content-only patches preserve graph and page selection" current.selected_graph_id (Some "graph");
    check ~msg:"the final block renders after hydration"
      (descendant_with_identifier renderer (root ()) "outliner.block.content-9999" <> -1)
  ) [false; true]

let empty_cached_rows_remain_renderable_during_hydration () =
  let rows = List.init 96 (fun index -> outline_row ("empty-cache-" ^ string_of_int index)
    (if index mod 2 = 0 then "" else "Block")) in
  let projection = { (empty_core_projection ()) with
    Model.graph_name = Some "Work"; selected_graph_id = Some "graph"; outliner_rows = rows } in
  let current = Model.update (Model.initial ()) (Model.ApplyCoreSnapshot projection) in
  let shells = List.mapi (fun index row -> if index < 32 then row else
    { row with Model.row_title = ""; row_loaded = false }) rows in
  let refreshed = Model.update current (Model.ApplyCoreSnapshot { projection with Model.outliner_rows = shells }) in
  let cached = List.nth (View_rows.retained_outliner_rows refreshed) 40 in
  check ~msg:"an already loaded empty block must not become a loading skeleton"
    (View_rows.page_entry_ready (View_rows.Outline_entry cached));
  check ~msg:"cached empty blocks still request authoritative content"
    (View_rows.unloaded_entry_id (View_rows.Outline_entry cached) = Some "empty-cache-40");
  let fresh = Model.update (Model.initial ()) (Model.ApplyCoreSnapshot { projection with Model.outliner_rows = shells }) in
  let unavailable = List.nth (View_rows.retained_outliner_rows fresh) 40 in
  check ~msg:"a genuinely unloaded block still uses a loading skeleton"
    (not (View_rows.page_entry_ready (View_rows.Outline_entry unavailable)))

let returning_to_a_scrolled_page_keeps_hydrated_rows_mounted () =
  let application = App.create (ios_backend ()) in
  let rows = List.init 96 (fun index -> outline_row
    ("return-" ^ string_of_int index) ("Cached block " ^ string_of_int index)) in
  let shells = List.mapi (fun index row -> if index < 32 then row else
    { row with Model.row_title = ""; markup_json = "[]"; row_loaded = false }) rows in
  let root = { (empty_core_projection ()) with
    Model.graph_name = Some "Work"; selected_graph_id = Some "graph";
    sidebar = { (empty_sidebar_projection ()) with
      selected_page = Some { Model.uuid = "page"; title = "Long page"; page_journal_day = None};
      related_rows = [outline_row "linked-ref" "Linked reference"] };
    outliner_rows = rows; journal_outliner_rows = shells } in
  start application;
  send application (Model.ApplyCoreSnapshot root);
  flush application;
  let renderer = Lui_app.runtime application in
  let page_root () = descendant_with_identifier renderer (main_root renderer application) "pane.selected-page" in
  let window = descendant_with_identifier renderer (page_root ()) "outliner.window" in
  dispatch application (Lui_protocol.VisibleRange (window, 64, 79));
  flush application;
  let mounted = descendant_with_identifier renderer (page_root ()) "outliner.block.return-70" in
  check ~msg:"the distant block is mounted before following a page link" (mounted <> -1);
  send application (Model.RequestAppNode "tag");
  send application (Model.ApplyCoreSnapshot { root with
    Model.outliner_rows = []; sidebar = { root.sidebar with related_rows = [] };
    pending_reference_uuid = Some "tag";
    node_routes = [{ (node_projection "tag" "tag" "Tag" [] []) with Model.node_is_tag = true }] });
  flush application;
  check_eq ~msg:"the covered page keeps linked references while another node is active"
    (List.map (fun row -> row.Model.row_uuid) (App.model application).related_rows) ["linked-ref"];
  send application (Model.BackAppNavigation 1);
  send application (Model.ApplyCoreSnapshot { root with Model.outliner_rows = shells;
    sidebar = { root.sidebar with related_rows = [] }; pending_reference_uuid = Some "page" });
  flush application;
  check_eq ~msg:"returning preserves the hydrated visible block without an empty frame"
    (descendant_with_identifier renderer (page_root ()) "outliner.block.return-70") mounted;
  check_eq ~msg:"returning preserves the same collection and its scroll position"
    (descendant_with_identifier renderer (page_root ()) "outliner.window") window;
  check_eq ~msg:"cached distant content stays available while refreshing"
    (List.nth (App.model application).outliner_rows 70).row_title "Cached block 70";
  check_eq ~msg:"references do not disappear while the returned page refreshes them"
    (List.map (fun row -> row.Model.row_uuid) (App.model application).related_rows) ["linked-ref"];
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    Model.selected_graph_id = Some "graph"; reference_update = Some ("page", []) });
  flush application;
  check_eq ~msg:"an authoritative empty reference response still removes deleted references"
    (App.model application).related_rows []

let search_only_patches_preserve_the_open_outline () =
  let current = { (Model.initial ()) with Model.selected_graph_id = Some "graph";
    search_query = "latest"; search_loading = true;
    outliner_rows = [outline_row "kept" "Keep this block"] } in
  let hit = { Model.hit_uuid = "result"; hit_title = "Result"; hit_journal_day = None; hit_tags = []; breadcrumb = ""; breadcrumbs = []; is_page = true } in
  let projection = { (empty_core_projection ()) with Model.is_search_patch = true;
    selected_graph_id = Some "graph"; projection_search_query = "latest"; search_results = [hit] } in
  let updated = Model.update current (Model.ApplyCoreSnapshot projection) in
  check_eq updated.outliner_rows current.outliner_rows;
  check_eq updated.selected_graph_id current.selected_graph_id;
  check_eq updated.search_result_pages [[hit]];
  let stale = Model.update updated (Model.ApplyCoreSnapshot {projection with Model.projection_search_query = "older"; search_results = []}) in
  check_eq ~msg:"late search responses cannot replace the latest results" stale.search_result_pages [[hit]]

let selected_page_waits_for_blocks_before_showing_empty_state () =
  List.iter (fun cached ->
    let application = App.create (ios_backend ()) in
    let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
    let rows = if cached then
      [{ (outline_row "cached" "Cached content") with Model.page_id = "page-a";
         journal_title = Some "Project"; journal_day = Some 20261019 }] else [] in
    let sidebar = { (empty_sidebar_projection ()) with Model.recent_pages = [page] } in
    start application;
    send application (apply_core_snapshot None sidebar [] false "" [] [] None
      None [] [] rows false []);
    send application (Model.SelectSidebarPage "page-a");
    flush application;
    let renderer = Lui_app.runtime application in
    let root = main_root renderer application in
    check_eq ~msg:"only loaded cached pages offer a trailing placeholder"
      (descendant_with_identifier renderer root "button.outliner.placeholder.page-a" <> -1) cached;
    check_eq ~msg:"only uncached pages show their loading state"
      (descendant_with_identifier renderer root "status.page-loading" <> -1) (not cached);
    let selected = { sidebar with Model.selected_page = Some page } in
    send application (apply_core_snapshot None selected [] false "" [] [] None
      None [] [] [] false []);
    flush application;
    check ~msg:"confirmed empty pages expose an editable placeholder"
      (descendant_with_identifier renderer (main_root renderer application)
         "button.outliner.placeholder.page-a" <> -1);
    check_eq ~msg:"the authoritative empty response finishes loading"
      (descendant_with_identifier renderer (main_root renderer application)
         "status.page-loading") (-1)
  ) [false; true]

let reselecting_the_current_page_preserves_loaded_rows () =
  List.iter (fun is_tag ->
    let application = App.create (ios_backend ()) in
    let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
    let other = {page with Model.uuid = "page-b"; title = "Other project"} in
    let rows = thousand_nested_rows () in
    let sidebar = { (empty_sidebar_projection ()) with
      Model.recent_pages = [ other; page ]; selected_page = Some page;
      selected_page_is_tag = is_tag;
      related_rows = if is_tag then rows else [] } in
    start application;
    send application (apply_core_snapshot None sidebar [] false "" [] [] None
      None [] [] (if is_tag then [] else rows) false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let root = main_root renderer application in
    let first = descendant_with_identifier renderer root "outliner.block.large-0" in
    send application Model.OpenSidebar;
    send application (Model.SelectSidebarPage "page-a");
    flush application;
    check_eq ~msg:"reselecting a loaded page retains its block identity during refresh"
      (descendant_with_identifier renderer (main_root renderer application)
         "outliner.block.large-0") first;
    check_eq ~msg:"reselecting a tag keeps its kind and reference rows"
      (App.model application).selected_page_is_tag is_tag;
    check ~msg:"reselecting the already loaded root does not request another full snapshot"
      (not (List.exists (function Model.SelectSidebarPageEffect _ -> true | _ -> false)
        (App.model application).pending_effects));
    check_eq ~msg:"reselecting a loaded page keeps its position in Recent"
      (App.model application).recent_pages [other; page];
    check_eq ~msg:"a loaded page never returns to a loading placeholder"
      (descendant_with_identifier renderer (main_root renderer application)
         "status.page-loading") (-1)
  ) [false; true]

let projected_markup_renders_through_the_native_rich_block_extension () =
  let application = App.create (ios_backend ()) in
  let done_status =
    {
      Model.uuid = "done";
      ident = Some "logseq.property/status.done";
      title = "Done";
      icon_type = None;
      icon_id = None;
      icon_color = None;
    }
  in
  let row =
    {
      (outline_row "block-a" "See [[Project]]") with
      Model.markup_json =
        "[{\"type\":\"nodeReference\",\"uuid\":\"page-a\",\"title\":\"Project\"}]";
      has_children = true;
      row_status = Some done_status;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let rendered_row =
    descendant_with_identifier renderer outliner "outliner.block.block-a"
  in
  let rich_content = native_row application rendered_row in
  let payload = native_row_payload application rendered_row in
  check_eq ~msg:"completed styling reaches the native row"
    (Yojson.Basic.Util.member "completed" payload) (`Bool true);
  check_eq ~msg:"native rows retain draggable block identity"
    (Yojson.Basic.Util.member "uuid" payload) (`String "block-a");
  check_eq ~msg:"projected links retain their native markup"
    (Yojson.Basic.Util.member "markup" payload)
    (Yojson.Basic.from_string row.markup_json);
  check_eq ~msg:"native disclosure receives child state"
    (Yojson.Basic.Util.member "hasChildren" payload) (`Bool true);
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( rich_content,
         "outliner-block-row",
         "drag-start",
         Lui_protocol.String_map.singleton "uuid"
           (Lui_protocol.StringValue "block-a") ));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( rich_content,
         "outliner-block-row",
         "drop",
         Lui_protocol.String_map.empty
         |> Lui_protocol.String_map.add "uuid"
              (Lui_protocol.StringValue "target-a")
         |> Lui_protocol.String_map.add "placement"
              (Lui_protocol.StringValue "before") ));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( rich_content,
         "outliner-block-row",
         "open-node",
         Lui_protocol.String_map.singleton "uuid"
           (Lui_protocol.StringValue "page-a") ));
  dispatch application
    (Lui_protocol.ExtensionEvent
       ( rich_content,
         "outliner-block-row",
         "edit",
         Lui_protocol.String_map.singleton "uuid"
           (Lui_protocol.StringValue "block-a") ));
  flush application;
  check_eq ~msg:"rich node references return to LG-owned navigation"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "page-a" ];
  check_eq ~msg:"native rich-content events return to the typed LG reducer"
    (App.model application).pending_effects
    [
      Model.LongPressOutlinerBlockEffect (1, "block-a");
      Model.DropOutlinerBlocksEffect (2, "target-a", "before");
      Model.OpenAppNodeEffect (3, "page-a");
      Model.TapOutlinerBlockEffect (4, "block-a");
    ]

let projected_assets_render_and_open_through_the_native_extension () =
  let application = App.create (ios_backend ()) in
  let row =
    {
      (outline_row "asset-a" "Photo.jpg") with
      Model.is_asset = true;
      asset_type = Some "image/jpeg";
      local_path = Some "Assets/Photo.jpg";
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let rendered_row =
    descendant_with_identifier renderer outliner "outliner.block.asset-a"
  in
  let payload = native_row_payload application rendered_row in
  check_eq ~msg:"asset identity reaches the native row"
    (Yojson.Basic.Util.member "isAsset" payload) (`Bool true);
  check_eq ~msg:"asset content type reaches the native preview"
    (Yojson.Basic.Util.member "assetType" payload) (`String "image/jpeg");
  check_eq ~msg:"cached image path reaches the native preview"
    (Yojson.Basic.Util.member "localPath" payload) (`String "Assets/Photo.jpg");
  check_eq ~msg:"mounting images never opens a generic file preview"
    (App.model application).pending_effects []

let outliner_row_press_publishes_a_typed_core_effect () =
  let current = Model.initial () in
  let editing = Model.update current (Model.BeginOutlinerEdit "block-a") in
  check_eq ~msg:"tapBlock crosses the LG effect boundary"
    editing.pending_effects
    [ Model.TapOutlinerBlockEffect (1, "block-a") ];
  check_eq ~msg:"outliner effects share the monotonic effect sequence"
    editing.next_effect_id 2

let kotlin_rich_rows_own_their_primary_tap () =
  let row = outline_row "block-a" "Linked block" in
  check_eq
    ~msg:"Kotlin rich content avoids a competing whole-row primary tap"
    (View_base.outliner_row_list_item_press_enabled_
       Lui_protocol.KotlinHost row)
    false;
  check_eq
    ~msg:"Kotlin non-PDF asset rows retain their whole-row presentation action"
    (View_base.outliner_row_list_item_press_enabled_
       Lui_protocol.KotlinHost
       { row with Model.is_asset = true })
    true;
  check_eq
    ~msg:"Kotlin PDF titles own their tap without the vertically centered list item"
    (View_base.outliner_row_list_item_press_enabled_
       Lui_protocol.KotlinHost
       { row with Model.is_asset = true; asset_type = Some "application/pdf" })
    false;
  check_eq
    ~msg:"Kotlin page rows retain their whole-row navigation action"
    (View_base.outliner_row_list_item_press_enabled_
       Lui_protocol.KotlinHost
       { row with Model.opens_as_page = true })
    true;
  check_eq
    ~msg:
      "SwiftUI rows keep native list item editing outside the bullet \
       control"
    (View_base.outliner_row_list_item_press_enabled_
       Lui_protocol.SwiftUIHost row)
    true

let active_page_actions_use_typed_core_and_platform_effects () =
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let asset =
    {
      (outline_row "asset-a" "Photo.jpg") with
      Model.is_asset = true;
      asset_type = Some "image/jpeg";
      local_path = Some "Assets/Photo.jpg";
    }
  in
  let current =
    {
      (Model.initial ()) with
      Model.selected_page = Some page;
      outliner_rows = [ asset ];
    }
  in
  let favorited = Model.update current Model.ToggleActivePageFavorite in
  let shared = Model.update favorited Model.ShareActivePage in
  let requested = Model.update shared Model.RequestDeleteActiveNode in
  let deleted = Model.update requested Model.ConfirmDeleteActiveNode in
  check_eq ~msg:"favorite changes cross the semantic core boundary"
    favorited.pending_effects
    [ Model.SetPageFavoriteEffect (1, "page-a", true) ];
  check_eq
    ~msg:
      "sharing carries rendered text and unique local assets to the \
       platform"
    shared.pending_effects
    [
      Model.SetPageFavoriteEffect (1, "page-a", true);
      Model.PresentPageShareEffect
        (2, "Project\n- Photo.jpg", [ "Assets/Photo.jpg" ]);
    ];
  check_eq ~msg:"page deletion requires explicit confirmation"
    requested.pending_node_deletion (Some (Model.PageToDelete page));
  check_eq ~msg:"confirmation stages deletion while keeping the current page visible"
    deleted.pending_effects
    [
      Model.SetPageFavoriteEffect (1, "page-a", true);
      Model.PresentPageShareEffect
        (2, "Project\n- Photo.jpg", [ "Assets/Photo.jpg" ]);
      Model.DeletePageEffect (3, "page-a");
    ];
  let deleting = Model.update deleted (Model.DequeueEffect 3) in
  let warning = "This page has child pages. Move or delete them first." in
  let failed = Model.update deleting (Model.ResolveEffect (3, false, warning)) in
  check_eq ~msg:"the page remains selected when deletion fails" failed.selected_page (Some page);
  check_eq failed.pending_node_deletion (Some (Model.PageDeletionWarning warning));
  check_eq failed.pending_effects (List.filter (fun pending -> Model.effect_id pending <> 3) deleted.pending_effects);
  let completed = Model.update deleting (Model.ResolveEffect (3, true, "")) in
  check ~msg:"successful deletion leaves the selected page"
    (List.mem (Model.ClearSelectedPageEffect 4) completed.pending_effects)

let page_delete_dialog_exposes_stable_material_actions () =
  let application = App.create (kotlin_backend ()) in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let sidebar =
    { (empty_sidebar_projection ()) with Model.selected_page = Some page }
  in
  start application;
  send application
    (apply_core_snapshot None sidebar [] true "" [] [] None None [] [] []
       false []);
  send application Model.RequestDeleteActiveNode;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  check ~msg:"the Material confirmation exposes its dialog root"
    (descendant_with_identifier renderer root "dialog.page-delete" <> -1);
  check ~msg:"the Material confirmation exposes an independent cancel action"
    (descendant_with_identifier renderer root "button.page-delete.cancel"
    <> -1);
  check ~msg:"the Material confirmation exposes an independent delete action"
    (descendant_with_identifier renderer root "button.page-delete.confirm"
    <> -1)

let zoomed_journal_block_has_a_block_delete_action () =
  let app = App.create (kotlin_backend ()) in
  let uuid = "journal-child" and journal = "journal-page" in
  let page_route = node_projection journal journal "Journal" [] [] in
  let block_route = node_projection uuid journal "Journal entry" [] [] in
  let snapshot = { (empty_core_projection ()) with
    selected_graph_id = Some "work"; applied_server_t = Some 42;
    sidebar = { (empty_sidebar_projection ()) with selected_page = Some { uuid = journal; title = "Journal"; page_journal_day = None} };
    node_routes = [page_route] } in
  start app;
  send app (Model.RequestAppNode journal);
  send app (Model.ApplyCoreSnapshot snapshot);
  flush app;
  let runtime = Lui_app.runtime app in
  let find = descendant_with_identifier runtime (Lui_app.root_node app) in
  check ~msg:"the journal has a page delete action before opening the block"
    (find "button.page.delete" <> -1);
  send app (Model.RequestAppNode uuid);
  flush app;
  check_eq ~msg:"a pending block route cannot delete the journal"
    (find "button.page.delete") (-1);
  send app (Model.ApplyCoreSnapshot { snapshot with node_routes = [page_route; block_route] });
  flush app;
  let delete = find "button.block.delete" in
  check ~msg:"the zoomed block has a delete action" (delete <> -1);
  check_eq ~msg:"the journal page is never the target of a zoomed block action"
    (find "button.page.delete") (-1);
  dispatch app (Lui_protocol.Press delete); flush app;
  let dialog = find "dialog.page-delete" in
  check_eq (property_string runtime dialog Lui_protocol.TextValue) "Delete block?";
  dispatch app (Lui_protocol.Press (find "button.page-delete.confirm")); flush app;
  let delete_id = List.find_map (function
    | Model.DeleteBlockEffect (id, target, cursor) ->
      check_eq ~msg:"delete is scoped to the zoomed block" target uuid;
      check_eq cursor 42;
      Some id
    | _ -> None) (App.model app).pending_effects |> Option.get in
  check_eq (App.model app).app_navigation_path [Model.NodeRoute journal; Model.NodeRoute uuid];
  send app (Model.DequeueEffect delete_id);
  send app (Model.ResolveEffect (delete_id, false, "Stale cursor")); flush app;
  check_eq ~msg:"a rejected deletion leaves the block open"
    (App.model app).app_navigation_path [Model.NodeRoute journal; Model.NodeRoute uuid];
  dispatch app (Lui_protocol.Press (find "button.block.delete")); flush app;
  dispatch app (Lui_protocol.Press (find "button.page-delete.confirm")); flush app;
  let retry_id = List.find_map (function
    | Model.DeleteBlockEffect (id, _, _) -> Some id | _ -> None)
    (App.model app).pending_effects |> Option.get in
  send app (Model.DequeueEffect retry_id);
  send app (Model.ResolveEffect (retry_id, true, "")); flush app;
  check_eq ~msg:"a successful block deletion returns to the journal"
    (App.model app).app_navigation_path [Model.NodeRoute journal]


let connection_menu_matches_active_page_actions () =
  let application = App.create (ios_backend ()) in
  let page = { Model.uuid = "page-a"; title = "Project"; page_journal_day = None} in
  let sidebar =
    {
      (empty_sidebar_projection ()) with
      Model.favorites = [ page ];
      selected_page = Some page;
    }
  in
  start application;
  send application
    (Model.ApplyCoreSnapshot
       { (empty_core_projection ()) with
         sidebar;
         selected_graph_id = Some "test-graph";
         sync_connected = true;
         collaboration_update = Some (`Assoc ["graphId", `String "test-graph"]);
       });
  flush application;
  check ~msg:"collaboration is available on the active page"
    (View_collaboration.ready (App.model application));
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let connection =
    descendant_with_identifier renderer navigation "button.connection"
  in
  check ~msg:"active pages expose the native overflow menu"
    (connection <> -1);
  check_eq ~msg:"the native action label reflects favorite state"
    (descendant_count_with_property_string renderer connection
       Lui_protocol.TextValue "Unfavorite")
    1;
  check_eq ~msg:"active pages expose the share action"
    (descendant_count_with_property_string renderer connection
       Lui_protocol.TextValue "Share")
    1;
  check_eq ~msg:"page overflow excludes Comments when collaboration is available"
    (descendant_count_with_property_string renderer connection
       Lui_protocol.TextValue "Comments")
    0;
  check_eq ~msg:"page overflow excludes graph settings"
    (descendant_count_with_property_string renderer connection
       Lui_protocol.TextValue "Settings")
    0;
  dispatch application
    (Lui_protocol.Press
       (menu_item_with_text renderer connection "Unfavorite"));
  flush application;
  check_eq ~msg:"the native favorite action keeps its typed LG event"
    (App.model application).pending_effects
    [ Model.SetPageFavoriteEffect (1, "page-a", false) ]

let page_and_block_overflow_keeps_one_native_icon () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  let renderer = Lui_app.runtime application in
  let page_a = { Model.uuid = "page-a"; title = "Project A"; page_journal_day = None} in
  let page_b = { Model.uuid = "page-b"; title = "Project B"; page_journal_day = None} in
  let project page routes =
    send application
      (Model.ApplyCoreSnapshot
         { (empty_core_projection ()) with
           selected_graph_id = Some "work";
           sidebar = { (empty_sidebar_projection ()) with selected_page = page };
           node_routes = routes });
    flush application
  in
  let check_overflow () =
    let navigation = extension_node application "native-navigation-stack" in
    let trigger = descendant_with_identifier renderer navigation "button.connection" in
    let cell = parent_with_child_identifier renderer navigation "button.connection" in
    check ~msg:"pages and blocks expose the same overflow control" (trigger <> -1);
    check_eq ~msg:"the overflow uses one native glyph without a separate ring layer"
      (children renderer cell) [ trigger ];
    check_eq ~msg:"the overflow icon keeps its horizontal ellipsis identity"
      (property_string renderer trigger Lui_protocol.InlineIconName) "app:more-horiz";
    check_eq ~msg:"the overflow keeps a stable 44-point hit target"
      (property_int renderer cell Lui_protocol.WidthValue) 44;
    check_eq ~msg:"the overflow keeps a square hit target"
      (property_int renderer cell Lui_protocol.HeightValue) 44;
    trigger
  in
  project (Some page_a) [];
  let initial = check_overflow () in
  project (Some page_b) [];
  check_eq ~msg:"page switching retains the overflow trigger" (check_overflow ()) initial;
  send application (Model.RequestAppNode "child");
  project (Some page_b) [ node_projection "child" "page-b" "Child block" [] [] ];
  check_eq ~msg:"opening a block retains the overflow trigger" (check_overflow ()) initial;
  send application (Model.BackAppNavigation 1);
  project (Some page_b) [];
  check_eq ~msg:"returning from a block retains the overflow trigger" (check_overflow ()) initial;
  project None [];
  check ~msg:"journals retain their calendar entry"
    (descendant_with_identifier renderer (Lui_app.root_node application)
       "button.journal-calendar" <> -1);
  project (Some page_a) [];
  ignore (check_overflow ())

let native_toolbar_navigation_replay () =
  let batches = ref [] in
  let stages = ref [] in
  let backend = { (ios_backend ()) with Lui_protocol.apply_batch =
    (fun batch -> batches := Lui_wire.encode_batch batch :: !batches; true) } in
  let application = App.create backend in
  let pages = List.mapi (fun index title ->
    { Model.uuid = "toolbar-page-" ^ string_of_int index; title; page_journal_day = None })
    [ "DB release checklist"; "Logseq public roadmap"; "CLI TODOs for next round";
      "Logseq Pro"; "invalid-data";
      "A very long page title that must never hide the overflow control" ] in
  let record name =
    stages := `Assoc ["name", `String name;
      "patches", `List (List.map (fun json -> `String json) (List.rev !batches))] :: !stages;
    batches := []
  in
  let project page routes =
    send application (Model.ApplyCoreSnapshot
      { (empty_core_projection ()) with selected_graph_id = Some "toolbar-replay";
        graph_name = Some "Toolbar replay"; sync_connected = true;
        outliner_rows = [{ (outline_row "toolbar-row" "Page content") with page_id = page.uuid }];
        sidebar = { (empty_sidebar_projection ()) with selected_page = Some page;
          favorites = pages };
        node_routes = routes });
    flush application;
    let renderer = Lui_app.runtime application in
    let navigation = extension_node application "native-navigation-stack" in
    check ~msg:"the active page keeps its overflow action"
      (descendant_with_identifier renderer navigation "button.connection" <> -1);
    check_eq ~msg:"the active page toolbar has no standalone sync action"
      (descendant_with_identifier renderer navigation "sync.connected") (-1)
  in
  start application;
  List.iteri (fun index page -> project page []; record ("page-" ^ string_of_int index)) pages;
  let page = List.hd pages in
  send application (Model.RequestAppNode "child");
  project page [{ (node_projection "child" page.uuid "Child block with a long title" [] []) with
    node_outliner_rows = [{ (outline_row "child" "Child block with a long title") with page_id = page.uuid }] }];
  record "block";
  send application (Model.BackAppNavigation 1);
  project page [];
  record "back";
  match Sys.getenv_opt "LOGSEQ_TOOLBAR_REPLAY_OUTPUT" with
  | None -> ()
  | Some path -> Yojson.Basic.to_file path (`List (List.rev !stages))

let outliner_structure_controls_use_native_navigation_and_core_effects () =
  let collapsed =
    Model.update (Model.initial ())
      (Model.ToggleOutlinerCollapsed "parent")
  in
  let zoomed = Model.update collapsed (Model.RequestAppNode "parent") in
  check_eq ~msg:"collapse crosses the LG effect boundary"
    collapsed.pending_effects
    [ Model.ToggleOutlinerCollapsedEffect (1, "parent") ];
  check_eq
    ~msg:"zoom enters the native route through the ordered core effect queue"
    zoomed.pending_effects
    [
      Model.ToggleOutlinerCollapsedEffect (1, "parent");
      Model.OpenAppNodeEffect (2, "parent");
    ];
  check_eq ~msg:"zoom is represented in the native navigation path"
    zoomed.app_navigation_path
    [ Model.NodeRoute "parent" ];
  check_eq ~msg:"both structure controls advance stable effect IDs"
    zoomed.next_effect_id 3

let outliner_task_status_selection_uses_the_core_event_boundary () =
  let todo =
    Model.task_status "todo" "logseq.property/status.todo" "Todo" "Todo"
  in
  let done_status =
    Model.task_status "done" "logseq.property/status.done" "Done" "Done"
  in
  let current =
    { (Model.initial ()) with Model.task_statuses = [ todo; done_status ] }
  in
  let chosen =
    Model.update current (Model.SetOutlinerTaskStatus ("block-a", "done"))
  in
  check_eq
    ~msg:"status changes use one direct typed outliner core boundary"
    chosen.pending_effects
    [ Model.SetOutlinerTaskStatusEffect (1, "block-a", done_status) ]

let tweak_order_backend () =
  let open Lui_protocol in
  let descendants = Hashtbl.create 64 in
  let tweaks = Hashtbl.create 16 in
  let failures = ref [] in
  let children id = Option.value ~default:[] (Hashtbl.find_opt descendants id) in
  let unlink id =
    Hashtbl.filter_map_inplace (fun _ values -> Some (List.filter ((<>) id) values)) descendants
  in
  let rec drop id =
    List.iter drop (children id);
    Hashtbl.remove descendants id;
    Hashtbl.remove tweaks id
  in
  let rec validate id =
    if Hashtbl.mem tweaks id then
      match children id with
      | [child] -> validate child
      | values -> failures := (id, List.length values) :: !failures
  in
  let backend = { backend_profile = profile IOS SwiftUIHost;
    apply_batch = (fun batch ->
      List.iter (function
        | CreateExtension (id, identifier, _) ->
          if List.mem identifier ["liquid-glass"; "native-adaptive-insets";
            "native-navigation-title"; "native-control-tint"] then
            Hashtbl.replace tweaks id ()
        | InsertChild (parent, child, index) ->
          validate child;
          let values = children parent in
          Hashtbl.replace descendants parent
            (List.filteri (fun i _ -> i < index) values @ [child]
             @ List.filteri (fun i _ -> i >= index) values)
        | RemoveChild (parent, child) ->
          Hashtbl.replace descendants parent (List.filter ((<>) child) (children parent))
        | DetachSubtree id -> unlink id; drop id
        | DropNode id -> unlink id; Hashtbl.remove descendants id; Hashtbl.remove tweaks id
        | _ -> ()) batch.ops;
      true) } in
  backend, failures

let ios_tweak_mounts_keep_children_before_attachment () =
  let backend, failures = tweak_order_backend () in
  let application = App.create backend in
  let assert_order stage =
    flush application;
    check_eq ~msg:(stage ^ " attaches only complete platform tweaks") !failures []
  in
  start application;
  assert_order "signed out";
  let row = outline_row "editing" "Draft" in
  let todo = Model.task_status "todo" "logseq.property/status.todo" "Todo" "Todo" in
  let projection = { (empty_core_projection ()) with
    selected_graph_id = Some "test-graph"; outliner_rows = [row]; task_statuses = [todo] } in
  send application (Model.ApplyCoreSnapshot projection);
  assert_order "journals";
  let editing = { Model.editing_uuid = "editing"; editing_is_task = None; editing_title = "Draft"; caret_utf16_offset = 5 } in
  let editing_projection = { projection with projection_outliner_editing = Some editing } in
  send application (Model.ApplyCoreSnapshot editing_projection);
  assert_order "editor";
  let find_toolbar_control identifier =
    descendant_with_identifier (Lui_app.runtime application)
      (extension_node application "native-search-presentation") identifier
  in
  check ~msg:"editing mounts the toolbar"
    (find_toolbar_control "button.outliner.editor.hideKeyboard" <> -1);
  send application (Model.ChangeOutlinerText ("editing", "Draft text", 10));
  assert_order "typing";
  send application (Model.SetOutlinerTaskStatus ("editing", "todo"));
  send application (Model.ApplyCoreSnapshot { editing_projection with
    task_statuses = [todo]; outliner_rows = [{ row with row_status = Some todo }];
    projection_outliner_editing = Some { editing with editing_title = "Draft text"; caret_utf16_offset = 10 } });
  assert_order "Todo";
  check_eq ~msg:"the toolbar reflects the changed task status"
    (property_string (Lui_app.runtime application)
       (find_toolbar_control "button.outliner.editor.task") Lui_protocol.AccessibilityLabel)
    "Task: Todo";
  send application (Model.PerformOutlinerToolbarAction "hideKeyboard");
  let resolve_effects () =
    List.iter (fun eff ->
      let id = Model.effect_id eff in
      send application (Model.DequeueEffect id);
      send application (Model.ResolveEffect (id, true, "")))
      (App.model application).pending_effects
  in
  resolve_effects ();
  send application (Model.ApplyCoreSnapshot projection);
  assert_order "hide keyboard";
  check ~msg:"hide keyboard restores capture and search"
    (descendant_with_identifier (Lui_app.runtime application)
       (native_bottom_chrome (Lui_app.runtime application) application) "button.search" <> -1);
  send application (Model.ApplyCoreSnapshot { projection with
    projection_outliner_selected_block_ids = ["editing"] });
  assert_order "selection toolbar";
  send application (Model.PerformOutlinerToolbarAction "delete");
  resolve_effects ();
  send application (Model.ApplyCoreSnapshot projection);
  assert_order "selection delete returns to capture";
  send application Model.OpenSettings;
  assert_order "settings";
  send application (Model.ChooseSettingsLanguage "zh-CN");
  assert_order "language change";
  send application Model.DismissSettings;
  assert_order "dismiss settings";
  send application Model.OpenSearch;
  send application (Model.RequestSearchNode "page");
  resolve_effects ();
  let route = { (node_projection "page" "page" "Page" [] []) with
    node_outliner_rows = [row]; node_outliner_editing = Some editing } in
  send application (Model.ApplyCoreSnapshot { projection with node_routes = [route];
    projection_outliner_editing = Some editing });
  assert_order "search editor";
  check ~msg:"the search destination mounts its editor toolbar"
    (find_toolbar_control "button.outliner.editor.hideKeyboard" <> -1);
  send application (Model.PerformOutlinerToolbarAction "hideKeyboard");
  resolve_effects ();
  send application (Model.ApplyCoreSnapshot { projection with
    node_routes = [{ route with node_outliner_editing = None }] });
  assert_order "hide search keyboard";
  let invalid_backend, invalid = tweak_order_backend () in
  ignore (invalid_backend.Lui_protocol.apply_batch { generation = 1; ops = [
    Lui_protocol.CreateExtension (2, "liquid-glass", "");
    Lui_protocol.InsertChild (1, 2, 0)] });
  check_eq ~msg:"the ordering check rejects an incomplete tweak" !invalid [(2, 0)]

let kotlin_outliner_markers_match_ios_visual_metrics () =
  let application = App.create (kotlin_backend ()) in
  let todo =
    Model.task_status "todo" "logseq.property/status.todo" "Todo" "Todo"
  in
  let done_status =
    Model.task_status "done" "logseq.property/status.done" "Done" "Done"
  in
  let row =
    {
      (outline_row "block-a" "Ship it") with
      Model.row_status = Some todo;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let native_row =
    descendant_with_extension renderer application root "outliner-block-row"
  in
  check ~msg:"Kotlin renders outliner rows with the native outliner-block-row extension"
    (native_row <> -1);
  let payload_json node_id =
    match extension_property application node_id "payload" with
    | Some (Lui_protocol.StringValue json) -> Yojson.Basic.from_string json
    | _ -> `Null
  in
  let status_field payload key =
    Yojson.Basic.Util.(payload |> member "status" |> member key |> to_string)
  in
  let initial_payload = payload_json native_row in
  check_eq ~msg:"Kotlin row payload carries the Todo status icon"
    (status_field initial_payload "icon") "app:task-todo";
  check_eq ~msg:"Kotlin row payload carries the Todo status color"
    (status_field initial_payload "foreground") "task-todo";
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       None None [] []
       [ { row with Model.row_status = Some done_status } ]
       true []);
  flush application;
  let updated_root = main_root renderer application in
  let updated_native_row =
    descendant_with_extension renderer application updated_root "outliner-block-row"
  in
  check_eq ~msg:"a retained Kotlin native row keeps its node identity on status change"
    updated_native_row native_row;
  let updated_payload = payload_json updated_native_row in
  check_eq ~msg:"a retained Kotlin row replaces the task glyph when status changes"
    (status_field updated_payload "icon") "app:task-done";
  check_eq ~msg:"retained status changes update to the master Done color"
    (status_field updated_payload "foreground") "task-done"

let ios_rows_use_one_native_layout_and_keep_typed_actions () =
  check_eq (Lui_extension.fingerprint (View.outliner_block_row_schema ()))
    "lui-extension-v1|18:outliner-block-row|profiles:android/kotlin,ios/swiftui|standard-children:1|children:|properties:7:payload:string:required:none|events:10:drag-start[4:uuid:string:required],10:long-press[4:uuid:string:required],10:remove-tag[4:uuid:string:required],10:set-status[4:uuid:string:required,5:count:int:required],11:menu-action[7:payload:string:required],12:set-priority[8:priority:string:required],16:toggle-selection[4:uuid:string:required],4:drop[4:uuid:string:required,9:placement:string:required],4:edit[18:caret-utf16-offset:int:optional,4:uuid:string:required],8:collapse[4:uuid:string:required],9:open-node[4:uuid:string:required]";
  let application = App.create (ios_backend ()) in
  let row = { (outline_row "native-row" "Native title") with
    Model.depth = 3; has_children = true;
    tags = [{ Model.uuid = "tag"; title = "Tag"; page_journal_day = None}] } in
  start application;
  send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] [] None None [] [] [row] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let native = descendant_with_extension renderer application root "outliner-block-row" in
  check ~msg:"iOS uses one native layout per block" (native <> -1);
  let payload = match extension_property application native "payload" with
    | Some (Lui_protocol.StringValue value) -> Yojson.Basic.from_string value
    | _ -> failwith "Native row payload missing" in
  let open Yojson.Basic.Util in
  check_eq (payload |> member "depth") (`Int 3);
  check_eq (payload |> member "title") (`String "Native title");
  let emit name = dispatch application (Lui_protocol.ExtensionEvent
    (native, "outliner-block-row", name,
      Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "native-row"))) in
  dispatch application (Lui_protocol.ExtensionEvent
    (native, "outliner-block-row", "set-status",
      Lui_protocol.String_map.empty
      |> Lui_protocol.String_map.add "uuid" (Lui_protocol.StringValue "native-row")
      |> Lui_protocol.String_map.add "count" (Lui_protocol.IntValue (-1))));
  flush application;
  check_eq ~msg:"invalid native task selections do not mutate the graph"
    (App.model application).pending_effects [];
  emit "collapse";
  emit "edit";
  flush application;
  check_eq (App.model application).pending_effects
    [Model.ToggleOutlinerCollapsedEffect (1, "native-row"); Model.TapOutlinerBlockEffect (2, "native-row")]

let outliner_rows_render_status_tags_and_sync_failures () =
  let application = App.create (ios_backend ()) in
  let todo =
    Model.task_status "todo" "logseq.property/status.todo" "Todo" "Todo"
  in
  let tag = { Model.uuid = "tag-a"; title = "Project"; page_journal_day = None} in
  let row =
    {
      (outline_row "block-a" "Ship it") with
      Model.row_status = Some todo;
      tags = [ tag ];
      sync_status = Some "failed";
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let rendered_row =
    descendant_with_identifier renderer root "outliner.block.block-a"
  in
  let payload = native_row_payload application rendered_row in
  let open Yojson.Basic.Util in
  check_eq (payload |> member "status" |> member "uuid") (`String "todo");
  check_eq (payload |> member "status" |> member "icon") (`String "app:task-todo");
  check_eq (payload |> member "tags")
    (`List [`Assoc ["uuid", `String "tag-a"; "title", `String "Project"]]);
  check_eq ~msg:"failed sync stays visible in the native row"
    (payload |> member "syncFailed") (`Bool true);
  dispatch application (Lui_protocol.ExtensionEvent
    (native_row application rendered_row, "outliner-block-row", "open-node",
      Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "tag-a")));
  flush application;
  check_eq ~msg:"native tag presses retain typed navigation"
    (App.model application).app_navigation_path [Model.NodeRoute "tag-a"]

let existing_outliner_tag_menus_remove_from_the_owning_node () =
  List.iter (fun backend ->
    let application = App.create (backend ()) in
    start application;
    let row = { (outline_row "block-a" "Ship it") with
      Model.tags = [{Model.uuid = "tag-a"; title = "Project"; page_journal_day = None}] } in
    send application (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
      None None [] [] [row] false []);
    flush application;
    let renderer = Lui_app.runtime application in
    let root = main_root renderer application in
    let rendered = descendant_with_identifier renderer root "outliner.block.block-a" in
    let native = native_row application rendered in
    if native <> -1 then (
      let payload = native_row_payload application rendered in
      check_eq ~msg:"the existing native tag offers a removal menu"
        (Yojson.Basic.Util.member "canRemoveTags" payload) (`Bool true);
      dispatch application (Lui_protocol.ExtensionEvent (native, "outliner-block-row", "remove-tag",
        Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "tag-a"))))
    else (
      let menu = descendant_with_identifier renderer rendered "button.block-tag.remove.block-a.tag-a" in
      check ~msg:"the existing tag offers a removal menu on Kotlin" (menu <> -1);
      dispatch application (Lui_protocol.Press menu));
    flush application;
    let payload = List.find_map (function Model.NodePropertyEffect (_, _, body) -> Some (Yojson.Basic.from_string body)
      | _ -> None) (App.model application).pending_effects |> Option.get in
    let open Yojson.Basic.Util in
    check_eq (member "action" payload) (`String "removeTag");
    check_eq ~msg:"removal targets the owning block, not the tag page" (member "blockUuid" payload) (`String "block-a");
    check_eq (member "tagUuid" payload) (`String "tag-a")) [ios_backend; kotlin_backend]

let outliner_long_press_selection_and_toolbar_use_typed_effects () =
  let application = App.create (ios_backend ()) in
  let row = outline_row "parent" "Parent" in
  start application;
  send application (Model.ApplyViewportWidth 393);
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [ "parent" ] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let chrome = native_bottom_chrome renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let rendered_row =
    descendant_with_identifier renderer outliner "outliner.block.parent"
  in
  let navigation = extension_node application "native-navigation-stack" in
  let toolbar = descendant_with_identifier renderer chrome "toolbar.outliner.selection"
  in
  check_eq ~msg:"selection uses the system bottom-toolbar capsules"
    (property renderer toolbar Lui_protocol.PlacementValue)
    (Some (Lui_protocol.StringValue "bottom"));
  check_eq ~msg:"compact selection actions leave room for at least five controls"
    (property_int renderer toolbar Lui_protocol.Gap) 2;
  let selection_buttons = children renderer toolbar in
  let copy_button = descendant_with_identifier renderer toolbar "button.outliner.selection.copy" in
  check ~msg:"the selected block is projected into retained row state"
    (property_bool renderer rendered_row Lui_protocol.Selected);
  check_eq ~msg:"selection exposes main's stable toolbar identifier"
    (property_string renderer toolbar Lui_protocol.AccessibilityIdentifier)
    "toolbar.outliner.selection";
  check_eq ~msg:"selection actions keep main's automation identifiers"
    (property_string renderer copy_button
       Lui_protocol.AccessibilityIdentifier)
    "button.outliner.selection.copy";
  List.iter
    (fun (index, icon) ->
       let button = List.nth selection_buttons index in
       check_eq ~msg:"selection actions retain main's iconography"
         (property_string renderer button Lui_protocol.InlineIconName)
         icon;
       check_eq ~msg:"selection actions display icons without captions"
         (property renderer button Lui_protocol.TextValue)
         None;
       check_eq ~msg:"selection actions retain a 44-point hit target"
         (property_int renderer button Lui_protocol.WidthValue)
         44)
    [
      (1, "app:toolbar-outdent");
      (2, "app:toolbar-indent");
      (3, "app:toolbar-move-up");
      (4, "app:toolbar-move-down");
      (5, "app:toolbar-copy");
      (6, "app:toolbar-tag");
    ];
  let native_toolbar = extension_node application "native-outliner-selection-toolbar" in
  let menu_actions = match extension_property application native_toolbar "more-actions" with
    | Some (Lui_protocol.StringValue value) -> Yojson.Basic.(Util.to_list (from_string value))
    | _ -> failwith "Native selection menu actions missing" in
  let open Yojson.Basic.Util in
  check_eq ~msg:"the native menu exposes the selection actions in order"
    (List.map (member "action") menu_actions)
    [`String "copy"; `String "cut"; `String "copyReference"; `String "copyURL"; `String "delete"];
  check_eq ~msg:"the native menu marks Delete as destructive"
    (menu_actions |> List.find (fun item -> member "action" item = `String "delete") |> member "destructive")
    (`Bool true);
  let done_button = descendant_with_identifier renderer navigation "button.outliner.selection.done" in
  check ~msg:"the navigation bar offers Done during selection" (done_button <> -1);
  check_eq ~msg:"selection replaces Capture"
    (descendant_with_identifier renderer chrome "surface.composer.root")
    (-1);
  check_eq ~msg:"selection replaces the editor toolbar"
    (descendant_with_identifier renderer chrome "toolbar.outliner.editor")
    (-1);
  dispatch application (Lui_protocol.Press copy_button);
  dispatch application (Lui_protocol.ExtensionEvent
    (native_toolbar, "native-outliner-selection-toolbar", "perform-action",
      Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue "delete")));
  flush application;
  check_eq ~msg:"selection toolbar actions cross the typed core boundary"
    (App.model application).pending_effects
    [ Model.OutlinerToolbarEffect (1, "copy"); Model.OutlinerToolbarEffect (2, "delete") ]

let typed_toolbars_keep_reactive_width_and_labels () =
  let application = App.create (ios_backend ()) in
  Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose application)) (fun () ->
    start application;
    let row = outline_row "block-a" "Block" in
    let snapshot editing selected rows =
      send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
        editing None [] selected rows false []);
      flush application in
    let renderer = Lui_app.runtime application in
    let find identifier =
      descendant_with_identifier renderer (Lui_app.root_node application) identifier in
    snapshot None [row.row_uuid] [row];
    List.iter (fun viewport ->
      send application (Model.ApplyViewportWidth viewport);
      flush application;
      Alcotest.(check int) "icon-only selection actions keep a 44-point target" 44
        (property_int renderer (find "button.outliner.selection.copy") Lui_protocol.WidthValue))
      [375; 393; 768; 375];
    let editing = Some {Model.editing_uuid = row.row_uuid; editing_is_task = None; editing_title = row.row_title; caret_utf16_offset = 0} in
    let done_status = Some {Model.uuid = "done"; ident = None; title = "Done";
      icon_type = None; icon_id = None; icon_color = None} in
    List.iter (fun status ->
      snapshot editing [] [{row with row_status = status}];
      check_eq ~msg:"typed editor actions retain their live accessibility label"
        (property_string renderer (find "button.outliner.editor.task") Lui_protocol.AccessibilityLabel)
        (View_base.outliner_editor_task_label (App.model application)))
      [None; done_status; None];
    snapshot None [] [];
    let switch = extension_node application "bottom-chrome-switch" in
    check_eq ~msg:"empty selection returns to the bottom tabs"
      (extension_property application switch "selection-active") (Some (Lui_protocol.BoolValue false));
    check_eq ~msg:"ending editing removes the editor toolbar" (find "toolbar.outliner.editor") (-1))

let parent_selection_highlights_visible_descendants () =
  List.iter (fun (ios, backend) ->
    let application = App.create (backend ()) in
    start application;
    let base uuid depth = {(outline_row uuid uuid) with Model.depth; page_id = "page"} in
    let rows = [
      {(base "parent" 0) with has_children = true};
      {(base "child" 1) with has_children = true};
      base "grandchild" 2; base "child-two" 1;
      base "sibling" 0;
      {(base "next-journal" 0) with page_id = "other-page"};
      {(base "other-child" 1) with page_id = "other-page"}] in
    let apply rows selected =
      send application (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
        None None [] selected rows false []);
      flush application;
      check_eq ~msg:"visual descendants must not become independent action targets"
        (App.model application).Model.outliner_selected_block_ids selected in
    let assert_selected uuid expected =
      let renderer = Lui_app.runtime application in
      let row = descendant_with_identifier renderer (main_root renderer application) ("outliner.block." ^ uuid) in
      check ~msg:("row must be mounted: " ^ uuid) (row <> -1);
      check_eq ~msg:("selection highlight: " ^ uuid) (property_bool renderer row Lui_protocol.Selected) expected;
      if ios then
        check_eq ~msg:("native payload agrees with shared selection: " ^ uuid)
          (Yojson.Basic.Util.member "selected" (native_row_payload application row)) (`Bool expected) in
    apply rows ["parent"];
    List.iter (fun uuid -> assert_selected uuid true) ["parent"; "child"; "grandchild"; "child-two"];
    List.iter (fun uuid -> assert_selected uuid false) ["sibling"; "next-journal"; "other-child"];
    apply rows ["child"];
    List.iter (fun uuid -> assert_selected uuid true) ["child"; "grandchild"];
    List.iter (fun uuid -> assert_selected uuid false) ["parent"; "child-two"; "sibling"];
    apply rows [];
    List.iter (fun row -> assert_selected row.Model.row_uuid false) rows;
    apply [{(base "parent" 0) with has_children = true; is_collapsed = true}; base "sibling" 0] ["parent"];
    apply rows ["parent"];
    assert_selected "grandchild" true)
    [true, ios_backend; false, kotlin_backend]

let pushed_node_selection_has_a_destination_toolbar () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.RequestAppNode "child");
  let route = { (node_projection "child" "page" "Child" [] []) with
    Model.node_outliner_rows = [outline_row "child" "Child"];
    node_outliner_selected_block_ids = ["child"] } in
  send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
    Model.selected_graph_id = Some "graph";
    node_routes = [route]; outliner_rows = route.node_outliner_rows });
  flush application;
  let renderer = Lui_app.runtime application in
  let chrome = native_bottom_chrome renderer application in
  let switch = descendant_with_extension renderer application chrome "bottom-chrome-switch" in
  let capture_pane, selection_pane =
    match children renderer switch with [capture; selection] -> capture, selection | _ -> failwith "missing chrome panes" in
  let toolbar = descendant_with_identifier renderer chrome "toolbar.outliner.selection" in
  check ~msg:"the navigation chrome shows the active pushed node’s selection toolbar" (toolbar <> -1);
  check ~msg:"tabs are inert during selection" (property_bool renderer capture_pane Lui_protocol.Inert);
  check ~msg:"selection actions accept input" (not (property_bool renderer selection_pane Lui_protocol.Inert));
  let copy = descendant_with_identifier renderer toolbar "button.outliner.selection.copy" in
  dispatch application (Lui_protocol.Press copy);
  flush application;
  check ~msg:"destination toolbar actions reach the shared outliner effect pipeline"
    (List.exists (function Model.OutlinerToolbarEffect (_, "copy") -> true | _ -> false)
      (App.model application).pending_effects);
  let unselected_route = {route with Model.node_outliner_selected_block_ids = []} in
  let apply routes =
    send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
      Model.selected_graph_id = Some "graph"; node_routes = routes });
    flush application
  in
  apply [unselected_route];
  check ~msg:"clearing route selection makes the outgoing toolbar inert"
    (property_bool renderer selection_pane Lui_protocol.Inert);
  check ~msg:"tabs can accept input after selection"
    (not (property_bool renderer capture_pane Lui_protocol.Inert));
  send application (Model.RequestAppNode "grandchild");
  let nested = { (node_projection "grandchild" "page" "Grandchild" [] []) with
    Model.node_outliner_rows = [outline_row "grandchild" "Grandchild"] } in
  apply [route; nested];
  check ~msg:"a covered destination cannot keep its selection toolbar active"
    (property_bool renderer selection_pane Lui_protocol.Inert);
  apply [route; {nested with Model.node_outliner_selected_block_ids = ["grandchild"]}];
  check ~msg:"the visible destination restores the same toolbar"
    (not (property_bool renderer selection_pane Lui_protocol.Inert));
  let toolbar_count = descendant_count_with_identifier renderer
    (Lui_app.root_node application) "toolbar.outliner.selection" in
  check_eq ~msg:"only the visible destination owns a select bar" toolbar_count 1

let kotlin_outliner_selection_toolbar_uses_compact_material_actions () =
  let application = App.create (kotlin_backend ()) in
  let row = outline_row "parent" "Parent" in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [ "parent" ] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let selected_row =
    descendant_with_identifier renderer root "outliner.block.parent"
  in
  let toolbar =
    descendant_with_identifier renderer root "toolbar.outliner.selection"
  in
  let actions = children renderer toolbar in
  let buttons = List.filter (fun id -> node renderer id = Some Lui_protocol.Button) actions in
  check_eq ~msg:"Kotlin keeps the editor-compatible row surface"
    (node renderer selected_row)
    (Some Lui_protocol.Box);
  check ~msg:"Kotlin projects selection onto the row surface"
    (property_bool renderer selected_row Lui_protocol.Selected);
  check_eq ~msg:"Android uses compact Material action spacing"
    (property_int renderer toolbar Lui_protocol.Gap)
    2;
  check_eq ~msg:"common selection actions remain directly reachable"
    (List.length buttons) 6;
  check ~msg:"Status remains visible for ordinary blocks"
    (descendant_with_identifier renderer toolbar "button.outliner.selection.status" <> -1);
  check ~msg:"the selection surface exposes More and Cut"
    (descendant_with_identifier renderer root "button.outliner.selection.menu.cut" <> -1);
  check ~msg:"selection provides a Done button in the header"
    (descendant_with_identifier renderer root "button.outliner.selection.done" <> -1);
  List.iter
    (fun button ->
       check_eq ~msg:"Android selection actions use compact 48dp targets"
         (property_int renderer button Lui_protocol.WidthValue)
         48;
       check_eq ~msg:"Android selection actions fit without vertical overflow"
         (property_int renderer button Lui_protocol.HeightValue)
         48;
       check_eq
         ~msg:"Android uses icon-only actions instead of clipped captions"
         (property_string renderer button Lui_protocol.TextValue)
         "<missing>";
       check_eq ~msg:"Android selection actions render 24dp Material glyphs"
         (property_string renderer button Lui_protocol.SizeValue)
         "icon";
       check ~msg:"icon-only actions retain an accessible label"
         (property_string renderer button Lui_protocol.AccessibilityLabel
         <> "<missing>"))
    buttons;
  dispatch application (Lui_protocol.Press (List.nth buttons 0));
  flush application;
  check ~msg:"Android selection actions cross the typed core boundary"
    (List.exists (function Model.OutlinerToolbarEffect (_, "outdent") -> true
       | _ -> false) (App.model application).pending_effects)

let kotlin_outliner_editor_toolbar_uses_a_material_bottom_surface () =
  let application = App.create (kotlin_backend ()) in
  let row = { (outline_row "block-a" "Draft") with
    Model.row_metadata_json = {|{"isTask":true}|} } in
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft";
      caret_utf16_offset = 5;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       (Some editing) None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let toolbar =
    descendant_with_identifier renderer root "toolbar.outliner.editor"
  in
  let scrolling_buttons =
    let rec actions id =
      if property_int renderer id Lui_protocol.WidthValue = 48 then [id]
      else List.concat_map actions (children renderer id) in
    actions (descendant_with_node_kind renderer toolbar Lui_protocol.Scroll) in
  check_eq ~msg:"frequent editor actions remain in the horizontal toolbar"
    (List.length scrolling_buttons) 10;
  let hide_keyboard = descendant_with_identifier renderer toolbar
    "button.outliner.editor.hideKeyboard" in
  List.iter
    (fun button ->
       check_eq ~msg:"every editor action has a 48dp target"
         (property_int renderer button Lui_protocol.WidthValue)
         48;
       check_eq ~msg:"every editor action fits the toolbar"
         (property_int renderer button Lui_protocol.HeightValue)
         48;
       check_eq ~msg:"every editor action uses a 24dp Material glyph"
         (property_string renderer button Lui_protocol.SizeValue)
         "icon")
    (hide_keyboard :: scrolling_buttons);
  let line_break = List.nth scrolling_buttons 9 in
  check_eq ~msg:"line break follows the structural editor actions"
    (property_string renderer line_break Lui_protocol.AccessibilityIdentifier)
    "button.outliner.editor.lineBreak";
  let more = descendant_with_identifier renderer toolbar
    "button.outliner.editor.more" in
  let menu = descendant_with_node_kind renderer more Lui_protocol.DropdownMenu in
  check_eq ~msg:"the pinned overflow exposes media"
    (List.length (children renderer menu)) 3;
  let tag, page_reference = List.nth scrolling_buttons 3, List.nth scrolling_buttons 4 in
  check_eq ~msg:"page reference is directly after Tag in the editor"
    (List.map (fun button -> property_string renderer button Lui_protocol.AccessibilityIdentifier)
       [tag; page_reference])
    ["button.outliner.editor.tag"; "button.outliner.editor.pageReference"];
  check_eq ~msg:"page reference uses its native bracket icon"
    (property_string renderer page_reference Lui_protocol.InlineIconName)
    "app:toolbar-page-reference";
  dispatch application (Lui_protocol.Press page_reference);
  flush application;
  check ~msg:"Android Page reference crosses the typed core boundary"
    (List.exists (function Model.OutlinerToolbarEffect (_, "pageReference") -> true
       | _ -> false) (App.model application).pending_effects);
  dispatch application (Lui_protocol.Press hide_keyboard);
  flush application;
  check ~msg:"Android Hide keyboard crosses the typed core boundary"
    (List.exists (function Model.OutlinerToolbarEffect (_, "hideKeyboard") -> true
       | _ -> false) (App.model application).pending_effects)

let outliner_editor_toolbar_and_autocomplete_use_core_owned_state () =
  let application = App.create (ios_backend ()) in
  let row = { (outline_row "block-a" "Project [[Pro") with
    Model.row_metadata_json = {|{"isTask":true}|} } in
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Project [[Pro";
      caret_utf16_offset = 13;
    }
  in
  let autocomplete =
    {
      Model.autocomplete_kind = Model.NodeAutocomplete;
      autocomplete_query = "Pro";
    }
  in
  let candidate =
    {
      Model.candidate_index = 10; candidate_group = None;
      candidate_label = "Project Alpha"; candidate_markup_json = "[]";
      candidate_value = "page-a";
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       (Some editing) (Some autocomplete) [ candidate ] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let drawer = application_shell_root renderer application in
  let sidebar_button =
    descendant_with_identifier renderer drawer "button.sidebar"
  in
  let navigation = extension_node application "native-navigation-stack" in
  let chrome = native_bottom_chrome renderer application in
  let autocomplete_bar =
    descendant_with_identifier renderer chrome
      "toolbar.outliner.autocomplete"
  in
  let editor_glass =
    descendant_extension_containing_identifier renderer application chrome
      "liquid-glass" "toolbar.outliner.autocomplete"
  in
  let autocomplete_column = autocomplete_bar in
  let candidate_button =
    descendant_with_identifier renderer autocomplete_column
      "button.outliner.autocomplete.0"
  in
  let editor_toolbar =
    descendant_with_identifier renderer chrome
      "toolbar.outliner.editor"
  in
  check_eq ~msg:"the editor is inline in the keyboard-following safe-area inset"
    (property renderer editor_toolbar Lui_protocol.PlacementValue) None;
  let editor_buttons = children renderer editor_toolbar in
  let task_button = List.nth editor_buttons 0 in
  check ~msg:"the iOS sidebar button stays enabled while editing"
    (property_bool renderer sidebar_button Lui_protocol.Enabled);
  check ~msg:"editing still disables the drawer gesture"
    (not (property_bool renderer drawer Lui_protocol.Enabled));
  check_eq ~msg:"the editor reserves safe-area layout space like main"
    (extension_property application navigation
       "bottom-occupies-layout-space")
    (Some (Lui_protocol.BoolValue true));
  check_eq ~msg:"the editor and autocomplete share main's glass container"
    (extension_property application editor_glass "shape")
    (Some (Lui_protocol.StringValue "container"));
  check_eq
    ~msg:"autocomplete numbers the first visible candidate from zero"
    (property_string renderer candidate_button
       Lui_protocol.AccessibilityIdentifier)
    "button.outliner.autocomplete.0";
  check_eq ~msg:"autocomplete provides a shared header above its scrolling candidates"
    (node renderer autocomplete_bar)
    (Some Lui_protocol.Column);
  check_eq ~msg:"autocomplete keeps main's maximum height"
    (property_int renderer autocomplete_bar Lui_protocol.MaxHeight)
    220;
  check_eq ~msg:"autocomplete keeps main's outer padding"
    (property_int renderer autocomplete_column Lui_protocol.PaddingValue)
    8;
  check_eq ~msg:"autocomplete keeps main's row spacing"
    (property_int renderer autocomplete_column Lui_protocol.Gap)
    2;
  check_eq ~msg:"autocomplete rows keep main's touch target height"
    (property_int renderer candidate_button Lui_protocol.HeightValue)
    44;
  check_eq ~msg:"autocomplete rows fill the available width"
    (property_string renderer autocomplete_column Lui_protocol.CrossAlignment)
    "stretch";
  check_eq ~msg:"autocomplete labels keep main's horizontal inset"
    (property_int renderer candidate_button Lui_protocol.PaddingHorizontal)
    10;
  check_eq ~msg:"autocomplete rows use the shared main-matching background"
    (property_string renderer candidate_button Lui_protocol.BackgroundValue)
    "autocomplete-row-background";
  check_eq ~msg:"autocomplete labels use readable content color"
    (property_string renderer candidate_button Lui_protocol.ForegroundValue)
    "foreground";
  check_eq ~msg:"autocomplete rows keep main's corner radius"
    (property_int renderer candidate_button Lui_protocol.CornerRadius)
    8;
  check_eq ~msg:"autocomplete labels align like main"
    (property_string renderer candidate_button Lui_protocol.TextAlignment)
    "start";
  check_eq
    ~msg:
      "the editor scrolls leading controls while pinning the trailing \
       action"
    (property_string renderer editor_toolbar Lui_protocol.StyleClass)
    "scroll-leading leading-inset-8";
  check_eq ~msg:"the editor toolbar keeps main's task identifier"
    (property_string renderer task_button Lui_protocol.AccessibilityIdentifier)
    "button.outliner.editor.task";
  check_eq
    ~msg:"the task action announces the active block status like main"
    (property_string renderer task_button Lui_protocol.AccessibilityLabel)
    "Task: None";
  List.iter
    (fun (index, icon) ->
       let button = List.nth editor_buttons index in
       check_eq ~msg:"editor actions retain main's iconography"
         (property_string renderer button Lui_protocol.InlineIconName)
         icon;
       check_eq ~msg:"editor icon buttons do not render text labels"
         (property_string renderer button Lui_protocol.TextValue)
         "<missing>";
       check_eq ~msg:"editor actions retain main's fixed widths"
         (property_int renderer button Lui_protocol.WidthValue)
         38)
    [
      (0, "app:toolbar-task");
      (1, "app:calendar");
      (2, "app:deadline");
      (3, "app:toolbar-tag");
      (4, "app:toolbar-page-reference");
      (5, "app:toolbar-outdent");
      (6, "app:toolbar-indent");
      (7, "app:toolbar-move-up");
      (8, "app:toolbar-move-down");
      (9, "app:toolbar-line-break");
      (10, "app:toolbar-camera");
      (11, "app:toolbar-audio");
    ];
  check_eq ~msg:"the iOS editor toolbar omits the file picker"
    (descendant_with_identifier renderer editor_toolbar
       "button.outliner.editor.attachment")
    (-1);
  let hide_keyboard_button = List.nth editor_buttons 12 in
  check_eq ~msg:"hide keyboard stays pinned as the trailing editor action"
    (property_string renderer hide_keyboard_button
       Lui_protocol.InlineIconName)
    "app:toolbar-hide-keyboard";
  check_eq ~msg:"hide keyboard keeps the wider trailing tap target"
    (property_int renderer hide_keyboard_button Lui_protocol.WidthValue)
    42;
  check_eq ~msg:"the editor replaces Capture"
    (descendant_with_identifier renderer chrome "surface.composer.root")
    (-1);
  check_eq ~msg:"the editor excludes the selection toolbar"
    (descendant_with_identifier renderer chrome "toolbar.outliner.selection")
    (-1);
  dispatch application (Lui_protocol.Press candidate_button);
  dispatch application (Lui_protocol.Press task_button);
  flush application;
  check_eq ~msg:"autocomplete and editor actions cross the typed core boundary"
    (App.model application).pending_effects
    [
      Model.ChooseOutlinerAutocompleteEffect (1, "page-a");
      Model.OutlinerToolbarEffect (2, "task");
    ];
  check_eq ~msg:"a task mutation hides stale synced state immediately"
    (App.model application).sync_state Model.SyncingState;
  dispatch application (Lui_protocol.Press sidebar_button);
  flush application;
  check ~msg:"one press opens the drawer while editing"
    (property_bool renderer drawer Lui_protocol.Selected);
  check ~msg:"opening the drawer keeps the editor mounted until its commit"
    ((App.model application).outliner_editing <> None);
  check ~msg:"opening the drawer queues the editor commit"
    (List.mem (Model.CancelOutlinerEditingEffect 3)
       (App.model application).pending_effects)

let kotlin_outliner_autocomplete_stacks_above_the_editor_toolbar () =
  let application = App.create (kotlin_backend ()) in
  let row = outline_row "block-a" "Draft #" in
  let editing =
    {
      Model.editing_uuid = "block-a";
      editing_is_task = None;
      editing_title = "Draft #";
      caret_utf16_offset = 7;
    }
  in
  let autocomplete =
    {
      Model.autocomplete_kind = Model.TagAutocomplete;
      autocomplete_query = "";
    }
  in
  let candidate =
    {
      Model.candidate_index = 0; candidate_group = None;
      candidate_label = "Project"; candidate_markup_json = "[]";
      candidate_value = "tag-a";
    }
  in
  start application;
  send application (Model.SelectGraph "Work");
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       (Some editing) (Some autocomplete) [ candidate ] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let navigation = extension_node application "native-navigation-stack" in
  let navigation_content = List.nth (children renderer navigation) 1 in
  let editor_container =
    descendant_with_identifier renderer navigation_content
      "container.outliner.editor-chrome"
  in
  let autocomplete_bar =
    descendant_with_identifier renderer editor_container
      "toolbar.outliner.autocomplete"
  in
  let autocomplete_column = autocomplete_bar in
  let candidate_button =
    descendant_with_identifier renderer autocomplete_column
      "button.outliner.autocomplete.0"
  in
  check_eq
    ~msg:
      "Kotlin lays autocomplete above the editor toolbar instead of \
       overlaying it"
    (node renderer editor_container)
    (Some Lui_protocol.Column);
  check ~msg:"the native editor toolbar remains below autocomplete"
    (descendant_with_identifier renderer editor_container
       "toolbar.outliner.editor" <> -1);
  check
    ~msg:"the autocomplete surface shares the visible vertical editor container"
    (descendant_with_identifier renderer editor_container
       "toolbar.outliner.autocomplete"
    <> -1);
  check_eq
    ~msg:"Kotlin fills autocomplete width with cross-axis stretching"
    (property_string renderer autocomplete_column
       Lui_protocol.CrossAlignment)
    "stretch";
  check_eq ~msg:"suggestions start below their shared header"
    (property_string renderer autocomplete_column Lui_protocol.MainAlignment) "start";
  check_eq ~msg:"candidate buttons fill the bounded horizontal suggestion row"
    (property_float renderer candidate_button Lui_protocol.GrowValue) 1.0;
  check_eq
    ~msg:"Kotlin does not flex rows along an unbounded scroll axis"
    (property_float renderer
       (descendant_with_node_kind renderer autocomplete_column Lui_protocol.Row)
       Lui_protocol.GrowValue)
    0.0

let outliner_rows_preserve_depth_zoom_and_collapse_controls () =
  let application = App.create (ios_backend ()) in
  let row =
    {
      (outline_row "parent" "Parent") with
      Model.depth = 2;
      has_children = true;
    }
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let outliner =
    descendant_with_identifier renderer root "list.outliner"
  in
  let rendered_row =
    descendant_with_identifier renderer outliner "outliner.block.parent"
  in
  let payload = native_row_payload application rendered_row in
  let open Yojson.Basic.Util in
  check_eq ~msg:"depth is preserved for native indentation" (payload |> member "depth") (`Int 2);
  check_eq (payload |> member "hasChildren") (`Bool true);
  check_eq (payload |> member "collapsed") (`Bool false);
  check_eq ~msg:"normal pages keep an interactive zoom bullet"
    (payload |> member "journalBullet") (`Bool false);
  let native = native_row application rendered_row in
  List.iter (fun name -> dispatch application (Lui_protocol.ExtensionEvent
    (native, "outliner-block-row", name,
     Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue "parent"))))
    ["open-node"; "collapse"];
  flush application;
  check_eq
    ~msg:"both controls route through LG without triggering row editing"
    (App.model application).pending_effects
    [
      Model.OpenAppNodeEffect (1, "parent");
      Model.ToggleOutlinerCollapsedEffect (2, "parent");
    ];
  check_eq ~msg:"zoom participates in native Back navigation"
    (App.model application).app_navigation_path
    [ Model.NodeRoute "parent" ]

let journal_child_blocks_keep_zoom_navigation () =
  List.iter (fun uuid ->
  let application = App.create (ios_backend ()) in
  let root_row =
    journal_outline_row "day-root" "page-a" "Journal root" "Sep 14th, 2026"
      20260914 0
  in
  let child_row =
    journal_outline_row "block-a" "page-a" "Journal child" "Sep 14th, 2026"
      20260914 1
  in
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" [] []
       None None [] [] [ root_row; child_row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let child = descendant_with_identifier renderer root ("outliner.block." ^ uuid) in
  check_eq ~msg:"journal children keep an interactive zoom bullet"
    (Yojson.Basic.Util.member "journalBullet" (native_row_payload application child)) (`Bool false);
  dispatch application (Lui_protocol.ExtensionEvent
    (native_row application child, "outliner-block-row", "open-node",
      Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue uuid)));
  flush application;
  check_eq
    ~msg:
      "journal child zoom opens the block instead of acting like a \
       journal marker"
    (App.model application).pending_effects
    [ Model.OpenAppNodeEffect (1, uuid) ]) ["day-root"; "block-a"]

let outliner_row_splices_update_the_existing_keyed_projection () =
  let parent =
    { (outline_row "parent" "Parent") with Model.has_children = true }
  in
  let child =
    { (outline_row "child" "Child") with Model.depth = 1 }
  in
  let sibling = outline_row "sibling" "Sibling" in
  let collapsed_parent = { parent with Model.is_collapsed = true } in
  let initial =
    Model.update (Model.initial ())
      (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
         [] None None [] [] [ parent; child; sibling ] false [])
  in
  let splice =
    {
      Model.splice_start = Some 0;
      after_block_id = None;
      before_block_id = None;
      delete_count = 2;
      splice_rows = [ collapsed_parent ];
    }
  in
  let collapsed =
    Model.update initial
      (apply_core_snapshot None (empty_sidebar_projection ()) [] false "" []
         [] None None [] [] [] true [ splice ])
  in
  check_eq ~msg:"a bounded core splice preserves unaffected keyed rows"
    collapsed.outliner_rows [ collapsed_parent; sibling ]

let native_bridge_returns_initial_and_disposal_patch_batches () =
  let initial_patch = Native_bridge.initialize 2 2 0 in
  check ~msg:"initialization emits a patch" (initial_patch <> "");
  check ~msg:"the bridge exposes a root node" (Native_bridge.root_node () > 0);
  check ~msg:"disposal emits a patch" (Native_bridge.dispose () <> "")

let native_bridge_preserves_reentrant_flush_batches () =
  List.iter (fun (os, host) ->
    let application = ref None in
    let reentered = ref false in
    let transport = Native_bridge.backend (Lui_protocol.profile os host) in
    let backend = {transport with Lui_protocol.apply_batch = (fun batch ->
      let accepted = transport.apply_batch batch in
      if not !reentered then begin
        reentered := true;
        let app = Option.get !application in
        let runtime = Lui_app.runtime app in
        ignore (Lui_runtime.set_prop runtime (Lui_app.root_node app) Lui_protocol.TextValue (Lui_protocol.StringValue "Ready"));
        ignore (Lui_app.flush app)
      end;
      accepted)} in
    let app = Lui_app.create backend (Model.initial ()) Model.update
      (fun _ _ _ -> Lui_elements.text ~value:"Starting" []) in
    application := Some app;
    Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () ->
      let patch = Native_bridge.start_application app in
      let batch = Lui_wire.decode_batch patch in
      check_eq ~msg:"merged batches acknowledge the final generation" batch.generation 2;
      check ~msg:"the native transport retains the component creation before a reentrant update"
        (List.exists (function Lui_protocol.CreateNode _ -> true | _ -> false) batch.ops);
      check ~msg:"the native transport also retains the later property update"
        (List.exists (function Lui_protocol.SetProp (_, Lui_protocol.TextValue, Lui_protocol.StringValue "Ready") -> true | _ -> false) batch.ops);
      let index matches = List.find_index matches batch.ops |> Option.get in
      check ~msg:"component creation precedes updates to that component"
        (index (function Lui_protocol.CreateNode _ -> true | _ -> false)
         < index (function Lui_protocol.SetProp (_, Lui_protocol.TextValue, Lui_protocol.StringValue "Ready") -> true | _ -> false))))
    [Lui_protocol.IOS, Lui_protocol.SwiftUIHost; Lui_protocol.AndroidOS, Lui_protocol.KotlinHost]

let native_bridge_preserves_native_search_query_values () =
  ignore (Native_bridge.initialize 2 2 0);
  let application = Native_bridge.app () in
  send application (Model.SelectGraph "Work");
  send application Model.OpenSearch;
  flush application;
  let search = extension_node application "native-search-presentation" in
  ignore
    (Native_bridge.extension_event search "native-search-presentation"
       "query-changed" "project alpha" 0);
  check_eq ~msg:"the native bridge preserves the declared query field"
    (App.model application).search_query "project alpha";
  ignore (Native_bridge.dispose ())

let native_bridge_preserves_viewport_width () =
  ignore (Native_bridge.initialize 2 2 0);
  let application = Native_bridge.app () in
  send application (Model.SelectGraph "Work");
  flush application;
  let navigation = extension_node application "native-navigation-stack" in
  ignore (Native_bridge.extension_event navigation "native-navigation-stack"
    "viewport-changed" "" 820);
  check_eq ~msg:"the native ABI preserves tablet width" (App.model application).viewport_width 820;
  send application Model.OpenSidebar;
  send application Model.ShowJournals;
  flush application;
  check ~msg:"native viewport events preserve the tablet sidebar" (App.model application).sidebar_open;
  ignore (Native_bridge.dispose ())

let native_bridge_preserves_native_navigation_back_counts () =
  ignore (Native_bridge.initialize 2 2 0);
  let application = Native_bridge.app () in
  send application (Model.SelectGraph "Work");
  send application (Model.RequestAppNode "page-a");
  flush application;
  let navigation = extension_node application "native-navigation-stack" in
  ignore
    (Native_bridge.extension_event navigation "native-navigation-stack"
       "back" "" 1);
  check_eq ~msg:"the native bridge preserves the declared back count"
    (App.model application).app_navigation_path [];
  ignore (Native_bridge.dispose ())

let journal_list_remains_retained_across_sidebar_destinations () =
  let application = App.create (ios_backend ()) in
  let first_page = { Model.uuid = "page-a"; title = "First"; page_journal_day = None} in
  let second_page = { Model.uuid = "page-b"; title = "Second"; page_journal_day = None} in
  let sidebar =
    {
      (empty_sidebar_projection ()) with
      Model.favorites = [ first_page ];
      recent_pages = [ second_page ];
    }
  in
  let rows =
    [
      journal_outline_row "row-a" "page-a" "A" "First" 20260829 0;
      journal_outline_row "row-b" "page-b" "B" "Second" 20260828 0;
    ]
  in
  start application;
  send application
    (apply_core_snapshot (Some "Work") sidebar [] false "" [] [] None None
       [] [] rows false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let journal_pane =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "pane.journals"
  in
  let initial_list =
    descendant_with_identifier renderer journal_pane "list.outliner"
  in
  check ~msg:"journals render the retained virtual list"
    (initial_list <> -1);
  send application Model.ShowGraphs;
  flush application;
  check_eq
    ~msg:"switching destinations keeps the expensive journal tree mounted"
    (descendant_with_identifier renderer journal_pane "list.outliner")
    initial_list;
  send application (Model.SelectSidebarPage "page-a");
  flush application;
  let first_selected_pane =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "pane.selected-page"
  in
  let first_selected_list =
    descendant_with_identifier renderer first_selected_pane "list.outliner"
  in
  check_eq ~msg:"selecting a page does not rebuild the long journal list"
    (descendant_with_identifier renderer journal_pane "list.outliner")
    initial_list;
  send application Model.OpenSidebar;
  send application (Model.SelectSidebarPage "page-b");
  flush application;
  let second_selected_pane =
    descendant_with_identifier renderer (Lui_app.root_node application)
      "pane.selected-page"
  in
  let second_selected_list =
    descendant_with_identifier renderer second_selected_pane "list.outliner"
  in
  check ~msg:"switching pages creates a fresh top-aligned scroll surface"
    (first_selected_list <> second_selected_list)

let sidebar_selection_follows_visible_destination () =
  let page = { Model.uuid = "page-a"; title = "Page A"; page_journal_day = None} in
  let current =
    { (Model.initial ()) with Model.selected_page = Some page }
  in
  check ~msg:"the selected page is highlighted"
    (View_base.sidebar_page_selected_ current page);
  let graphs = Model.update current Model.ShowGraphs in
  check ~msg:"graphs destination highlights the graphs row"
    (View_base.graphs_sidebar_selected_ graphs);
  check ~msg:"Graphs and a retained page cannot both be selected"
    (not (View_base.sidebar_page_selected_ graphs page))

let native_outliner_controls_match_first_line_and_main_status_shapes () =
  let application = App.create (ios_backend ()) in
  let status =
    Model.task_status "actual-status-uuid" "logseq.property/status.doing"
      "Doing" "progress"
  in
  let row =
    {
      (journal_outline_row "control-row" "page-a" "Control" "Today" 20260907
         0)
      with
      Model.row_status = Some status;
      has_children = true;
    }
  in
  check_eq
    ~msg:"status identity uses its semantic ident, never a placeholder UUID"
    (View_base.outliner_task_status_icon row)
    "app:task-doing";
  start application;
  send application
    (apply_core_snapshot None (empty_sidebar_projection ()) [] true "" [] []
       None None [] [] [ row ] false []);
  flush application;
  let renderer = Lui_app.runtime application in
  let root = main_root renderer application in
  let payload = native_row_payload application root in
  let open Yojson.Basic.Util in
  check_eq ~msg:"native task glyph uses semantic status identity"
    (payload |> member "status" |> member "icon") (`String "app:task-doing");
  check_eq ~msg:"journal roots retain interactive bullet chrome"
    (payload |> member "journalBullet") (`Bool false);
  check_eq ~msg:"native disclosure receives its child state"
    (payload |> member "hasChildren") (`Bool true)

let composer_stages_multiple_assets_until_confirmed () =
  let asset =
    {
      Model.uuid = "asset-a";
      title = "a.jpg";
      local_path = "/tmp/a.jpg";
      payload = "{}";
    }
  in
  let other = { asset with Model.uuid = "asset-b" } in
  let staged =
    Model.update
      (Model.update (Model.initial ()) (Model.StageComposerAsset asset))
      (Model.StageComposerAsset other)
  in
  let pending_sends model =
    List.filter (function Model.SendAssetEffect _ -> true | _ -> false) model.Model.pending_effects in
  let sent = Model.update staged Model.SendComposer in
  check_eq ~msg:"selection stages all assets"
    (List.length staged.composer_assets) 2;
  check_eq ~msg:"selection does not create blocks"
    (List.length (pending_sends staged)) 0;
  let saved = List.find_map (function Model.PersistUISessionEffect (_, session) -> Some session
    | _ -> None) (List.rev staged.pending_effects) |> Option.get in
  check_eq ~msg:"staging persists the attachments for relaunch" saved.assets [asset; other];
  check_eq ~msg:"confirmation creates each asset"
    (List.length (pending_sends sent)) 2;
  check_eq ~msg:"capture releases the composer before local effects or uploads finish"
    sent.composer_assets [];
  check_eq ~msg:"pending local captures survive a background session save"
    (Model.ui_session sent).assets [asset; other];
  let next = Model.update sent (Model.StageComposerAsset { asset with uuid = "asset-c" }) in
  check_eq ~msg:"an earlier capture cannot disable a new attachment draft"
    (View_base.composer_send_disabled_ next) false;
  let removed = Model.update next (Model.RemoveComposerAsset "asset-c") in
  check_eq ~msg:"a new draft can be removed while an earlier capture is pending"
    removed.composer_assets [];
  let next_sent = Model.update next Model.SendComposer in
  check_eq ~msg:"another capture queues without waiting for the first upload"
    (List.length (pending_sends next_sent)) 3;
  check_eq ~msg:"the next capture also clears its attachment draft"
    next_sent.composer_assets [];
  check_eq ~msg:"repeated confirmation does not duplicate assets"
    (List.length (pending_sends (Model.update sent Model.SendComposer)))
    2;
  check_eq ~msg:"removing a draft attachment does not create a block"
    (List.length
       (Model.update staged (Model.RemoveComposerAsset "asset-a"))
         .composer_assets)
    1

let composer_asset_failure_retains_draft_and_success_removes_it () =
  let asset =
    {
      Model.uuid = "asset-a";
      title = "a.jpg";
      local_path = "/tmp/a.jpg";
      payload = "{}";
    }
  in
  let staged =
    Model.update (Model.initial ()) (Model.StageComposerAsset asset)
  in
  let sent = Model.update staged Model.SendComposer in
  let send_id = List.find_map (function Model.SendAssetEffect (id, _, _, _) -> Some id
    | _ -> None) sent.pending_effects |> Option.get in
  let active = Model.update sent (Model.DequeueEffect send_id) in
  let newer = { asset with Model.uuid = "asset-newer" } in
  let with_newer = Model.update active (Model.StageComposerAsset newer) in
  let failed_with_newer = Model.update with_newer (Model.ResolveEffect (send_id, false, "local persistence failed")) in
  check_eq ~msg:"a local save failure restores only that attachment beside the new draft"
    failed_with_newer.composer_assets [newer; asset];
  let failed = Model.update active (Model.ResolveEffect (send_id, false, "offline")) in
  let completed = Model.update with_newer (Model.ResolveEffect (send_id, true, "{}")) in
  check_eq ~msg:"failed assets remain available for retry"
    failed.composer_assets [ asset ];
  check_eq ~msg:"successful assets leave the other draft intact"
    completed.composer_assets [newer];
  let saved = List.find_map (function Model.PersistUISessionEffect (_, session) -> Some session
    | _ -> None) (List.rev completed.pending_effects) |> Option.get in
  check_eq ~msg:"success removes the submitted attachment from the saved draft"
    saved.assets [newer]

let quick_capture_confirms_only_successful_local_saves () =
  List.iter (fun (backend, confirmation_duration) ->
    List.iter (fun kind ->
      List.iter (fun succeeded ->
        let application = App.create (backend ()) in
        start application;
        send application (Model.SelectGraph "Work");
        if kind = "asset" then
          send application (Model.StageComposerAsset
            { Model.uuid = "photo"; title = "photo.jpg"; local_path = "/tmp/photo.jpg"; payload = "{}" })
        else begin
          if kind = "task" then begin
            let status = { Model.uuid = "todo"; ident = Some "logseq.property/status.todo"; title = "Todo";
              icon_type = None; icon_id = None; icon_color = None } in
            send application (Model.ApplyCoreSnapshot
              { (empty_core_projection ()) with graph_name = Some "Work"; task_statuses = [status] });
            send application (Model.ChooseTaskStatus "todo")
          end;
          send application (Model.ChangeComposerDraft "Remember this")
        end;
        send application Model.SendComposer;
        flush application;
        let capture_effect = List.find (function
          | Model.SendCaptureEffect _ | SendTaskEffect _ | SendAssetEffect _ -> true
          | _ -> false) (App.model application).pending_effects in
        let id = Model.effect_id capture_effect in
        send application (Model.DequeueEffect id);
        flush application;
        let renderer = Lui_app.runtime application in
        let toast () = descendant_with_node_kind renderer (Lui_app.root_node application) Lui_protocol.Toast in
        check_eq ~msg:"pending local saves do not show confirmation" (toast ()) (-1);
        send application (Model.ResolveEffect (id, succeeded, if succeeded then "" else "Local save failed"));
        flush application;
        if succeeded then begin
          check ~msg:"a successful quick capture shows confirmation" (toast () <> -1);
          check_eq ~msg:"confirmation identifies today's journal"
            (property_string renderer (toast ()) Lui_protocol.AccessibilityLabel) "Added to today";
          let icon = descendant_with_identifier renderer (toast ()) "capture.confirmation.icon" in
          check_eq ~msg:"success confirmation starts with a check icon"
            (property_string renderer icon Lui_protocol.TextValue) "✅";
          let overlay = descendant_with_identifier renderer (Lui_app.root_node application)
            "capture.confirmation.overlay" in
          check_eq ~msg:"success confirmation uses the top overlay"
            (property_string renderer overlay Lui_protocol.AlignmentValue) "top";
          check_eq ~msg:"confirmation dismisses automatically"
            (property_int renderer (toast ()) Lui_protocol.DurationValue) confirmation_duration;
          dispatch application (Lui_protocol.Dismiss (toast ()));
          flush application;
          check_eq ~msg:"dismissal removes the confirmation" (toast ()) (-1)
        end else begin
          check_eq ~msg:"failed local saves never report success" (toast ()) (-1);
          check_eq ~msg:"save errors remain available" (App.model application).effect_error
            (Some "Local save failed")
        end)
        [false; true])
      ["text"; "task"; "asset"])
    [ios_backend, 1500; kotlin_backend, 2500]

let quick_capture_restarts_confirmation_for_each_save () =
  let application = App.create (ios_backend ()) in
  start application;
  send application (Model.SelectGraph "Work");
  let renderer = Lui_app.runtime application in
  let toast () = descendant_with_node_kind renderer (Lui_app.root_node application) Lui_protocol.Toast in
  send application Model.SendComposer;
  flush application;
  check_eq ~msg:"empty captures have no success message" (toast ()) (-1);
  let save text =
    send application (Model.ChangeComposerDraft text);
    send application Model.SendComposer;
    flush application;
    check_eq ~msg:"a new capture clears the previous confirmation" (toast ()) (-1);
    let capture_effect = List.find (function Model.SendCaptureEffect _ -> true | _ -> false)
      (App.model application).pending_effects in
    let id = Model.effect_id capture_effect in
    send application (Model.DequeueEffect id);
    send application (Model.ResolveEffect (id, true, ""));
    flush application;
    toast ()
  in
  let first = save "First capture" in
  check ~msg:"first capture confirms success" (first <> -1);
  let second = save "Second capture" in
  check ~msg:"each save mounts a fresh confirmation timer" (second <> -1 && second <> first);
  dispatch application (Lui_protocol.Dismiss first);
  flush application;
  check_eq ~msg:"an earlier dismissal cannot hide a later confirmation" (toast ()) second

let sidebar_settings_opens_sheet_directly () =
  let application = App.create (ios_backend ()) in
  start application;
  send application Model.OpenSidebar;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  let settings = descendant_with_identifier renderer root "button.sidebar.settings" in
  check ~msg:"settings is available directly in the sidebar" (settings <> -1);
  dispatch application (Lui_protocol.Press settings);
  flush application;
  check ~msg:"a single settings click opens the sheet" (App.model application).settings_open;
  check ~msg:"settings preserves the sidebar" (App.model application).sidebar_open;
  send application Model.DismissSettings;
  flush application;
  check ~msg:"dismissing settings returns to the open sidebar"
    (App.model application).sidebar_open

let search_reveal_mounts_only_the_target_window () =
  List.iter (fun count ->
    let application = App.create (ios_backend ()) in
    let rows = List.init count (fun index -> outline_row ("b" ^ string_of_int index) "Block") in
    let target = "b" ^ string_of_int (count - 20) in
    let route = { (node_projection "page" "page" "Page" [] []) with
      Model.node_scroll_target = Some target; node_outliner_rows = rows } in
    start application;
    send application Model.OpenSearch;
    send application (Model.RequestSearchResult target);
    flush application;
    check ~msg:"search requests page reveal while bullet presses keep zoom semantics"
      (List.exists (function Model.OpenSearchResultEffect (_, uuid) -> uuid = target | _ -> false)
        (App.model application).pending_effects);
    send application (Model.ApplyCoreSnapshot { (empty_core_projection ()) with
      Model.selected_graph_id = Some "graph"; node_routes = [route]; outliner_rows = rows });
    flush application;
    let renderer = Lui_app.runtime application in
    let navigation = extension_node application "native-search-presentation" in
    let window = descendant_with_identifier renderer navigation "outliner.window" in
    let metadata = Lui_protocol.data_attrs_decode (property_string renderer window Lui_protocol.DataAttrs) in
    let first = int_of_string (List.assoc "data-virtual-start" metadata) in
    check ~msg:"search mounts the distant result without walking through every preceding row"
      (first <= count - 20 && count - 20 < first + 32);
    check ~msg:"the requested result is materialized"
      (descendant_with_identifier renderer window ("outliner.block." ^ target) <> -1);
    check ~msg:"phone search never mounts more than 32 blocks"
      (List.length (children renderer window) <= 32);
    check_eq ~msg:"the navigation history records the containing page"
      (App.model application).search_navigation_path [Model.NodeRoute "page"];
    send application (Model.RequestSearchNode target);
    flush application;
    check_eq ~msg:"the revealed block can still be zoomed through its bullet"
      (App.model application).search_navigation_path [Model.NodeRoute "page"; Model.NodeRoute target]
  ) [1000; 10000]

let selected_page_survives_node_navigation () =
  let application = App.create (ios_backend ()) in
  let rows = [outline_row "parent" "Parent"; outline_row "child" "Child"] in
  let sidebar = { (empty_sidebar_projection ()) with
    Model.selected_page = Some { uuid = "page"; title = "Page"; page_journal_day = None} } in
  let projection = { (empty_core_projection ()) with
    Model.selected_graph_id = Some "graph"; sidebar;
    journal_outliner_rows = rows; outliner_rows = rows } in
  start application;
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  let renderer = Lui_app.runtime application in
  let pane () = descendant_with_identifier renderer (main_root renderer application) "pane.selected-page" in
  let original = pane () in
  check ~msg:"the selected page is mounted" (original <> -1);
  send application (Model.RequestAppNode "child");
  let route = { (node_projection "child" "page" "Child" [] []) with
    Model.node_outliner_rows = [List.nth rows 1] } in
  send application (Model.ApplyCoreSnapshot { projection with
    node_routes = [route]; outliner_rows = route.node_outliner_rows });
  flush application;
  check_eq ~msg:"pushing a node retains the source page and its native scroll view" (pane ()) original;
  check ~msg:"the source page still contains its original block during interactive back"
    (descendant_with_identifier renderer original "outliner.block.parent" <> -1);
  send application (Model.BackAppNavigation 1);
  send application (Model.ApplyCoreSnapshot projection);
  flush application;
  check_eq ~msg:"back reuses the original page instead of resetting its scroll view" (pane ()) original

let block_node_breadcrumbs_preserve_navigation_context () =
  List.iter
    (fun search_ ->
       let application = App.create (ios_backend ()) in
       let row =
         {
           (journal_outline_row "child" "journal" "Hello" "Journal" 20260913
              0)
           with
           row_breadcrumbs =
             [
               { Model.uuid = "journal"; title = "Journal"; page_journal_day = None};
               { Model.uuid = "parent"; title = "Parent"; page_journal_day = None};
             ];
         }
       in
       let route =
         {
           (node_projection "child" "journal" "Hello" [] []) with
           Model.node_outliner_rows = [ row ];
         }
       in
       start application;
       if search_ then send application Model.OpenSearch;
       send application
         (if search_ then Model.RequestSearchNode "child"
          else Model.RequestAppNode "child");
       send application
         (apply_core_snapshot None (empty_sidebar_projection ()) [] false ""
            [] [ route ] None None [] [] [ row ] false []);
       flush application;
       let renderer = Lui_app.runtime application in
       let navigation =
         extension_node application
           (if search_ then "native-search-presentation"
            else "native-navigation-stack")
       in
       let trail =
         descendant_with_identifier renderer navigation "breadcrumb.node"
       in
       let journal =
         descendant_with_identifier renderer trail "button.breadcrumb.journal"
       in
       let parent =
         descendant_with_identifier renderer trail "button.breadcrumb.parent"
       in
       check_eq
           ~msg:"block details do not repeat their content as a heading"
           (descendant_with_identifier renderer navigation "title.node")
           (-1);
       check_eq ~msg:"block navigation displays the containing page"
         (property_string renderer journal Lui_protocol.TextValue)
         "Journal";
       check_eq ~msg:"block navigation displays its parent"
         (property_string renderer parent Lui_protocol.TextValue)
         "Parent";
       dispatch application (Lui_protocol.Press parent);
       flush application;
       check_eq ~msg:"ancestor links stay in the current navigation stack"
         (if search_ then (App.model application).search_navigation_path
          else (App.model application).app_navigation_path)
         [ Model.NodeRoute "child"; Model.NodeRoute "parent" ])
    [ false; true ]

let composer_attachment_previews_remove_only_the_selected_draft () =
  let application = App.create (ios_backend ()) in
  let asset =
    {
      Model.uuid = "asset-a";
      title = "a.jpg";
      local_path = "/tmp/a.jpg";
      payload = "{}";
    }
  in
  start application;
  send application (Model.SelectGraph "Work");
  send application (Model.StageComposerAsset asset);
  send application
    (Model.StageComposerAsset { asset with Model.uuid = "asset-b" });
  flush application;
  let renderer = Lui_app.runtime application in
  let root = native_bottom_chrome renderer application in
  let preview =
    descendant_with_identifier renderer root "composer.asset.asset-a"
  in
  let remove =
    descendant_with_extension renderer application preview "composer-attachment-remove"
  in
  let attachment =
    descendant_with_identifier renderer root "button.attachment"
  in
  check_eq ~msg:"attachment preview is a square tile"
    (property_int renderer preview Lui_protocol.WidthValue)
    128;
  check_eq ~msg:"preview has room to recognize the attachment"
    (property_int renderer preview Lui_protocol.HeightValue)
    128;
  check_eq ~msg:"the attachment action uses a quiet symbol in the composer"
    (property_string renderer attachment Lui_protocol.SizeValue,
     property_string renderer attachment Lui_protocol.ForegroundValue)
    ("sm", "muted-foreground");
  check_eq ~msg:"the add symbol keeps a regular stroke weight"
    (property renderer attachment Lui_protocol.StyleClass)
    None;
  dispatch application (Lui_protocol.ExtensionEvent
    (remove, "composer-attachment-remove", "remove", Lui_protocol.String_map.empty));
  flush application;
  check_eq ~msg:"the close button removes only its own draft"
    (List.length (App.model application).composer_assets) 1;
  check_eq ~msg:"other attachments remain staged"
    (List.nth (App.model application).composer_assets 0).Model.uuid
    "asset-b";
  check_eq ~msg:"removing an attachment never submits it"
    (List.filter (function Model.SendAssetEffect _ -> true | _ -> false)
      (App.model application).pending_effects) [];
  let saved = List.find_map (function Model.PersistUISessionEffect (_, session) -> Some session
    | _ -> None) (List.rev (App.model application).pending_effects) |> Option.get in
  check_eq ~msg:"removing an attachment updates the saved session"
    (List.map (fun (asset : Model.composer_asset) -> asset.uuid) saved.assets) ["asset-b"]

let ui_session_relaunch_opens_home_and_preserves_capture () =
  let original =
    { (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      recent_graph_ids = ["graph-a"; "graph-b"];
      destination = Model.FlashcardsDestination;
      selected_page = Some {Model.uuid = "page-a"; title = "Previous page"; page_journal_day = None};
      composer_expanded = true;
      composer_tags = [{Model.uuid = "person"; title = "Person"; page_journal_day = None}];
      composer_assets = [{Model.uuid = "attachment"; title = "Unsent image";
        local_path = "/tmp/unsent.png"; payload = "{}"}];
      search_open = true;
      search_query = "hello";
      app_navigation_path = [Model.NodeRoute "page-a"];
      search_navigation_path = [Model.NodeRoute "block-b"];
      settings_open = true } in
  let saved = Model.ui_session original in
  let fresh = { (Model.initial ()) with Model.selected_graph_id = Some "graph-a";
    composer_draft = "Unsent text" } in
  let restored = Model.update fresh (Model.RestoreUISession saved) in
  check_eq ~msg:"a process relaunch always opens the journal home" restored.destination Model.JournalsDestination;
  check_eq ~msg:"previous sidebar pages are not selected again" restored.selected_page None;
  check_eq ~msg:"old app routes are not reopened" restored.app_navigation_path [];
  check_eq ~msg:"old search routes are not reopened" restored.search_navigation_path [];
  check_eq ~msg:"search stays closed on launch" restored.search_open false;
  check_eq ~msg:"settings stay closed on launch" restored.settings_open false;
  check_eq ~msg:"capture does not open the keyboard on launch" restored.composer_expanded false;
  check_eq ~msg:"launch does not refetch old pages, search or flashcards" restored.pending_effects [];
  check_eq ~msg:"unfinished text is preserved" restored.composer_draft "Unsent text";
  check_eq ~msg:"unfinished capture tags are preserved" restored.composer_tags original.composer_tags;
  check_eq ~msg:"unfinished attachments are preserved" restored.composer_assets original.composer_assets;
  check_eq ~msg:"recent graph ordering is preserved" restored.recent_graph_ids original.recent_graph_ids;
  let suspended = Model.update original Model.SaveUISession in
  check_eq ~msg:"saving a warm session does not navigate away" suspended.app_navigation_path original.app_navigation_path;
  check_eq ~msg:"saving a warm session keeps the current destination" suspended.destination original.destination;
  check_eq ~msg:"never restore another graph's state"
    (Model.update (Model.initial ()) (Model.RestoreUISession saved)) (Model.initial ());
  let draft_only = { saved with graph_id = None } in
  List.iter (fun graph ->
    let fresh = { (Model.initial ()) with selected_graph_id = graph } in
    let restored = Model.update fresh (Model.RestoreUISession draft_only) in
    check_eq ~msg:"an API reset preserves attachments without restoring graph navigation"
      restored { fresh with composer_assets = original.composer_assets }
  ) [None; Some "new-server-graph"]

let ui_session_preserves_independently_restored_composer_draft () =
  let previous =
    {
      (Model.initial ()) with
      Model.selected_graph_id = Some "graph-a";
      composer_draft = "Older draft";
    }
  in
  let session = Model.ui_session previous in
  List.iter
    (fun draft ->
      let fresh =
        { (Model.initial ()) with Model.selected_graph_id = Some "graph-a" }
      in
      let hydrated = Model.update fresh (Model.ApplyComposerDraft draft) in
      let restored = Model.update hydrated (Model.RestoreUISession session) in
      check_eq ~msg:"navigation restoration cannot replace authoritative text"
        restored.composer_draft draft)
    [ "Older draft / latest edit"; "" ]

let library_does_not_offer_an_empty_outline_editor () =
  let base = { (Model.initial ()) with Model.selected_graph = Some "Work";
    selected_page_ready = true } in
  let page title = { base with Model.selected_page = Some { uuid = "page"; title; page_journal_day = None } } in
  check ~msg:"normal empty pages still allow a first block"
    (View_base.node_can_add_first_block_ (page "Notes"));
  check ~msg:"Library has no empty outliner prompt"
    (not (View_base.node_can_add_first_block_ (page "Library")))

let graph_picker_prioritizes_downloaded_and_recent_graphs () =
  let graph id = { Model.id; name = id; is_encrypted = false; is_ready = true; is_local_only = false; role = None } in
  let initial = { (Model.initial ()) with Model.graphs = List.map graph ["remote"; "old"; "recent"];
    local_graph_ids = ["old"; "recent"] } in
  let open_graph current graph_id =
    let pending = Model.update current (Model.RequestOpenGraph graph_id) in
    let id = pending.next_effect_id - 1 in
    let in_flight = Model.update pending (Model.DequeueEffect id) in
    Model.update in_flight (Model.ResolveEffect (id, true, "")) in
  let opened = open_graph (open_graph initial "old") "recent" in
  let ids current = List.map (fun (g : Model.graph) -> g.id) (View_base.model_graphs current) in
  check_eq ~msg:"downloaded graphs precede remote ones and use most-recent order"
    (ids opened) ["recent"; "old"; "remote"];
  let restored = Model.update { initial with selected_graph_id = opened.selected_graph_id }
    (Model.RestoreUISession (Model.ui_session opened)) in
  check_eq ~msg:"recent graph ordering survives app relaunch"
    (ids restored) ["recent"; "old"; "remote"]

let quick_actions_open_from_existing_navigation () =
  let current =
    {
      (Model.initial ()) with
      Model.search_open = true;
      settings_open = true;
      destination = Model.FlashcardsDestination;
      composer_draft = "Keep my draft";
      app_navigation_path = [ Model.NodeRoute "old-page" ];
      search_navigation_path = [ Model.NodeRoute "old-search" ];
    }
  in
  let capture = Model.update current (Model.OpenQuickAction "capture") in
  let audio = Model.update current (Model.OpenQuickAction "audio") in
  let journal = Model.update current (Model.OpenQuickAction "journal") in
  check_eq ~msg:"quick capture targets the journal" capture.destination
    Model.JournalsDestination;
  check_eq ~msg:"quick action closes search overlay" capture.search_open
    false;
  check_eq ~msg:"quick action closes settings overlay"
    capture.settings_open false;
  check_eq ~msg:"quick action clears previous page navigation"
    capture.app_navigation_path [];
  check_eq ~msg:"quick action clears previous search navigation"
    capture.search_navigation_path [];
  check_eq ~msg:"quick capture opens composer" capture.composer_expanded
    true;
  check_eq ~msg:"quick action preserves unsent text" capture.composer_draft
    "Keep my draft";
  check_eq ~msg:"audio returns into composer" audio.composer_expanded true;
  check_eq ~msg:"audio clears page then opens recorder"
    (List.length audio.pending_effects) 2;
  check_eq ~msg:"journal action shows journal" journal.composer_expanded
    false;
  check_eq ~msg:"unknown actions do nothing"
    (Model.update current (Model.OpenQuickAction "unknown"))
    current

let local_only_mode_hides_cloud_auth_and_settings () =
  let patch = Native_bridge.initialize 3 4 5 in
  check ~msg:"local-only initialization skips authentication screen"
    (not (contains "screen.authentication" patch));
  check ~msg:"local-only initialization mounts graph picker directly"
    (contains "screen.graph-picker" patch);
  check ~msg:"local-only graph picker hides server refresh button"
    (not (contains "button.graphs.refresh" patch));
  let application =
    App.create_with_authentication (kotlin_backend ()) "localOnly"
  in
  start application;
  flush application;
  let renderer = Lui_app.runtime application in
  let root = Lui_app.root_node application in
  check_eq ~msg:"authentication screen absent"
    (descendant_with_identifier renderer root "screen.authentication") (-1);
  check ~msg:"graph picker present"
    (descendant_with_identifier renderer root "screen.graph-picker" <> -1);
  check_eq ~msg:"picker refresh button absent"
    (descendant_with_identifier renderer root "button.graphs.refresh") (-1);
  (* Opening create-graph sheet hides E2EE and submits an unencrypted create effect. *)
  send application Model.OpenCreateGraph;
  flush application;
  check_eq ~msg:"E2EE toggle hidden in local-only create sheet"
    (descendant_with_identifier renderer root "toggle.graph-encryption") (-1);
  send application (Model.ChangeNewGraphName "Notizen");
  send application Model.SubmitCreateGraph;
  flush application;
  check_eq ~msg:"local-only create submits unencrypted CreateGraphEffect"
    (Lui_app.model application).pending_effects
    [ Model.CreateGraphEffect (1, "Notizen", false, "") ];
  send application Model.DismissCreateGraph;
  (* Settings hides Account, Sync server, server push, Community, Account deletion, Privacy Policy, Sign Out. *)
  send application Model.OpenSettings;
  flush application;
  List.iter
    (fun id ->
      check_eq ~msg:("cloud setting must be hidden in local-only mode: " ^ id)
        (descendant_with_identifier renderer root id) (-1))
    [
      "label.settings.account";
      "button.sign-in";
      "label.settings.sync-server";
      "field.base-url";
      "switch.settings.push.enabled";
      "switch.settings.push.comments";
      "switch.settings.push.reactions";
      "label.settings.community";
      "link.settings.account-deletion";
      "link.settings.privacy-policy";
      "button.sign-out";
    ];
  List.iter
    (fun id ->
      check ~msg:("local setting must stay visible in local-only mode: " ^ id)
        (descendant_with_identifier renderer root id <> -1))
    [
      "label.settings.general";
      "label.settings.editor";
      "label.settings.push";
      "switch.settings.automatic-task-reminders";
      "label.settings.about";
    ];
  send application Model.DismissSettings;
  (* Open a local-only graph and confirm sync status indicators stay hidden. *)
  send application
    (Model.ApplyLocalGraphIds [ "local-graph-1" ]);
  send application
    (Model.ApplyCoreSnapshot
       {
         (empty_core_projection ()) with
         graph_name = Some "Notizen";
         selected_graph_id = Some "local-graph-1";
         graphs =
           [
             {
               Model.id = "local-graph-1";
               name = "Notizen";
               is_encrypted = false;
               is_ready = true;
               is_local_only = true;
               role = None;
             };
           ];
       });
  flush application;
  let more = descendant_with_identifier renderer root "button.journals.more" in
  check ~msg:"journal overflow menu remains available" (more <> -1);
  check ~msg:"calendar action remains available"
    (descendant_with_identifier renderer more "button.journal-calendar" <> -1);
  check_eq ~msg:"sync indicator hidden in journal overflow menu"
    (descendant_with_identifier renderer more "sync.disconnected") (-1);
  check_eq ~msg:"sync connected indicator hidden in journal overflow menu"
    (descendant_with_identifier renderer more "sync.connected") (-1);
  check_eq ~msg:"sync indicator hidden in header"
    (descendant_with_identifier renderer root "sync.disconnected") (-1)

let cases =
  [
    case "local-only-mode-hides-cloud-auth-and-settings" local_only_mode_hides_cloud_auth_and_settings;
    case "recovered snapshot prunes deleted navigation routes" recovered_snapshot_prunes_deleted_navigation_routes;
    case "recovered snapshot keeps a zoomed search result" recovered_snapshot_keeps_a_zoomed_search_result;
    case "recovered snapshot prunes search beneath an app link" recovered_snapshot_prunes_search_beneath_an_app_link;
    case "native bridge preserves reentrant flush batches" native_bridge_preserves_reentrant_flush_batches;
    case "search-routes-mount-their-own-editor-toolbar" search_routes_mount_their_own_editor_toolbar;
    case "native-bridge-preserves-viewport-width" native_bridge_preserves_viewport_width;
    case "sidebar-navigation-respects-native-viewport" sidebar_navigation_respects_native_viewport_width;
    case "reading-content-uses-adaptive-insets" reading_content_uses_adaptive_insets_on_both_native_hosts;
    case "sync-checkpoint-encoding-is-lg-owned" sync_checkpoint_encoding_is_lg_owned;
    case "flashcard-state-codec-is-lg-owned" flashcard_state_codec_is_lg_owned;
    case "edn-codec-is-lg-owned" edn_codec_is_lg_owned;
    case "datascript-value-ref-conversion-is-lg-owned" datascript_value_ref_conversion_is_lg_owned;
    case "ref-text-converts-between-editor-and-storage-forms" ref_text_converts_between_editor_and_storage_forms;
    case "ref-text-respects-markdown-context" ref_text_respects_markdown_context;
    case "ref-text-tag-labels-round-trip-punctuation" ref_text_tag_labels_round_trip_punctuation;
    case "fractional-order-generates-logseq-compatible-keys" fractional_order_generates_logseq_compatible_keys;
    case "empty-outliner-rows-use-the-main-untitled-accessibility-title" empty_outliner_rows_use_the_main_untitled_accessibility_title;
    case "synced-header-control-uses-the-main-accessibility-label" synced_header_control_uses_the_main_accessibility_label;
    case "sync-indicator-prioritizes-connectivity-before-pending-work" sync_indicator_prioritizes_connectivity_before_pending_work;
    case "capture-and-offline-transport-show-pending-sync" capture_and_offline_transport_show_pending_sync;
    case "authenticated-sync-indicator-uses-only-yellow-or-green" authenticated_sync_indicator_uses_only_yellow_or_green;
    case "sync-indicator-is-neutral-without-authentication" sync_indicator_is_neutral_without_authentication;
    case "settings-navigation-and-diagnostics-are-lg-owned" settings_navigation_and_diagnostics_are_lg_owned;
    case "settings-preferences-persist-without-dismissing-the-sheet" settings_preferences_persist_without_dismissing_the_sheet;
    case "settings dark theme persists independently of appearance"
      settings_dark_theme_persists_independently_of_appearance;
    case "settings-reject-invalid-connections" settings_reject_invalid_connections;
    case "settings-ignore-legacy-sidebar-preferences" settings_ignore_legacy_sidebar_preferences;
    case "runtime-log-filters-refresh-and-successful-results-enter-lg-state" runtime_log_filters_refresh_and_successful_results_enter_lg_state;
    case "graph-effect-success-owns-selection-and-selected-deletion-cleanup" graph_effect_success_owns_selection_and_selected_deletion_cleanup;
    case "graph-refresh-failure-enters-the-picker-error-state" graph_refresh_failure_enters_the_picker_error_state;
    case "encrypted-graph-unlock-is-owned-by-lg" encrypted_graph_unlock_is_owned_by_lg;
    case "encrypted-graph-snapshot-prompts-once-per-selection" encrypted_graph_snapshot_prompts_once_per_selection;
    case "encrypted-graph-unlock-renders-the-secure-field-contract" encrypted_graph_unlock_renders_the_secure_field_contract;
    case "encrypted-graph-unlock-has-a-stable-native-effect-payload" encrypted_graph_unlock_has_a_stable_native_effect_payload;
    case "graph-database-export-has-a-stable-native-effect-payload" graph_database_export_has_a_stable_native_effect_payload;
    case "cancel-outliner-editing-has-a-stable-native-effect-payload" cancel_outliner_editing_has_a_stable_native_effect_payload;
    case "returning from profile preserves the sync server draft" returning_from_profile_preserves_the_sync_server_draft;
    case "settings-render-the-main-branch-navigation-contract" settings_render_the_main_branch_navigation_contract;
    case "settings-follow-background-refresh-status" settings_follow_background_refresh_status;
    case "kotlin-settings-sheet-uses-one-bounded-scroll-layout" kotlin_settings_sheet_uses_one_bounded_scroll_layout;
    case "kotlin-runtime-log-actions-fit-phone-width" kotlin_runtime_log_actions_fit_phone_width;
    case "kotlin-settings-use-full-width-material-controls" kotlin_settings_use_full_width_material_controls;
    case "android-disclosure-icons-use-material-semantics" android_disclosure_icons_use_material_semantics;
    case "settings-language-picker-exposes-and-validates-all-main-choices" settings_language_picker_exposes_and_validates_all_main_choices;
    case "settings-community-links-use-a-typed-platform-boundary" settings_community_links_use_a_typed_platform_boundary;
    case "local-graphs-remain-accessible-without-authentication" local_graphs_remain_accessible_without_authentication;
    case "sync-indicator-routes-to-sign-in-when-required" sync_indicator_routes_to_sign_in_when_required;
    case "signed-out-users-can-choose-downloaded-graphs" signed_out_users_can_choose_downloaded_graphs;
    case "authentication-entry-is-lg-owned-and-idempotent" authentication_entry_is_lg_owned_and_idempotent;
    case "authentication-screen-renders-from-lg-state" authentication_screen_renders_from_lg_state;
    case "authentication-screen-uses-the-product-name-on-every-host" authentication_screen_uses_the_product_name_on_every_host;
    case "outliner-editor-extension-contract-is-pinned" outliner_editor_extension_contract_is_pinned;
    case "native-editor-indentation-publishes-current-draft-before-moving" native_editor_indentation_publishes_the_current_draft_before_moving;
    case "native-editor-reserves-tab-while-completion-is-open" native_editor_reserves_tab_while_completion_is_open;
    case "outliner-block-content-extension-contract-is-pinned" outliner_block_content_extension_contract_is_pinned;
    case "native-navigation-stack-extension-contract-is-pinned" native_navigation_stack_extension_contract_is_pinned;
    case "native-search-presentation-extension-contract-is-pinned" native_search_presentation_extension_contract_is_pinned;
    case "liquid-glass-is-a-native-local-tweak" liquid_glass_is_a_native_local_tweak;
    case "outliner-drag-selects-once-and-drop-keeps-placement" outliner_drag_selects_once_and_drop_keeps_placement;
    case "initial-shell-renders-the-graph-picker-without-a-selected-graph" initial_shell_renders_the_graph_picker_without_a_selected_graph;
    case "graph-picker-not-ready-status-matches-main-copy" graph_picker_not_ready_status_matches_main_copy;
    case "graph-picker-matches-main-layout-actions-errors-and-overflow-menu" graph_picker_matches_main_layout_actions_errors_and_overflow_menu;
    case "kotlin-graph-picker-uses-a-material-empty-state" kotlin_graph_picker_uses_a_material_empty_state;
    case "persisted-graph-loading-hides-the-launch-picker" persisted_graph_loading_hides_the_launch_picker;
    case "kotlin-loading-and-errors-use-material-feedback-surfaces" kotlin_loading_and_errors_use_material_feedback_surfaces;
    case "graph-and-sync-actions-update-retained-status-in-place" graph_and_sync_actions_update_retained_status_in_place;
    case "existing-icons-render-and-clear-across-graphs" existing_icons_render_and_clear_across_graphs;
    case "sync-details-show-websocket-server-rejections" sync_details_show_websocket_server_rejections;
    case "sync-details-show-every-server-rejection" sync_details_show_every_server_rejection;
    case "sync-details-render-projected-cursor-and-trigger-the-existing-pump" sync_details_render_projected_cursor_and_trigger_the_existing_pump;
    case "sync-details-show-the-last-sync-failure" sync_details_show_the_last_sync_failure;
    case "automatic pending sync never requests a socket restart" automatic_pending_sync_never_requests_a_socket_restart;
    case "effect completion uploads without restarting the socket" effect_completion_requests_uploads_without_restarting_the_socket;
    case "pending-sync-patches-preserve-the-current-screen-and-cursor" pending_sync_patches_preserve_the_current_screen_and_cursor;
    case "graph-catalog-patches-preserve-the-active-editor-state" graph_catalog_patches_preserve_the_active_editor_state;
    case "sidebar-state-and-page-selection-are-owned-by-lg" sidebar_state_and_page_selection_are_owned_by_lg;
    case "sidebar-renders-main-branch-navigation-identifiers" sidebar_renders_main_branch_navigation_identifiers;
    case "sidebar-drag-reserves-app-navigation" sidebar_drag_reserves_app_navigation;
    case "selected-sidebar-pages-render-their-outliner-and-related-content" selected_sidebar_pages_render_their_outliner_and_related_content;
    case "flashcard-presentation-and-review-state-are-owned-by-lg" flashcard_presentation_and_review_state_are_owned_by_lg;
    case "load-older-journals-coalesces-while-pending" load_older_journals_coalesces_while_pending;
    case "unrelated-snapshots-preserve-the-journal-pagination-window" unrelated_snapshots_preserve_the_journal_pagination_window;
    case "journal-node-insertion-keeps-the-rendered-sibling-position" journal_node_insertion_keeps_the_rendered_sibling_position;
    case "capture-refreshes-the-retained-journal-behind-a-node-route" capture_refreshes_the_retained_journal_behind_a_node_route;
    case "recent-journal-edits-refresh-the-retained-journals-pane" recent_journal_edits_refresh_the_retained_journals_pane;
    case "synchronized-capture-refreshes-an-already-visible-journal" synchronized_capture_refreshes_an_already_visible_journal;
    case "journal-refresh-applies-edits-deletions-and-a-new-day-without-loading-older-days" journal_refresh_applies_edits_deletions_and_a_new_day_without_loading_older_days;
    case "flashcard-reveal-state-resets-only-when-the-current-card-changes" flashcard_reveal_state_resets_only_when_the_current_card_changes;
    case "flashcards-render-the-main-branch-reveal-and-rating-contract" flashcards_render_the_main_branch_reveal_and_rating_contract;
    case "flashcards-render-empty-and-non-cloze-control-states" flashcards_render_empty_and_non_cloze_control_states;
    case "sidebar-flashcards-link-selects-the-flashcard-destination" sidebar_flashcards_link_selects_the_flashcard_destination;
    case "graph-catalog-and-lifecycle-state-are-owned-by-lg" graph_catalog_and_lifecycle_state_are_owned_by_lg;
    case "graph-picker-surfaces-open-graph-effect-failures" graph_picker_surfaces_open_graph_effect_failures;
    case "shared-graphs-have-a-distinct-section" shared_graphs_have_a_distinct_section_and_keep_downloaded_membership;
    case "graphs-render-the-existing-catalog-and-modal-contract" graphs_render_the_existing_catalog_and_modal_contract;
    case "kotlin-graphs-use-a-compact-material-action-group" kotlin_graphs_use_a_compact_material_action_group;
    case "kotlin-add-graph-sheet-uses-one-material-form-layout" kotlin_add_graph_sheet_uses_one_material_form_layout;
    case "kotlin-add-graph-sheet-shows-creation-errors-inline" kotlin_add_graph_sheet_shows_creation_errors_inline;
    case "graph-lifecycle-operations-show-loading" graph_lifecycle_operations_show_loading;
    case "graph-lifecycle-effects-disable-duplicate-actions" graph_lifecycle_effects_disable_duplicate_actions;
    case "empty-graph-picker-replaces-refresh-with-progress-while-loading" empty_graph_picker_replaces_refresh_with_progress_while_loading;
    case "graph-deletion-confirmation-names-the-local-graph" graph_deletion_confirmation_names_the_local_graph;
    case "kotlin-language-keeps-sidebar-children-live" kotlin_language_changes_keep_the_sidebar_children_live;
    case "kotlin-graph-deletion-uses-a-material-destructive-dialog" kotlin_graph_deletion_uses_a_material_destructive_dialog;
    case "search-lifecycle-keeps-query-owned-by-the-lg-model" search_lifecycle_keeps_query_owned_by_the_lg_model;
    case "bottom-chrome-presentation-is-mutually-exclusive" bottom_chrome_presentation_is_mutually_exclusive;
    case "composer-matches-the-main-branch-expand-draft-and-send-contract" composer_matches_the_main_branch_expand_draft_and_send_contract;
    case "ios-navigation-capture-controls-preserve-drafts-and-actions" ios_navigation_capture_controls_preserve_drafts_and_actions;
    case "quick-capture-confirms-only-successful-local-saves" quick_capture_confirms_only_successful_local_saves;
    case "quick-capture-restarts-confirmation-for-each-save" quick_capture_restarts_confirmation_for_each_save;
    case "ios-bottom-tabs-and-actions-use-separate-groups" ios_bottom_tabs_and_actions_use_separate_groups;
    case "composer-dismissal-preserves-an-unsent-draft" composer_dismissal_preserves_an_unsent_draft;
    case "pending-outliner-text-keeps-the-latest-optimistic-edit" pending_outliner_text_keeps_the_latest_optimistic_edit;
    case "outliner-typing-retains-reference-candidates" outliner_typing_retains_reference_candidates;
    case "reference-autocomplete-remains-mounted-while-typing" reference_autocomplete_remains_mounted_while_typing;
    case "favorite-blocks-open-at-the-root" favorite_blocks_open_at_the_root;
    case "completion-requests-native-caret-selection" completion_requests_native_caret_selection;
    case "autocomplete-selection-waits-for-pending-text-to-settle" autocomplete_selection_waits_for_pending_text_to_settle;
    case "hide-keyboard-waits-for-saved-outliner-projection" hide_keyboard_waits_for_saved_outliner_projection;
    case "leaving-block-editor-does-not-reopen-capture" leaving_block_editor_does_not_reopen_capture;
    case "outliner-return-handoff-retains-one-native-editor-node" outliner_return_handoff_retains_one_native_editor_node;
    case "composer-draft-restore-focus-and-dismissal-are-owned-by-lg" composer_draft_restore_focus_and_dismissal_are_owned_by_lg;
    case "composer-refocus-always-emits-an-autofocus-edge" composer_refocus_always_emits_an_autofocus_edge;
    case "composer-renders-autofocus-and-native-outside-dismissal" composer_renders_autofocus_and_native_outside_dismissal;
    case "composer-focus-targets-do-not-wrap-native-menu-controls" composer_focus_targets_do_not_wrap_native_menu_controls;
    case "kotlin-journal-calendar-uses-native-presentation" kotlin_journal_calendar_uses_the_shared_native_presentation_effect;
    case "kotlin-composer-preserves-the-capture-contract" kotlin_composer_preserves_the_capture_contract;
    case "home task reminders use the existing editor" home_task_reminder_opens_the_existing_sheet;
    case "ios-composer-reference-button-completes-in-place" ios_composer_reference_button_completes_in_place;
    case "kotlin-sidebar-uses-compact-material-drawer-metrics" kotlin_sidebar_uses_compact_material_drawer_metrics;
    case "composer-attachment-selection-is-owned-by-lg" composer_attachment_selection_is_owned_by_lg;
    case "composer-camera-preserves-draft" composer_camera_preserves_draft;
    case "composer-attachment-menu-preserves-main-actions" composer_attachment_menu_preserves_main_actions;
    case "composer-attachment-picker-owns-each-presented-action" composer_attachment_picker_owns_each_presented_action;
    case "composer-task-status-selection-and-send-are-owned-by-lg" composer_task_status_selection_and_send_are_owned_by_lg;
    case "composer-task-status-button-toggles-todo" composer_task_status_button_toggles_todo;
    case "task-capture-has-a-stable-native-effect-payload" task_capture_has_a_stable_native_effect_payload;
    case "task-status-choices-respect-configured-catalog-and-unloaded-fallback" task_status_choices_respect_configured_catalog_and_unloaded_fallback;
    case "native-bridge-renders-restored-authentication-in-the-first-patch" native_bridge_renders_restored_authentication_in_the_first_patch;
    case "native-bridge-selects-the-kotlin-host-profile" native_bridge_selects_the_kotlin_host_profile;
    case "kotlin-search-presentation-owns-an-opaque-background" kotlin_search_presentation_owns_an_opaque_background;
    case "kotlin-node-route-owns-an-opaque-background" kotlin_node_route_owns_an_opaque_background;
    case "native-bridge-drains-and-resolves-typed-effects-once" native_bridge_drains_and_resolves_typed_effects_once;
    case "successful-effect-resolution-preserves-the-core-response-for-projection" successful_effect_resolution_preserves_the_core_response_for_projection;
    case "app-navigation-matches-the-main-branch-path-contract" app_navigation_matches_the_main_branch_path_contract;
    case "native-header-title-follows-the-active-destination" native_header_title_follows_the_active_destination;
    case "native-header-title-follows-the-optimistic-navigation-path" native_header_title_follows_the_optimistic_navigation_path;
    case "native-back-count-is-reduced-as-one-navigation-transition" native_back_count_is_reduced_as_one_navigation_transition;
    case "navigation-requests-and-back-cross-the-core-effect-boundary" navigation_requests_and_back_cross_the_core_effect_boundary;
    case "native-search-back-and-dismiss-own-the-full-screen-search-path" native_search_back_and_dismiss_own_the_full_screen_search_path;
    case "native-search-query-event-updates-the-lg-search-model" native_search_query_event_updates_the_lg_search_model;
    case "destination-navigation-ends-active-outliner-editing" destination_navigation_ends_active_outliner_editing;
    case "failed-navigation-effects-restore-the-optimistic-path" failed_navigation_effects_restore_the_optimistic_path;
    case "active-node-route-renders-a-core-backed-navigation-screen" active_node_route_renders_a_core_backed_navigation_screen;
    case "ios-node-navigation-is-owned-by-the-native-stack" ios_node_navigation_is_owned_by_the_native_stack;
    case "kotlin-navigation-and-search-own-composed-standard-children" kotlin_navigation_and_search_own_composed_standard_children;
    case "kotlin-navigation-places-only-the-latest-page" kotlin_navigation_places_only_the_latest_page;
    case "kotlin-navigation-renders-each-active-node-row-once" kotlin_navigation_renders_each_active_node_row_once;
    case "kotlin-selected-pages-retain-the-hidden-journal-pane" kotlin_selected_pages_retain_the_hidden_journal_pane;
    case "editor-pickers-own-focus-without-unmounting-the-block" editor_pickers_own_focus_without_unmounting_the_block;
    case "android composing event preserves title and caret" android_composing_event_preserves_title_and_caret;
    case "android toolbar event crosses native ABI with current draft" android_toolbar_event_crosses_the_native_abi_with_its_current_draft;
    case "android indentation does not reprocess unchanged stored syntax" android_indentation_does_not_reprocess_unchanged_stored_syntax;
    case "retained-panes-mount-only-the-visible-editor" retained_panes_mount_only_the_visible_editor;
    case "kotlin-selected-page-navigation-renders-the-opened-node" kotlin_selected_page_navigation_renders_the_opened_node;
    case "native-navigation-retains-the-journal-and-every-node-route" native_navigation_retains_the_journal_and_every_node_route;
    case "native-navigation-retains-repeated-node-visits" native_navigation_retains_repeated_node_visits;
    case "journal-navigation-exposes-an-immediate-preview-route" journal_navigation_exposes_an_immediate_preview_route;
    case "journal-home-places-today-references-before-older-days" journal_home_places_today_references_before_older_days;
    case "journal-placeholders-only-follow-their-own-page-editor" journal_placeholders_only_follow_their_own_page_editor;
    case "block-navigation-exposes-an-immediate-outliner-preview-route" block_navigation_exposes_an_immediate_outliner_preview_route;
    case "popped-native-path-restores-root-before-core-route-cleanup" popped_native_path_restores_root_before_core_route_cleanup;
    case "app-and-search-routes-are-retained-by-distinct-native-stacks" app_and_search_routes_are_retained_by_distinct_native_stacks;
    case "closed-search-does-not-render-core-node-routes" closed_search_does_not_render_core_node_routes;
    case "empty-node-routes-add-the-first-block-through-the-core" empty_node_routes_add_the_first_block_through_the_core;
    case "older-journals-use-an-invisible-scroll-sentinel" older_journals_use_an_invisible_scroll_sentinel;
    case "encrypted-graph-creation-requests-and-confirms-account-password" encrypted_graph_creation_requests_and_confirms_account_password;
    case "short-journals-rearm-pagination-after-each-response" short_journals_rearm_pagination_after_each_response;
    case "journal-prefetches-before-reaching-its-loaded-end" journal_prefetches_before_reaching_its_loaded_end;
    case "downloaded-graph-rearms-initially-exhausted-journals" downloaded_graph_rearms_initially_exhausted_journals;
    case "graph-switch-rearms-journal-pagination" graph_switch_rearms_journal_pagination;
    case "journal-agenda-is-retained-across-navigation" journal_agenda_is_retained_across_navigation;
    case "tasks-sort-by-status-uses-configured-order" tasks_sort_by_status_uses_configured_order;
    case "journal-task-results-edit-and-select-the-source-block" journal_task_results_edit_and_select_the_source_block;
    case "task view changes settle the editor and respect selection" task_view_changes_settle_the_editor_and_respect_selection;
    case "older-journals-only-appear-at-the-journal-root" older_journals_only_appear_at_the_journal_root;
    case "journal-date-headings-open-their-page-on-both-hosts" journal_date_headings_open_their_page_on_both_hosts;
    case "calendar dates follow the app language" localized_calendar_dates;
    case "journal titles follow the graph format on both hosts" journal_titles_follow_the_graph_format;
    case "Discussion rows align with task dates on both native hosts" discussion_rows_align_with_task_dates;
    case "notifications use local date and time with a year only when needed" notification_time_uses_local_date_and_time;
    case "notification month filter persists and keeps older read state" notifications_filter_month_and_preserve_read_history;
    case "journal-section-markers-preserve-boundaries-and-stable-pages" journal_section_markers_preserve_boundaries_and_stable_pages;
    case "journal-section-markers-recompute-after-row-splices" journal_section_markers_recompute_after_row_splices;
    case "journal-home-keeps-first-day-viewport-and-later-block-items-flat" journal_home_keeps_first_day_viewport_and_later_block_items_flat;
    case "android-blank-space-journal-edges-and-caret-offsets" android_blank_space_uses_journal_edges_and_explicit_caret_offsets;
    case "journal-rows-stay-flat-while-retaining-the-first-viewport" journal_rows_stay_flat_while_retaining_the_first_viewport;
    case "selected-pages-do-not-render-journal-home-headings" selected_pages_do_not_render_journal_home_headings;
    case "search-navigation-is-isolated-and-cleared-with-the-presentation" search_navigation_is_isolated_and_cleared_with_the_presentation;
    case "search-query-publishes-a-core-effect-and-rejects-stale-results" search_query_publishes_a_core_effect_and_rejects_stale_results;
    case "native-search-accepts-nonempty-unicode-queries" native_search_accepts_nonempty_unicode_queries;
    case "shortening-search-clears-results-and-queued-requests" shortening_search_clears_results_and_queued_requests;
    case "native-page-title-waits-for-the-content-heading-to-scroll" native_page_title_waits_for_the_content_heading_to_scroll;
    case "search-uses-regular-list-and-paginates-on-scroll" search_uses_a_regular_list_and_paginates_on_scroll;
    case "search-results-render-as-keyed-native-rows" search_results_render_as_keyed_native_rows;
    case "search-renders-main-empty-states-and-result-sections" search_renders_main_empty_states_and_result_sections;
    case "search-navigation-preserves-result-list" search_navigation_preserves_the_result_list;
    case "duplicate-search-query-events-preserve-completed-results" duplicate_search_query_events_preserve_completed_results;
    case "native-search-clear-updates-lg-owned-query" native_search_clear_updates_lg_owned_query;
    case "core-snapshot-renders-keyed-outliner-rows" core_snapshot_renders_keyed_outliner_rows;
    case "saving-nested-block-preserves-native-row-indentation" saving_nested_block_preserves_native_row_indentation;
    case "reselecting-the-current-page-preserves-loaded-rows" reselecting_the_current_page_preserves_loaded_rows;
    case "empty-cached-rows-remain-renderable-during-hydration" empty_cached_rows_remain_renderable_during_hydration;
    case "large-node-pages-virtualize-each-nested-block" large_node_pages_virtualize_each_nested_block;
    case "scrolling-prefetches-content-before-mounting-the-next-window" scrolling_prefetches_content_before_mounting_the_next_window;
    case "scrolling-keeps-the-active-editor-outside-the-visible-window" scrolling_keeps_the_active_editor_outside_the_visible_window;
    case "kotlin-large-pages-mount-only-the-requested-window" kotlin_large_pages_mount_only_the_requested_window;
    case "ten-thousand-blocks-mount-only-the-requested-window" ten_thousand_blocks_mount_only_the_requested_window;
    case "distant-outline-contents-load-without-replacing-the-page" distant_outline_contents_are_loaded_without_replacing_the_page;
    case "returning-to-a-scrolled-page-keeps-hydrated-rows-mounted" returning_to_a_scrolled_page_keeps_hydrated_rows_mounted;
    case "search-only-patches-preserve-the-open-outline" search_only_patches_preserve_the_open_outline;
    case "reference-breadcrumbs-keep-their-navigation-context" reference_breadcrumbs_keep_their_navigation_context;
    case "tagged-nodes-keep-the-linked-references-section" tagged_nodes_keep_the_linked_references_section;
    case "linked reference groups and disclosure reach native rows" linked_reference_groups_and_disclosure_reach_native_rows;
    case "tag-and-property-pages-hide-blocks-but-keep-objects" tag_and_property_pages_hide_blocks_but_keep_objects;
    case "switching-graphs-resets-the-journal-viewport" switching_graphs_resets_the_journal_viewport;
    case "large-tag-and-reference-sections-virtualize-each-block" large_tag_and_reference_sections_virtualize_each_block;
    case "selected-page-waits-for-blocks-before-showing-empty-state" selected_page_waits_for_blocks_before_showing_empty_state;
    case "outliner-rows-live-inside-a-native-virtual-list" outliner_rows_live_inside_a_native_virtual_list;
    case "projected-markup-renders-through-the-native-rich-block-extension" projected_markup_renders_through_the_native_rich_block_extension;
    case "projected-assets-render-and-open-through-the-native-extension" projected_assets_render_and_open_through_the_native_extension;
    case "outliner-row-press-publishes-a-typed-core-effect" outliner_row_press_publishes_a_typed_core_effect;
    case "kotlin-rich-rows-own-their-primary-tap" kotlin_rich_rows_own_their_primary_tap;
    case "active-page-actions-use-typed-core-and-platform-effects" active_page_actions_use_typed_core_and_platform_effects;
    case "zoomed journal blocks expose block deletion" zoomed_journal_block_has_a_block_delete_action;
    case "page-delete-dialog-exposes-stable-material-actions" page_delete_dialog_exposes_stable_material_actions;
    case "connection-menu-matches-active-page-actions" connection_menu_matches_active_page_actions;
    case "page-and-block-overflow-keeps-one-native-icon" page_and_block_overflow_keeps_one_native_icon;
    case "native-toolbar-navigation-replay" native_toolbar_navigation_replay;
    case "outliner-structure-controls-use-native-navigation-and-core-effects" outliner_structure_controls_use_native_navigation_and_core_effects;
    case "outliner-task-status-selection-uses-the-core-event-boundary" outliner_task_status_selection_uses_the_core_event_boundary;
    case "ios-tweak-mounts-keep-children-before-attachment" ios_tweak_mounts_keep_children_before_attachment;
    case "kotlin-outliner-markers-match-ios-visual-metrics" kotlin_outliner_markers_match_ios_visual_metrics;
    case "ios rows use one native layout and keep typed actions" ios_rows_use_one_native_layout_and_keep_typed_actions;
    case "outliner-rows-render-status-tags-and-sync-failures" outliner_rows_render_status_tags_and_sync_failures;
    case "existing-outliner-tags-remove-from-the-owning-node" existing_outliner_tag_menus_remove_from_the_owning_node;
    case "outliner-long-press-selection-and-toolbar-use-typed-effects" outliner_long_press_selection_and_toolbar_use_typed_effects;
    case "parent selection highlights visible descendants" parent_selection_highlights_visible_descendants;
    case "typed toolbars keep reactive width and labels" typed_toolbars_keep_reactive_width_and_labels;
    case "pushed-node-selection-has-a-destination-toolbar" pushed_node_selection_has_a_destination_toolbar;
    case "kotlin-outliner-selection-toolbar-uses-compact-material-actions" kotlin_outliner_selection_toolbar_uses_compact_material_actions;
    case "kotlin-outliner-editor-toolbar-uses-a-material-bottom-surface" kotlin_outliner_editor_toolbar_uses_a_material_bottom_surface;
    case "outliner-editor-toolbar-and-autocomplete-use-core-owned-state" outliner_editor_toolbar_and_autocomplete_use_core_owned_state;
    case "kotlin-outliner-autocomplete-stacks-above-the-editor-toolbar" kotlin_outliner_autocomplete_stacks_above_the_editor_toolbar;
    case "outliner-rows-preserve-depth-zoom-and-collapse-controls" outliner_rows_preserve_depth_zoom_and_collapse_controls;
    case "journal-child-blocks-keep-zoom-navigation" journal_child_blocks_keep_zoom_navigation;
    case "outliner-row-splices-update-the-existing-keyed-projection" outliner_row_splices_update_the_existing_keyed_projection;
    case "native-bridge-returns-initial-and-disposal-patch-batches" native_bridge_returns_initial_and_disposal_patch_batches;
    case "native-bridge-preserves-native-search-query-values" native_bridge_preserves_native_search_query_values;
    case "native-bridge-preserves-native-navigation-back-counts" native_bridge_preserves_native_navigation_back_counts;
    case "journal-list-remains-retained-across-sidebar-destinations" journal_list_remains_retained_across_sidebar_destinations;
    case "sidebar-selection-follows-visible-destination" sidebar_selection_follows_visible_destination;
    case "native-outliner-controls-match-first-line-and-main-status-shapes" native_outliner_controls_match_first_line_and_main_status_shapes;
    case "composer-stages-multiple-assets-until-confirmed" composer_stages_multiple_assets_until_confirmed;
    case "composer-asset-failure-retains-draft-and-success-removes-it" composer_asset_failure_retains_draft_and_success_removes_it;
    case "sidebar-settings-opens-sheet-directly" sidebar_settings_opens_sheet_directly;
    case "search-reveal-mounts-only-the-target-window" search_reveal_mounts_only_the_target_window;
    case "selected-page-survives-node-navigation" selected_page_survives_node_navigation;
    case "block-node-breadcrumbs-preserve-navigation-context" block_node_breadcrumbs_preserve_navigation_context;
    case "composer-attachment-previews-remove-only-the-selected-draft" composer_attachment_previews_remove_only_the_selected_draft;
    case "library-does-not-offer-empty-outline" library_does_not_offer_an_empty_outline_editor;
    case "graph-picker-prioritizes-downloaded-and-recent" graph_picker_prioritizes_downloaded_and_recent_graphs;
    case "ui-session-relaunch-opens-home-and-preserves-capture" ui_session_relaunch_opens_home_and_preserves_capture;
    case "ui-session-preserves-independently-restored-composer-draft"
      ui_session_preserves_independently_restored_composer_draft;
    case "quick-actions-open-from-existing-navigation" quick_actions_open_from_existing_navigation;
  ]
