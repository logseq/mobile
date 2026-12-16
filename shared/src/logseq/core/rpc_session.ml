module Json = Yojson.Basic
module Types = Session_types
module So = Session_outliner
module Pump = Pending_pump
module Rpc = Rpc
module Model = Cache_model
module Ops = Pending_ops
module Outliner = Outliner_state
module Effects = Outliner_effects

let default_options = Types.default_options
let create_session = Types.create_session
let state = Types.state
let host = Types.host
let now_ms = Types.now_ms
let debug = Types.debug
let fresh_squuid = Types.fresh_squuid
let projection_server_t = Types.projection_server_t
let submission_server_t = Types.submission_server_t
let record_accepted_server_t = Types.record_accepted_server_t
let transport_operation_block = Types.transport_operation_block
let empty_sidebar = Types.empty_sidebar
let sidebar_pages = So.sidebar_pages
let outliner_context_with_blocks = So.outliner_context_with_blocks
let base_outliner_context_live = So.base_outliner_context_live
let page_overlay = So.page_overlay
let scope_selected_page = So.scope_selected_page
let base_outliner_context_with_blocks = So.base_outliner_context_with_blocks
let base_outliner_context = So.base_outliner_context
let page_outliner_context = So.page_outliner_context
let node_route_context = So.node_route_context
let active_node_route = So.active_node_route
let node_route_related_blocks = So.node_route_related_blocks
let node_route_linked_reference_blocks =
  So.node_route_linked_reference_blocks
let page_for_visible_block = So.page_for_visible_block
let projected_node_destination = So.projected_node_destination
let with_extra_blocks = So.with_extra_blocks
let outliner_context = So.outliner_context
let project_outliner_operations = So.project_outliner_operations
let selected_graph = So.selected_graph
let selected_graph_is_local_only = So.selected_graph_is_local_only
let selected_graph_is_encrypted = So.selected_graph_is_encrypted
let selected_graph_is_unlocked = So.selected_graph_is_unlocked
let selected_page_is_tag = So.selected_page_is_tag
let selected_page_is_property = So.selected_page_is_property
let snapshot_related_blocks = So.snapshot_related_blocks
let snapshot_linked_reference_blocks = So.snapshot_linked_reference_blocks
let has_pending_operations = So.has_pending_operations
let reset_outliner = So.reset_outliner
let clear_node_navigation = So.clear_node_navigation
let persist_active_node_state = So.persist_active_node_state
let initial_node_state = So.initial_node_state
let push_node_route = So.push_node_route
let pop_node_route = So.pop_node_route
let aggregate_return_context = So.aggregate_return_context
let refresh_reference_metadata = So.refresh_reference_metadata
let event_patch_plan = So.event_patch_plan
let pending_request_json = Pump.pending_request_json
let pending_block_unchanged = Pump.pending_block_unchanged
let mark_pending_failed = Pump.mark_pending_failed
let set_pending_active = Pump.set_pending_active
let encrypted_title = Pump.encrypted_title
let prepare_pending_create_request = Pump.prepare_pending_create_request
let prepare_pending_creation = Pump.prepare_pending_creation
let prepare_pending_block = Pump.prepare_pending_block
let prepare_pending_next = Pump.prepare_pending_next
let activate_semantic_request = Pump.activate_semantic_request
let enqueue_semantic = Pump.enqueue_semantic
let normalize_operation_titles = Pump.normalize_operation_titles
let capture_operations = Pump.capture_operations
let enqueue_capture = Pump.enqueue_capture
let restore_semantic_queue = Pump.restore_semantic_queue
let begin_pending_sync = Pump.begin_pending_sync
let finish_semantic_active = Pump.finish_semantic_active
let cleanup_pending_active = Pump.cleanup_pending_active
let finish_pending_block = Pump.finish_pending_block
let asset_datoms_operation session block status = Pump.asset_datoms_operation session block status
let reconcile_created_block = Pump.reconcile_created_block
let complete_pending_active = Pump.complete_pending_active
let accepted_transaction = Pump.accepted_transaction
let completion_error = Pump.completion_error
let parse_semantic_completion = Pump.parse_semantic_completion
let parse_transport_completion = Pump.parse_transport_completion
let complete_pending_sync = Pump.complete_pending_sync
let cancel_pending_sync = Pump.cancel_pending_sync

let node_icon session uuid =
  Option.bind (host session).Types.graph_node_icon (fun resolve -> resolve uuid)

let query_db session =
  match (host session).Types.graph_db with
  | Some load -> load ()
  | None -> Some (state session).model.db

let journal_title_format_json session =
  match query_db session with
  | Some db -> `String (Journal.format db)
  | None -> `Null

let active_graph_db session graph_id =
  match (host session).Types.model_for_graph with
  | Some _ when (state session).active_graph_id <> Some graph_id -> None
  | _ -> query_db session

let outliner_is_task session =
  let db = lazy (query_db session) in
  fun uuid -> match Lazy.force db with
    | Some db ->
      Option.exists (fun eid -> Graph_read.entity_is_instance_of db eid "logseq.class/Task")
        (Datascript.entid db "block/uuid" (Datascript.Uuid uuid))
    | None -> false

let collaboration_identity session =
  Option.bind (state session).config (fun config ->
    Option.map (fun (actor : Created_by.identity) -> config.Api.graph_id, actor.uuid)
      (Created_by.of_token config.Api.token))

let tasks_visible session =
  Option.exists (fun show -> show ()) (host session).Types.show_journal_tasks

let journal_tasks_projection ?(force = false) session =
  match (state session).config with
  | Some {graph_id; _} when graph_id <> "" ->
    Option.map (fun db ->
      let actor = Option.map snd (collaboration_identity session) in
      let lookback = Option.map (fun read -> read ()) (host session).Types.task_lookback in
      let request = Option.fold ~none:Journal_task_dates.All_hidden ~some:(fun read -> read ())
        (host session).Types.all_tasks_request in
      let include_all = match request with Journal_task_dates.All_hidden -> false | All_visible _ -> true in
      let projection = Journal_task_dates.read_projection ?actor ?lookback ~include_all
        session.Types.journal_tasks ~graph:graph_id ~now:(now_ms ()) ~force db in
      request, projection) (active_graph_db session graph_id)
  | _ -> None

let journal_tasks_json session =
  match journal_tasks_projection session with
  | Some (request, projection) -> Journal_task_dates.projection_payload request projection
  | None -> `Null

let current_summary db (summary : Model.entity_summary) =
  Option.value ~default:summary (Option.bind db (fun db ->
    Option.bind (Datascript.entid db "block/uuid" (Datascript.Uuid summary.uuid))
      (Graph_read.entity_summary (fun value -> Ok value) db)))

let journal_day_json db uuid =
  let day = Option.bind db (fun db ->
    Option.bind (Datascript.entid db "block/uuid" (Datascript.Uuid uuid))
      (fun eid -> Graph_read.int_value (Graph_read.value db eid "block/journal-day"))) in
  Option.fold ~none:`Null ~some:(fun day -> `Int day) day

let with_journal_day db uuid = function
  | `Assoc fields as json ->
    (match journal_day_json db uuid with
     | `Null -> json
     | day -> `Assoc (("journalDay", day) :: fields))
  | json -> json

let summary_with_journal_day db (summary : Model.entity_summary) =
  with_journal_day db summary.uuid (Rpc.summary_json summary)

let summary_json session summary =
  let db = query_db session in
  summary_with_journal_day db (current_summary db summary)

let with_breadcrumb_journal_days db breadcrumbs fields =
  let breadcrumbs = Rpc.json_list (List.map (summary_with_journal_day db) breadcrumbs) in
  ("breadcrumbs", breadcrumbs) :: List.remove_assoc "breadcrumbs" fields

let search_hit_json db (hit : Search_index.indexed_search_hit) =
  let json = Rpc.search_hit_json ~summary_json:(summary_with_journal_day db) hit in
  if hit.is_page then with_journal_day db hit.uuid json else json

let result_block_encoder session db =
  let presentation = Node_presentation.decorate ?actor:(Option.map snd (collaboration_identity session)) db in
  let children = Hashtbl.create 32 in
  let encoded = Hashtbl.create 32 in
  let encode_tree block =
    let child_blocks (block : Model.block) = match Hashtbl.find_opt children block.uuid with
      | Some children -> children
      | None ->
        let blocks = Graph_read.children_for_block (fun text -> Ok text) db block
          |> List.sort Outliner.compare_blocks in
        Hashtbl.add children block.uuid blocks;
        blocks in
    let rec encode ancestors depth (block : Model.block) =
      if depth > 128 then invalid_arg "Result block nesting is too deep";
      let descendants = child_blocks block
        |> List.filter (fun (child : Model.block) -> not (Outliner.Sset.mem child.uuid ancestors)) in
      let ancestors = Outliner.Sset.add block.uuid ancestors in
      match presentation block.uuid (Rpc.block_json block) with
      | `Assoc fields -> `Assoc (("children", `List (List.map (encode ancestors (depth + 1)) descendants)) :: fields)
      | value -> value in
    encode Outliner.Sset.empty 0 block in
  fun (block : Model.block) ->
    match Hashtbl.find_opt encoded block.uuid with
    | Some value -> value
    | None ->
      let value = encode_tree block in
      Hashtbl.add encoded block.uuid value;
      value

let query_for session db uuid =
  let current_page = match active_node_route session with
    | Some route -> Some (current_summary (Some db) route.Types.page).title
    | None -> Option.map (fun (page : Model.entity_summary) -> (current_summary (Some db) page).title)
        (state session).selected_sidebar_page in
  let encode_tree = result_block_encoder session db in
  Query_block.render ?current_page db uuid
  |> Option.map (fun result ->
      try
        let views = Result_view.render_rows ~cache:session.result_view_cache ~include_values:false ~window:Result_view.initial_window db ~owner:uuid ~feature:"query-result" ~encode_block:encode_tree result.Query_block.rows in
        let preview = {result with Query_block.rows = List.of_seq (Seq.take 12 (List.to_seq result.rows))} in
        (match Query_block.to_yojson encode_tree preview, views with
         | `Assoc fields, `Assoc view_fields -> `Assoc (fields @ view_fields)
         | value, _ -> value)
      with error -> Query_block.to_yojson Rpc.block_json
        {result with Query_block.rows = []; error = Some (Printexc.to_string error)})

let object_views_for session owner is_tag is_property =
  if not is_tag && not is_property then `Null
  else match query_db session with
  | None -> `Null
  | Some db ->
    let feature = if is_tag then "class-objects" else "property-objects" in
    match Result_view.render ~cache:session.result_view_cache ~include_values:false ~window:Result_view.initial_window db ~owner ~feature ~encode_block:(result_block_encoder session db) with
    | Ok value -> value
    | Error message -> `Assoc ["ownerUuid", `String owner; "featureType", `String feature;
        "views", `List [`Assoc ["uuid", `String (owner ^ ":default"); "name", `String "All";
          "type", `String "list"; "rows", `List []; "columns", `List []; "error", `String message]]]

let query_expansion_key session uuid =
  Option.fold ~none:"" ~some:(fun (config : Api.api_config) -> config.graph_id) (state session).config
  ^ "/" ^ uuid

let query_projection session db uuid =
  if not (Query_block.is_query db uuid) then None
  else
    let definition = Result_view.query_definition_json db uuid in
    if Outliner.Sset.mem (query_expansion_key session uuid) (state session).expanded_queries then
      Option.map (function `Assoc fields -> `Assoc (["expanded", `Bool true; "definition", definition] @ fields)
        | value -> value) (query_for session db uuid)
    else Some (`Assoc ["kind", `String "deferred"; "ownerUuid", `String uuid;
      "featureType", `String "query-result"; "expanded", `Bool false; "definition", definition;
      "rows", `List []; "views", `List []; "error", `Null])

let with_queries session result =
  match query_db session with
  | None -> result
  | Some db ->
    let cache = Hashtbl.create 8 in
    let presentation = Node_presentation.decorate ?actor:(Option.map snd (collaboration_identity session)) db in
    let query uuid = match Hashtbl.find_opt cache uuid with
      | Some value -> value
      | None -> let value = query_projection session db uuid in
        Hashtbl.replace cache uuid value; value in
    let rec decorate = function
      | `List values -> `List (List.map decorate values)
      | `Assoc fields ->
        let fields = List.map (fun (key, value) ->
          key, if key = "query" || key = "journalTasks" then value else decorate value) fields in
        (match List.assoc_opt "uuid" fields, List.assoc_opt "pageId" fields,
           List.assoc_opt "isShell" fields with
         | Some (`String uuid), Some _, shell when shell <> Some (`Bool true) ->
           presentation uuid (match query uuid with
            | Some value -> `Assoc (("query", value) :: List.remove_assoc "query" fields)
            | None -> `Assoc fields)
         | _ -> `Assoc fields)
      | value -> value in
    decorate result

let local_asset_path session uuid checksum =
  match Model.read_block (state session).model uuid with
  | Some block when block.is_asset && block.asset_checksum = checksum ->
    Option.map (host session).resolve_asset_path block.local_path
  | _ -> None

let asset_cache_relative_path uuid asset_type =
  Filename.concat "Assets"
    (Api.url_encode uuid ^ "." ^ Api.url_encode (Api.normalize_asset_type asset_type))

let asset_cache_path session uuid asset_type =
  (host session).resolve_asset_path (asset_cache_relative_path uuid asset_type)

let with_local_assets session result =
  let rec decorate = function
    | `List values -> `List (List.map decorate values)
    | `Assoc fields ->
      let fields = List.map (fun (key, value) -> key, decorate value) fields in
      let checksum = match List.assoc_opt "assetChecksum" fields with
        | Some (`String value) -> Some value | _ -> None in
      (match List.assoc_opt "isAsset" fields, List.assoc_opt "uuid" fields,
         List.assoc_opt "localPath" fields with
       | Some (`Bool true), Some (`String uuid), None ->
         let imported = local_asset_path session uuid checksum in
         let path = match imported, List.assoc_opt "assetType" fields with
           | Some path, _ when Sys.file_exists path -> imported
           | _, Some (`String kind) when Api.is_image_asset_type kind ->
             let cached = (host session).locate_asset_path (asset_cache_relative_path uuid kind) in
             if Sys.file_exists cached then Some cached else imported
           | _ -> imported in
         (match path with
          | Some path -> `Assoc (("localPath", `String path) :: fields)
          | None -> `Assoc fields)
       | _ -> `Assoc fields)
    | value -> value in
  decorate result

let with_pdf_update session result =
  match !(session.Types.pdf_workspace), (state session).config with
  | Some (graph_id, asset_uuid, previous), Some config when graph_id = config.graph_id ->
    (match query_db session, result with
     | Some db, `Assoc fields ->
       session.pdf_workspace := Some (graph_id, asset_uuid, db);
       if Pdf_annotation.unchanged previous db ~asset_uuid then result else
         let pdf_fields = match Pdf_annotation.read db ~asset_uuid with
           | Ok (`Assoc fields) -> fields
           | Error message -> ["assetUuid", `String asset_uuid; "highlights", `List [];
               "error", `String message]
           | Ok _ -> assert false in
         `Assoc (("pdfWorkspace", `Assoc (("graphId", `String graph_id) :: pdf_fields))
           :: List.remove_assoc "pdfWorkspace" fields)
     | _ -> result)
  | Some _, _ -> session.pdf_workspace := None; result
  | _ -> result

let collaboration_json session =
  match collaboration_identity session, query_db session with
  | Some (graph_id, actor), Some db ->
    let inbox =
      if not (Option.fold ~none:true ~some:(fun visible -> visible ()) (host session).Types.show_notifications)
      then begin
        session.collaboration_inbox := None;
        []
      end else
        let items = match !(session.Types.collaboration_inbox) with
          | Some (previous, previous_actor, inbox) when previous == db && previous_actor = actor -> inbox
          | _ ->
            let since = Collaboration.inbox_cutoff Collaboration.inbox_max_months in
            let inbox = Collaboration.inbox db ~actor ~since ~preview:(Node_presentation.preview db) in
            session.collaboration_inbox := Some (db, actor, inbox);
            inbox in
        ["inbox", `List items] in
    let discussion = match !(session.discussion) with
      | Some (graph, target) when graph = graph_id ->
        (match Collaboration.discussion db ~actor ~target ~preview:(Node_presentation.preview db) with
         | Some (`Assoc fields) -> `Assoc (("target", `String target) :: fields)
         | Some _ | None -> `Assoc ["target", `String target; "error", `String "This discussion is unavailable"])
      | _ -> `Null in
    `Assoc (["graphId", `String graph_id; "account", `String actor; "discussion", discussion] @ inbox)
  | _ ->
    session.Types.collaboration_inbox := None;
    `Null

let with_collaboration session = function
  | `Assoc fields when List.mem_assoc "selectedGraphId" fields
                    || List.mem_assoc "isCollaborationPatch" fields
                    || List.assoc_opt "isPendingSyncProjection" fields = Some (`Bool true)
                    || List.assoc_opt "isPendingSyncPatch" fields = Some (`Bool true) ->
    `Assoc (("collaboration", collaboration_json session) :: fields)
  | result -> result

let success session result =
  Rpc.success (Rpc.with_node_icons (node_icon session)
    (with_local_assets session (with_collaboration session (with_queries session (with_pdf_update session result)))))

let take count values =
  let rec loop count result = function
    | _ when count <= 0 -> List.rev result
    | [] -> List.rev result
    | value :: rest -> loop (count - 1) (value :: result) rest
  in loop count [] values

let projection_blocks session blocks =
  match (host session).Types.outliner_projection_limit with
  | None -> blocks | Some limit -> take limit blocks

let window_serializer session serialize blocks =
  match (host session).Types.outliner_projection_limit with
  | None -> serialize
  | Some limit ->
    let content = Hashtbl.create limit in
    List.iter (fun (block : Model.block) -> Hashtbl.replace content block.uuid ()) (take limit blocks);
    fun (block : Model.block) ->
      if Hashtbl.mem content block.uuid then serialize block else Rpc.block_shell_json block

let route_breadcrumbs context (route : Types.node_route) =
  if not route.zoom_to_block then []
  else
    let by_uuid = Hashtbl.create (List.length context.Outliner.blocks) in
    List.iter (fun (block : Model.block) -> Hashtbl.replace by_uuid block.uuid block) context.Outliner.blocks;
    let seen = Hashtbl.create 8 in
    let rec walk uuid ancestors =
      if uuid = route.page.uuid then route.page :: ancestors
      else if Hashtbl.mem seen uuid then ancestors
      else begin
        Hashtbl.add seen uuid ();
        match Hashtbl.find_opt by_uuid uuid with
        | None -> route.page :: ancestors
        | Some block ->
          let ancestors = if uuid = route.uuid then ancestors else
            ({ Model.uuid = block.uuid; title = block.title } : Model.entity_summary) :: ancestors in
          match block.parent_id with
          | Some parent -> walk parent ancestors
          | None -> route.page :: ancestors
      end
    in walk route.uuid []

let node_properties_for session uuid =
  match query_db session with
  | None -> `Null
  | Some db -> (match Node_property.render ~defer_values:true db ~owner:uuid ~encode_block:(result_block_encoder session db) with
      | Ok value -> value | Error _ -> `Null)

let reference_blocks_json session current serialize blocks =
  let rows = So.reference_rows session current blocks in
  let db = query_db session in
  let serialize = window_serializer session serialize
    (List.map (fun (row : Outliner.outliner_row) -> row.block) rows) in
  Rpc.json_list (List.map (fun (row : Outliner.outliner_row) ->
    match serialize row.block with
    | `Assoc fields ->
      let fields = with_breadcrumb_journal_days db row.block.breadcrumbs fields in
      `Assoc (["depth", `Int row.depth;
        "hasChildren", `Bool row.has_children; "isCollapsed", `Bool row.is_collapsed] @ fields)
    | value -> value) rows)

let node_routes_json session serialize serialize_plain =
  let active = active_node_route session in
  let is_task = outliner_is_task session in
  let db = lazy (query_db session) in
  Rpc.json_list
    (List.map
       (fun (route : Types.node_route) ->
         let current =
           match active with
           | Some active when active.uuid = route.uuid ->
             (state session).outliner_state
           | _ -> route.state
         in
         let context = node_route_context session route in
         let ordered = List.map (fun (row : Outliner.outliner_row) -> row.block)
           (Outliner.visible_rows context current) in
         let serialize = window_serializer session serialize ordered in
         let related = node_route_related_blocks session route in
         let linked = node_route_linked_reference_blocks session route in
         let serialize_related = window_serializer session serialize_plain related in
         Rpc.json_object
           [
             ("uuid", `String route.uuid)
           ; ("journalDay", if route.uuid = route.page.uuid
               then journal_day_json (Lazy.force db) route.uuid else `Null)
           ; ("breadcrumbs", Rpc.json_list (List.map (summary_json session) (route_breadcrumbs context route)))
           ; ("scrollTarget", match route.scroll_target with Some uuid -> `String uuid | None -> `Null)
           ; ("isTag", `Bool route.is_tag)
           ; ("isProperty", `Bool route.is_property)
           ; ("resultViews", object_views_for session route.uuid route.is_tag route.is_property)
           ; ("nodeProperties", node_properties_for session route.uuid)
           ; ("page", summary_json session route.page)
           ; ( "blocks"
             , Rpc.json_list (List.map serialize (projection_blocks session
                  (if (host session).Types.outliner_projection_limit = None then context.Outliner.blocks else ordered)))
             )
           ; ( "relatedBlocks"
             , if route.is_tag then Rpc.json_list (List.map serialize_related related)
               else reference_blocks_json session current serialize_plain related )
           ; ( "linkedReferenceBlocks"
             , reference_blocks_json session current serialize_plain linked )
           ; ("outlinerState", Rpc.outliner_state_json ~is_task current)
           ; ( "outlinerRows"
             , Rpc.outliner_rows_json serialize context current )
           ; ( "outlinerAutocompleteCandidates"
             , Rpc.outliner_candidates_json context current )
           ])
       (state session).node_routes)

let empty_journals_json session =
  let pages = match (host session).Types.empty_journals with
    | Some read -> read () | None -> [] in
  `List (List.map (fun ((page : Model.entity_summary), day) ->
    `Assoc ["uuid", `String page.uuid; "title", `String page.title;
      "journalDay", `Int day]) pages)

let selected_graph_origin_json session =
  if selected_graph_is_local_only session then `String "local"
  else
    match selected_graph session with
    | Some graph -> `String (match graph.Api.origin with Api.Local -> "local" | Api.Remote -> "remote")
    | None -> `Null

let snapshot_with_agenda ?(graph_snapshot_recovery = false) ?(include_agenda = true) session context_blocks blocks =
  let s = state session in
  let h = host session in
  let sidebar = sidebar_pages session in
  let current =
    match s.node_base_state with
    | Some base -> base
    | None -> s.outliner_state
  in
  let context =
    base_outliner_context_with_blocks session (Some sidebar) context_blocks
  in
  let serialized = Hashtbl.create 256 in
  let serialize (block : Model.block) =
    match Hashtbl.find_opt serialized block.uuid with
    | Some value -> value
    | None ->
      let value = Rpc.visible_block_json block in
      Hashtbl.replace serialized block.uuid value;
      value
  in
  let serialized_plain = Hashtbl.create 256 in
  let serialize_plain (block : Model.block) =
    match Hashtbl.find_opt serialized_plain block.uuid with
    | Some value -> value
    | None ->
      let value = Rpc.block_json block in
      Hashtbl.replace serialized_plain block.uuid value;
      value
  in
  let ordered = List.map (fun (row : Outliner.outliner_row) -> row.block)
    (Outliner.visible_rows context current) in
  let base_serialize = window_serializer session serialize ordered in
  let related = snapshot_related_blocks session in
  let linked = snapshot_linked_reference_blocks session in
  let related_serialize = window_serializer session Rpc.block_json related in
  let config = s.config in
  let response =
    success session
      (Rpc.json_object
         [
           ("revision", `Int s.model.revision)
         ; ("pendingReferenceUuid", match So.pending_reference_uuid session with
             | Some uuid -> `String uuid | None -> `Null)
         ; ("blocks", Rpc.json_list (List.map base_serialize
             (if h.Types.outliner_projection_limit = None then blocks else projection_blocks session ordered)))
         ; ( "selectedBlock"
           , match Model.selected_block s.model with
             | Some block -> Rpc.block_json block
             | None -> `Null )
         ; ( "relatedBlocks"
           , if selected_page_is_tag session then Rpc.json_list (List.map related_serialize related)
             else reference_blocks_json session current Rpc.block_json related
           )
         ; ( "linkedReferenceBlocks"
           , reference_blocks_json session current Rpc.block_json linked )
         ; ("resultViews", (match s.selected_sidebar_page with
             | Some page -> object_views_for session page.uuid (selected_page_is_tag session) (selected_page_is_property session)
             | None -> `Null))
         ; ("selectedPageIsTag", `Bool (selected_page_is_tag session))
         ; ("nodeProperties", (match s.selected_sidebar_page with
             | Some page -> node_properties_for session page.uuid | None -> `Null))
         ; ( "selectedPageIsProperty"
           , `Bool (selected_page_is_property session) )
         ; ("searchQuery", `String s.search_query)
         ; ("searchHasMore", `Bool s.search_has_more)
         ; ( "searchResults"
           , Rpc.json_list (List.concat_map (List.map (search_hit_json (query_db session))) (List.rev s.search_result_pages))
           )
         ; ( "flashcards"
           , Rpc.json_list (List.map Rpc.flashcard_json s.flashcards) )
         ; ("flashcardDecks", Flashcard_decks.to_yojson
             (Flashcard_decks.for_graph (Option.map (fun c -> c.Api.graph_id) config) s.flashcard_decks))
         ; ("nodeRoutes", node_routes_json session serialize serialize_plain)
         ; ( "lastRefreshAt"
           , match s.model.last_refresh_at with
             | Some value -> `Int value
             | None -> `Null )
         ; ( "graphName"
           , match config with
             | Some config ->
               (match config.Api.graph_name with
                | Some name -> `String name
                | None -> `Null)
             | None -> `Null )
         ; ("journalTitleFormat", journal_title_format_json session)
         ; ( "selectedGraphId"
           , match config with
             | Some config ->
               if config.Api.graph_id = "" then `Null
               else `String config.graph_id
             | None -> `Null )
         ; ( "graphs"
           , Rpc.json_list (List.map Rpc.graph_json s.available_graphs) )
         ; ( "recoveryCheckedGraphIds"
           , Rpc.json_list (List.map (fun id -> `String id) s.local_recovery_skipped) )
         ; ( "favorites"
           , Rpc.json_list
               (List.map (summary_json session) sidebar.Graph_read.favorites) )
         ; ( "recentPages"
           , Rpc.json_list
               (List.map (summary_json session) sidebar.Graph_read.recent_pages)
           )
         ; ( "selectedPage"
           , match s.selected_sidebar_page with
             | Some page -> summary_json session page
             | None -> `Null )
         ; ("selectedPageJournalDay", match s.selected_sidebar_page with
             | Some page -> journal_day_json (query_db session) page.uuid
             | None -> `Null)
         ; ( "isGraphEncrypted"
           , `Bool (selected_graph_is_encrypted session) )
         ; ( "isGraphUnlocked"
           , `Bool (selected_graph_is_unlocked session) )
         ; ("selectedGraphOrigin", selected_graph_origin_json session)
         ; ( "appliedServerT"
           , match projection_server_t session with
             | Some value -> `Int value
             | None -> `Null )
         ; ("syncConnected", `Bool s.sync_connected)
         ; ("isGraphSnapshotRecovery", `Bool graph_snapshot_recovery)
         ; ("syncTransport", Sync_driver.to_yojson s.sync_transport)
         ; ( "taskPriorities"
           , Rpc.json_list (List.map Rpc.status_response_json
               (match query_db session with
                | Some db -> Graph_read.property_choices (fun text -> Ok text) db "logseq.property/priority"
                | None -> [])))
         ; ( "taskStatuses"
           , Rpc.json_list
               (List.map Rpc.status_response_json
                  (match (host session).Types.graph_db with
                   | Some load -> (match load () with
                       | Some db -> Graph_read.property_choices (fun text -> Ok text) db "logseq.property/status"
                       | None -> [])
                   | None -> Model.all_statuses s.model)) )
         ; ("pendingSyncError", match Pump.pending_sync_error session with Some message -> `String message | None -> `Null)
         ; ("pendingSyncRequest", pending_request_json session)
         ; ("outlinerState", Rpc.outliner_state_json ~is_task:(outliner_is_task session) current)
         ; ( "outlinerAutocompleteCandidates"
           , Rpc.outliner_candidates_json context current )
         ; ("outlinerRows", Rpc.outliner_rows_json base_serialize context current)
         ; ("outlinerCommandRevision", `Int s.outliner_revision)
         ; ( "outlinerCommands"
           , Rpc.json_list
               (List.map Rpc.outliner_command_json s.outliner_commands) )
         ; ( "hasPendingSemanticOperations"
           , `Bool (has_pending_operations session) )
         ; ("emptyJournals", empty_journals_json session)
         ; ("journalTasks", (if include_agenda &&
              Option.fold ~none:true ~some:(fun show -> show ()) h.Types.show_journal_tasks
            then journal_tasks_json session else `Null))
         ; ( "hasOlderJournals"
           , `Bool
               (match h.Types.has_older_journals with
                | Some read -> read ()
                | None -> false) )
         ; ("isOutlinerPatch", `Bool false)
         ])
  in
  if s.flashcards <> [] then
    debug
      ("flashcards snapshot encoded bytes="
       ^ string_of_int (String.length response));
  response

let snapshot ?graph_snapshot_recovery session context_blocks blocks =
  snapshot_with_agenda ?graph_snapshot_recovery session context_blocks blocks

let outliner_patch_result ?(include_agenda = false) session context blocks deleted splices =
  let s = state session in
  let blocks =
    if blocks = [] && splices = [] then blocks
    else match query_db session with
      | None -> blocks
      | Some db ->
        let dependent_rows = Hashtbl.create 8 in
        List.iter (fun uuid -> Hashtbl.replace dependent_rows uuid ()) (Query_block.owner_uuids db);
        Seq.iter (fun (datom : Datascript.datom) ->
          Option.iter (fun uuid -> Hashtbl.replace dependent_rows uuid ())
            (Graph_read.uuid_for_eid db datom.e))
          (Datascript.Db.datoms db Datascript.Aevt ~a:"block/link" ());
        if Hashtbl.length dependent_rows = 0 then blocks
        else begin
          let included = Hashtbl.create (List.length blocks) in
          List.iter (fun (block : Model.block) -> Hashtbl.replace included block.uuid ()) blocks;
          let refreshed = List.filter (fun (block : Model.block) ->
            Hashtbl.mem dependent_rows block.uuid && not (Hashtbl.mem included block.uuid)) context.Outliner.blocks in
          List.rev_append (List.rev blocks) refreshed
        end in
  let result = Rpc.outliner_patch_fields s.model.revision context s.outliner_state
    ?sync_error:(Pump.pending_sync_error session)
    ~is_task:(outliner_is_task session)
    s.outliner_revision s.outliner_commands
    (has_pending_operations session)
    blocks deleted splices in
  let agenda = if include_agenda then ["journalTasks", journal_tasks_json session] else [] in
  success session (`Assoc (("emptyJournals", empty_journals_json session) :: agenda @ result))

let outliner_patch ?include_agenda session context changed_ids =
  let changed =
    match changed_ids with
    | [] -> []
    | _ -> List.filter
        (fun block -> List.mem block.Model.uuid changed_ids)
        context.Outliner.blocks
  in
  outliner_patch_result ?include_agenda session context changed [] []

let structural_outliner_patch ?include_agenda anchored session before_context before_state
    after_context =
  let blocks, deleted, splices =
    Rpc.structural_outliner_delta anchored before_context before_state
      after_context (state session).outliner_state
  in
  outliner_patch_result ?include_agenda session after_context blocks deleted splices

let visible_snapshot ~graph_snapshot_recovery ?(include_agenda = true) session =
  let s = state session in
  let h = host session in
  let context_blocks =
    match (s.selected_sidebar_page, h.Types.graph_page_blocks) with
    | Some node, Some load ->
      let page, _ = So.sidebar_node_destination session node in
      (match load page.Model.uuid with
       | Some blocks -> blocks
       | None -> [])
    | _ ->
      (match h.graph_blocks with
       | Some load ->
         let blocks =
           match load () with Some blocks -> blocks | None -> []
         in
         let local = Model.all_blocks s.model in
         List.map
           (fun (block : Model.block) ->
             match
               List.find_opt
                 (fun (local : Model.block) -> local.uuid = block.uuid)
                 local
             with
             | Some local ->
               (match local.local_path with
                | Some _ ->
                  { block with Model.local_path = local.local_path }
                | None -> block)
             | None -> block)
           blocks
       | None -> Model.visible_blocks s.model)
  in
  if s.flashcards <> [] then
    debug
      ("flashcards visible blocks loaded count="
       ^ string_of_int (List.length context_blocks));
  let blocks =
    if
      h.graph_blocks <> None || s.selected_sidebar_page <> None
    then context_blocks
    else Model.visible_from s.model context_blocks
  in
  snapshot_with_agenda ~graph_snapshot_recovery ~include_agenda session context_blocks blocks

let snapshot_visible session = visible_snapshot ~graph_snapshot_recovery:false session

let sidebar_snapshot ?(graph_snapshot_recovery = false) session =
  session.Types.state :=
    { !(session.Types.state) with Types.sidebar_deferred = false };
  visible_snapshot ~graph_snapshot_recovery session

let graph_catalog_snapshot session =
  let s = state session in
  success session
    (Rpc.json_object
       [
         ( "graphName"
         , match s.config with
           | Some config ->
             (match config.Api.graph_name with
              | Some name -> `String name
              | None -> `Null)
           | None -> `Null )
       ; ("journalTitleFormat", journal_title_format_json session)
       ; ( "selectedGraphId"
         , match s.config with
           | Some config ->
             if config.Api.graph_id = "" then `Null
             else `String config.graph_id
           | None -> `Null )
       ; ( "graphs"
         , Rpc.json_list (List.map Rpc.graph_json s.available_graphs) )
       ; ( "recoveryCheckedGraphIds"
         , Rpc.json_list (List.map (fun id -> `String id) s.local_recovery_skipped) )
       ; ("isGraphEncrypted", `Bool (selected_graph_is_encrypted session))
       ; ("isGraphUnlocked", `Bool (selected_graph_is_unlocked session))
       ; ("selectedGraphOrigin", selected_graph_origin_json session)
       ; ("isGraphCatalogPatch", `Bool true)
       ])

let pending_sync_fields session =
       [
         ("revision", `Int (state session).model.revision)
       ; ("blocks", Rpc.json_list [])
       ; ("selectedBlock", `Null)
       ; ( "appliedServerT"
         , match projection_server_t session with
           | Some value -> `Int value
           | None -> `Null )
       ; ("pendingSyncError", match Pump.pending_sync_error session with Some message -> `String message | None -> `Null)
       ; ("pendingSyncRequest", pending_request_json session)
       ; ( "hasPendingSemanticOperations"
         , `Bool (has_pending_operations session) )
       ; ("isPendingSyncPatch", `Bool true)
       ]

let pending_sync_patch session = success session (Rpc.json_object (pending_sync_fields session))

let reconcile_authoritative_blocks session =
  match (Model.unsynced_blocks (state session).model,
         (host session).Types.authoritative_graph_blocks) with
  | [], _ | _, None -> ()
  | pending, Some load ->
    (match load (List.map (fun (block : Model.block) -> block.uuid) pending) with
     | Some blocks ->
       Rpc.reconcile_authoritative_blocks (state session).model blocks
     | None -> ())

let discover_graphs session (config : Api.api_config) =
  debug "graph discovery started";
  match (host session).send (Api.graphs_request config) with
  | Error message -> Error message
  | Ok response ->
    if response.status < 200 || response.status >= 300 then begin
      debug
        (Printf.sprintf "graph discovery failed status=%d body=%S"
           response.status response.body);
      Error
        ("Logseq graphs API returned HTTP " ^ string_of_int response.status)
    end
    else
      (try
         let remote = Api.graphs_from_graphs_body response.body in
         session.Types.state :=
           {
             !(session.state) with
             available_graphs =
               Api.merge_graph_catalogs ~local:(state session).local_graphs ~remote;
           };
         (match (host session).save_graph_catalog with
          | Some save -> save response.body
          | None -> ());
         Ok ()
       with error ->
         Error
           ("Could not parse Logseq graphs response: "
            ^ Printexc.to_string error))

let resolve_graph (config : Api.api_config) =
  if not (String_kit.is_blank config.graph_id) then begin
    debug ("graph discovery skipped graph=" ^ config.graph_id);
    Ok config
  end
  else Error "Select a Logseq graph before syncing"

let outliner_action_context session context message =
  let current = (state session).outliner_state in
  let targets = Outliner.interaction_targets current |> Outliner.Sset.elements in
  let targets = match message with
    | Outliner.Tap_block uuid | Tap_block_at (uuid, _) | Keyboard_edit (uuid, _) | Long_press_block uuid
    | Toggle_block_selection uuid | Block_toolbar (uuid, _) | Toggle_collapsed uuid | Zoom_in uuid -> uuid :: targets
    | Drop_blocks value -> value.target_uuid :: targets
    | Set_task_status value -> value.status_uuid :: targets
    | Set_task_priority value -> value.priority_uuid :: targets
    | _ -> targets in
  let needs_siblings = match message with
    | Outliner.Toolbar (Indent | Outdent | Move_up | Move_down)
    | Block_toolbar (_, (Indent | Outdent | Move_up | Move_down))
    | Drop_blocks _ -> true
    | _ -> false in
  let complete_journals =
    match needs_siblings, (host session).Types.graph_page_blocks with
    | true, Some load when (state session).selected_sidebar_page = None
                           && active_node_route session = None ->
      (* The Journal startup window can end in the middle of a sibling list.
         Read the affected pages before computing fractional order keys. *)
      targets
      |> List.filter_map (fun uuid ->
           match Outliner.find_block context uuid with
           | Some block when block.journal <> None -> Some block.page_id
           | _ -> None)
      |> List.sort_uniq String.compare
      |> List.concat_map (fun page -> Option.value ~default:[] (load page))
    | _ -> [] in
  let enriched = match complete_journals with
    | [] -> context
    | blocks -> So.with_extra_blocks context blocks in
  let missing = List.filter (fun uuid -> Outliner.find_block context uuid = None) targets in
  let reference_target = List.exists (fun (block : Model.block) -> List.mem block.uuid targets)
    (snapshot_related_blocks session @ snapshot_linked_reference_blocks session) in
  let metadata = reference_target
    || List.length enriched.Outliner.blocks <> List.length context.Outliner.blocks
    || List.exists (fun uuid ->
    not (List.exists (fun (block : Model.block) -> block.uuid = uuid) context.Outliner.blocks)
    && Outliner.find_block context uuid <> None) targets in
  match missing, query_db session with
  | [], _ | _, None -> enriched, metadata
  | _, Some db ->
    let pages = Hashtbl.create 4 in
    let extra = List.fold_left (fun blocks uuid ->
      match Graph_read.node_destination (fun text -> Ok text) db uuid with
      | Some (page, _) when not (Hashtbl.mem pages page.Model.uuid) ->
        Hashtbl.add pages page.uuid ();
        let loaded = Graph_read.blocks_for_page (fun text -> Ok text) db page.uuid in
        let loaded = match Datascript.entid db "block/uuid" (Datascript.Uuid page.uuid) with
          | Some eid -> (match Graph_read.page_block (fun text -> Ok text) db eid with
              | Some block -> block :: loaded | None -> loaded)
          | None -> loaded in
        List.rev_append loaded blocks
      | _ -> blocks) [] missing in
    So.with_extra_blocks enriched extra, metadata || extra <> []

let search_result_page_size = 20

let search_page session ?journal_day ~offset ~limit query =
  let h = host session in
  let journal_day =
    let formatted_day = Option.bind (query_db session) (fun db ->
      Dev_query.Date_time_util.journal_title_to_int ~formatters:[Journal.format db] (String.trim query)) in
    match formatted_day with Some _ -> formatted_day | None -> journal_day in
  match h.Types.graph_search_page with
  | Some search -> search ?journal_day ~offset ~limit query
  | None ->
    let all = match h.Types.graph_search with Some search -> search query | None -> [] in
    let journal = Option.bind journal_day (fun day ->
      Option.bind (query_db session) (fun db -> Search_index.journal_search_hit db day)) in
    let all = match journal with None -> all | Some journal ->
      journal :: List.filter (fun (hit : Search_index.indexed_search_hit) -> hit.uuid <> journal.uuid) all in
    let rec slice skip remaining acc = function
      | [] -> List.rev acc, false
      | _ when remaining = 0 && skip = 0 -> List.rev acc, true
      | _ :: rest when skip > 0 -> slice (skip - 1) remaining acc rest
      | hit :: rest -> slice 0 (remaining - 1) (hit :: acc) rest in
    slice offset limit [] all

let rec changes_title = function
  | Ops.Save_title _ -> true
  | Ops.Atomic intents -> List.exists changes_title intents
  | _ -> false

let refresh_retained_search session =
  let current = state session in
  if current.search_result_pages <> [] && not (String_kit.is_blank current.search_query) then (
    let target_count = max search_result_page_size current.search_result_count in
    let rec refresh pages offset =
      let limit = min Search_index.max_page_size (target_count - offset) in
      let found, has_more = search_page session ?journal_day:current.search_journal_day
        ~offset ~limit current.search_query in
      let count = offset + List.length found in
      let pages = found :: pages in
      if has_more && count > offset && count < target_count then refresh pages count
      else pages, count, has_more in
    let search_result_pages, search_result_count, search_has_more = refresh [] 0 in
    session.Types.state := {current with search_result_pages; search_result_count; search_has_more})

let dispatch_outliner_event session payload =
  match Rpc.outliner_message payload with
  | Error message -> Rpc.failure "invalid_outliner_event" message
  | Ok message ->
    if
      not
        (Rpc.outliner_structure_source_matches
           (state session).outliner_state payload)
    then outliner_patch session (outliner_context session) []
    else begin
      let display_context, aggregate =
        match aggregate_return_context session payload message with
        | Some (context, uuid) -> (context, Some uuid)
        | None -> (outliner_context session, None)
      in
      let context, external_results = outliner_action_context session display_context message in
      let previous = (state session).outliner_state in
      let reference_toggle = match message with
        | Outliner.Toggle_collapsed uuid when (try
            Yojson.Basic.Util.member "reference" (Json.from_string payload) = `Bool true with _ -> false) ->
          let blocks = match active_node_route session with
            | Some route -> node_route_related_blocks session route @ node_route_linked_reference_blocks session route
            | None -> snapshot_related_blocks session @ snapshot_linked_reference_blocks session in
          let collapsed = match Yojson.Basic.Util.member "collapsed" (Json.from_string payload) with
            | `Bool collapsed -> collapsed
            | _ -> Option.fold ~none:false ~some:(fun (row : Outliner.outliner_row) -> not row.is_collapsed)
                (List.find_opt (fun (row : Outliner.outliner_row) -> row.block.uuid = uuid)
                  (So.reference_rows session previous blocks)) in
          (* A repeated tap can arrive while deferred references reload. Its
             explicit desired state stays idempotent and cannot affect the page. *)
          Some (uuid, collapsed)
        | _ -> None in
      let command_state = match reference_toggle with
        | Some (uuid, collapsed) -> {previous with Outliner.collapsed =
            (if collapsed then Outliner.Sset.remove else Outliner.Sset.add) uuid previous.collapsed}
        | None -> previous in
      let next_state, commands =
        Outliner.update context command_state message
      in
      let next_state = if reference_toggle = None then next_state
        else {next_state with Outliner.collapsed = previous.collapsed} in
      let base_t =
        match projection_server_t session with
        | Some t -> t
        | None -> -1
      in
      match
        Effects.interpret base_t now_ms fresh_squuid context commands
      with
      | Error error -> Rpc.failure "outliner_command_failed" error
      | Ok interpreted ->
        let operations =
          List.concat_map
            (fun operation -> normalize_operation_titles session operation)
            interpreted.Effects.operations
        in
        let enqueue_result =
          if operations = [] then Ok ()
          else if (state session).config = None then
            Error "Select a graph before editing"
          else if base_t = -1 then
            Error "A current server cursor is required"
          else
            List.fold_left
              (fun result operation ->
                let ( let* ) = Result.bind in
                let* () = result in
                enqueue_semantic session operation)
              (Ok ()) operations
        in
        (match enqueue_result with
         | Error error -> Rpc.failure "outliner_effect_failed" error
         | Ok () ->
           if List.exists (fun (operation : Ops.pending_operation) -> changes_title operation.intent) operations then
             refresh_retained_search session;
           let page_scoped =
             aggregate <> None
             || (operations <> []
                 && (state session).selected_sidebar_page <> None)
           in
           let projected =
             if operations = [] then context
             else project_outliner_operations context operations
           in
           let projected = match operations, query_db session with
             | _ :: _, Some db ->
               let changed = Hashtbl.create 8 in
               List.iter (fun (op : Ops.pending_operation) ->
                 List.iter (fun uuid -> Hashtbl.replace changed uuid ())
                   (Ops.affected_uuids db op.intent)) operations;
               {projected with Outliner.db = Some db;
                 blocks = List.map (fun (block : Model.block) ->
                   if not (Hashtbl.mem changed block.uuid) then block else
                   match Datascript.entid db "block/uuid" (Datascript.Uuid block.uuid) with
                   | Some id -> (match Graph_read.value db id "block/title" with
                       | Some (Datascript.String title) -> {block with title} | _ -> block)
                   | None -> block) projected.blocks}
             | _ -> projected in
           let projected =
             refresh_reference_metadata session aggregate projected
               operations
           in
           let template_copies = match operations, query_db session with
             | _ :: _, Some db -> So.unseen_template_copies db projected operations
             | _ -> [] in
           let projected = if template_copies = [] then projected
             else {projected with Outliner.blocks = projected.Outliner.blocks @ template_copies} in
           let next_state =
             List.fold_left
               (fun current (operation : Ops.pending_operation) ->
                 fst
                   (Outliner.update projected current
                      (Outliner.Operation_staged operation.intent)))
               next_state operations
           in
           let next_state = match message with
             | Outliner.Paste_content _ ->
               List.fold_left (fun current -> function
                 | Effects.Focus_block uuid ->
                   (match Outliner.find_block projected uuid with
                    | Some block -> fst (Outliner.staged_editing projected current uuid block.title false)
                    | None -> current)
                 | _ -> current) next_state interpreted.platform
             | _ -> next_state in
           session.Types.state :=
             {
               !(session.state) with
               outliner_state = next_state;
               outliner_optimistic_blocks = Some
                 (if not external_results then projected.Outliner.blocks
                  else
                    let pages = Hashtbl.create 4 in
                    List.iter (fun (block : Model.block) -> Hashtbl.replace pages block.page_id ())
                      display_context.Outliner.blocks;
                    List.filter (fun (block : Model.block) -> Hashtbl.mem pages block.page_id)
                      projected.blocks);
               outliner_commands = interpreted.platform;
               outliner_revision =
                 (state session).outliner_revision + 1;
             };
           (match reference_toggle, message with
            | Some (uuid, collapsed), _ -> So.set_reference_collapsed session uuid collapsed
            | None, Outliner.Toggle_collapsed _ -> So.persist_collapsed_nodes session
            | _ -> ());
           let tasks_visible = tasks_visible session in
           let include_agenda = tasks_visible && operations <> [] in
           let editor_snapshot () =
             visible_snapshot ~graph_snapshot_recovery:false ~include_agenda session in
           if reference_toggle <> None || (state session).node_routes <> [] then
             editor_snapshot ()
           else
             (match if template_copies <> [] then So.Structural_diff
                    else event_patch_plan ?db:context.Outliner.db message operations with
              | So.Patch_blocks _ when external_results && tasks_visible ->
                (* Tasks renders its own rows from the agenda. The editor state
                   can travel on its own while a draft is being composed. *)
                outliner_patch ~include_agenda session projected []
              | _ when external_results -> editor_snapshot ()
              | So.Patch_blocks changed ->
                outliner_patch ~include_agenda session projected changed
              | So.Structural_diff ->
                if aggregate <> None && not page_scoped then
                  editor_snapshot ()
                else
                  structural_outliner_patch ~include_agenda page_scoped session context
                    previous projected))
    end

let set_sidebar_page session (page : Model.entity_summary) ~zoom =
  session.Types.state := { (state session) with selected_sidebar_page = Some page };
  session.state := { (state session) with related_blocks =
    (if selected_page_is_tag session then [] else So.references_for_node session page.uuid) };
  reset_outliner session;
  if zoom then begin
    let outliner_state, _ = Outliner.update (base_outliner_context_live session)
      (state session).outliner_state (Outliner.Zoom_in page.uuid) in
    session.state := { (state session) with outliner_state }
  end

let describe_node_route session ~uuid ~page ~scroll_target ~zoom_to_block =
  let h = host session in
  let is_tag = Option.exists (fun check -> check uuid) h.Types.graph_node_is_tag in
  let is_property = Option.exists (fun check -> check uuid) h.Types.graph_node_is_property in
  let related_blocks =
    if not is_tag then So.references_for_node session uuid
    else if So.uses_paged_tag_objects session then []
    else Option.value ~default:[] (Option.bind h.graph_tag_objects (fun load -> load uuid)) in
  { Types.uuid; is_tag; is_property; page; scroll_target; zoom_to_block;
    related_blocks; state = Outliner.empty }

let restore_snapshot_navigation session (previous : Types.session_state) =
  match (host session).Types.graph_node_destination with
  | None -> ()
  | Some resolve ->
    Option.iter (fun (selected : Model.entity_summary) ->
      Option.iter (fun (page, zoom) ->
        set_sidebar_page session (if zoom then selected else page) ~zoom)
        (resolve selected.uuid)) previous.selected_sidebar_page;
    List.iter (fun (route : Types.node_route) ->
      Option.iter (fun ((page : Model.entity_summary), zoom_to_block) ->
        let scroll_target = Option.bind route.scroll_target (fun uuid ->
          match resolve uuid with
          | Some (target, true) when target.uuid = page.uuid -> Some uuid
          | _ -> None) in
        push_node_route session (describe_node_route session ~uuid:route.uuid ~page
          ~scroll_target ~zoom_to_block)) (resolve route.uuid)) previous.node_routes

let switch_graph_model ?(preserve_navigation = false) session payload =
  match (host session).Types.model_for_graph with
  | Some load ->
    (try
       match Json.from_string payload with
       | `Assoc fields ->
         (match
            List.assoc_opt "graphId" (Rpc.fields_of fields)
          with
          | Some (`String uuid) ->
            if uuid = "" then
              Error "graph storage payload requires graphId"
            else begin
              let previous = state session in
              session.Types.state :=
                {
                  previous with
                  model = load uuid;
                  active_graph_id = Some uuid;
                  accepted_server_t = None;
                  pending_sync = None;
                  semantic_queue = [];
                  semantic_active = None;
                  flashcards = [];
                };
              clear_node_navigation session;
              session.state :=
                { !(session.state) with selected_sidebar_page = None; related_blocks = [] };
              reset_outliner session;
              if preserve_navigation && previous.active_graph_id = Some uuid then
                restore_snapshot_navigation session previous;
              Ok ()
            end
          | _ -> Error "graph storage payload requires graphId")
       | _ -> Error "graph storage payload must be an object"
     with error -> Error (Printexc.to_string error))
  | None -> Ok ()

let with_object action payload missing handle =
  match payload with
  | Some payload ->
    (match
       try Ok (Json.from_string payload)
       with _ -> Error (action ^ " payload must be valid JSON")
     with
     | Error message -> Rpc.failure "invalid_json" message
     | Ok input ->
       (match input with
        | `Assoc fields -> handle input (Rpc.fields_of fields)
        | _ ->
          Rpc.failure "invalid_params"
            (action ^ " payload must be an object")))
  | None -> Rpc.failure "invalid_params" missing

let stage_result_with ~after_stage session operation_id base_t intent =
  match
    enqueue_semantic session
      {
        Ops.operation_id;
        base_t;
        state = Ops.Queued;
        intent;
      }
  with
  | Ok () ->
    if changes_title intent then refresh_retained_search session;
    after_stage ();
    snapshot_visible session
  | Error message -> Rpc.failure "stage_operation_failed" message

let stage_result = stage_result_with ~after_stage:(fun () -> ())

let editing_cursor session =
  match projection_server_t session with
  | None ->
    Error ("stale_server_cursor", "A current server cursor is required")
  | Some cursor ->
    if (state session).config = None then
      Error ("graph_not_configured", "Select a graph before editing")
    else Ok cursor

let checked_edit session operation_id expected verb missing build =
  match expected with
  | None -> Rpc.failure "invalid_params" missing
  | Some _ ->
    if (state session).config = None then
      Rpc.failure "graph_not_configured"
        ("Select a graph before "
         ^
         match verb with
         | "split" -> "splitting"
         | "merge" -> "merging"
         | "move" -> "moving"
         | _ -> "deleting")
    else
      (match projection_server_t session with
       | Some cursor ->
         if expected <> Some cursor then
           Rpc.failure "stale_server_cursor"
             ("The graph changed before " ^ verb)
         else
           (match build () with
            | Error message -> Rpc.failure "invalid_params" message
            | Ok intent ->
              stage_result session operation_id cursor intent)
       | None ->
         Rpc.failure "stale_server_cursor"
           "A current server cursor is required")

let configure session _input fields =
  let field name =
    match List.assoc_opt name fields with
    | Some (`String value) -> Some value
    | _ -> None
  in
  match (field "baseUrl", field "token") with
  | Some base_url, Some token ->
    Option.iter (fun configure -> configure token) session.Types.host.configure_identity;
    let uuid =
      match field "graphId" with Some id -> id | None -> ""
    in
    let name =
      match field "graphName" with
      | Some name when not (String_kit.is_blank name) ->
        Some (String.trim name)
      | _ ->
        (match
           List.find_opt
             (fun (graph : Api.api_graph) -> graph.id = uuid)
             (state session).available_graphs
         with
         | Some graph -> Some graph.name
         | None -> None)
    in
    let config =
      {
        Api.base_url;
        graph_id = uuid;
        graph_name = name;
        token;
      }
    in
    let changed = match (state session).config with
      | Some previous -> previous.Api.graph_id <> config.graph_id || previous.base_url <> config.base_url
      | None -> false in
    let authentication_changed = match (state session).config with
      | Some previous -> previous.Api.token <> config.token
      | None -> false in
    if authentication_changed || Option.exists (fun (previous : Api.api_config) ->
      previous.base_url <> config.base_url) (state session).config then
      Journal_task_dates.clear_cache session.journal_tasks;
    if changed || authentication_changed then cancel_pending_sync session;
    if changed then
      session.state := { !(session.state) with semantic_queue = [] };
    session.Types.state :=
      {
        !(session.state) with
        accepted_server_t = None;
        config = Some config;
        sync_connected =
          (match (state session).config with
           | Some previous when previous.Api.graph_id = config.graph_id
               && previous.base_url = config.base_url && not authentication_changed -> (state session).sync_connected
           | _ -> false);
        sync_transport =
          (match (state session).config with
           | Some previous when previous.Api.graph_id = config.graph_id
               && previous.base_url = config.base_url && not authentication_changed -> (state session).sync_transport
           | _ -> Sync_driver.invalidate (state session).sync_transport);
      };
    So.restore_collapsed_nodes session;
    if
      List.exists
        (fun (graph : Api.api_graph) -> graph.id = uuid && graph.e2ee)
        (state session).available_graphs
    then
      (match (host session).load_cached_graph_key with
       | Some load -> ignore (load config)
       | None -> ());
    snapshot_visible session
  | _ ->
    Rpc.failure "invalid_params"
      "configure requires baseUrl and token strings"

let select_graph session payload =
  match ((state session).config, payload) with
  | Some config, Some uuid ->
    (match
       List.find_opt
         (fun (graph : Api.api_graph) -> graph.id = uuid)
         (state session).available_graphs
     with
     | Some graph ->
       if not graph.Api.ready then
         Rpc.failure "graph_not_ready"
           "The selected graph is not ready for sync"
       else begin
         let config =
           {
             config with
             Api.graph_id = graph.id;
             graph_name = Some graph.name;
           }
         in
         if (state session).config <> Some config then begin
           cancel_pending_sync session;
           session.state := { !(session.state) with semantic_queue = [];
             sync_transport = Sync_driver.invalidate (state session).sync_transport; sync_connected = false }
         end;
         clear_node_navigation session;
         session.Types.state :=
           {
             !(session.state) with
             selected_sidebar_page = None;
             accepted_server_t = None;
             config = Some config;
           };
         reset_outliner session;
         if graph.e2ee then
           (match (host session).load_cached_graph_key with
            | Some load -> ignore (load config)
            | None -> ());
         snapshot_visible session
       end
     | None ->
       Rpc.failure "unknown_graph" "The selected graph is not available")
  | _ -> Rpc.failure "invalid_params" "selectGraph requires a graph id"

(* Fetch only text in projection order. Hydrating every row would also parse
   markup and load media metadata for blocks well outside the viewport. *)
let document_titles session payload =
  try match Yojson.Basic.from_string (Option.value ~default:"[]" payload) with
  | `List (`Int request :: ids) ->
    let context = outliner_context session in
    let by_id = Hashtbl.create (List.length ids) in
    List.iter (fun (block : Model.block) -> Hashtbl.replace by_id block.uuid block) context.blocks;
    let editing = (state session).outliner_state.editing in
    let titles = List.filter_map (function
      | `String id -> Option.map (fun block ->
          let title = match editing with
            | Some draft when draft.uuid = id -> draft.title
            | _ -> Outliner.display_block_title context block in
          `List [`String id; `String title]) (Hashtbl.find_opt by_id id)
      | _ -> None) ids in
    success session (Rpc.json_object ["isOutlinerContentPatch", `Bool true;
      "selectedGraphId", (match (state session).config with Some config -> `String config.Api.graph_id | None -> `Null);
      "documentRequest", `Int request; "documentTitles", `String (Yojson.Basic.to_string (`List titles))])
  | _ -> Rpc.failure "invalid_params" "Expected request and document IDs"
  with Yojson.Json_error message -> Rpc.failure "invalid_params" message

let hydrate_outliner_rows session payload =
  try
    let ids = match Yojson.Basic.from_string (Option.value ~default:"[]" payload) with
      | `List values -> List.filter_map (function `String value -> Some value | _ -> None) values
      | _ -> [] in
    if List.length ids > 32 then Rpc.failure "invalid_params" "At most 32 rows may be hydrated"
    else
      let wanted = Hashtbl.create 32 and found = Hashtbl.create 32 in
      List.iter (fun id -> Hashtbl.replace wanted id ()) ids;
      let collect blocks = List.iter (fun (block : Model.block) ->
        if Hashtbl.mem wanted block.uuid && not (Hashtbl.mem found block.uuid)
        then Hashtbl.add found block.uuid block) blocks in
      (* Reference projections carry ancestry that ordinary outline rows omit. *)
      collect (snapshot_related_blocks session);
      collect (snapshot_linked_reference_blocks session);
      List.iter (fun route ->
        if Hashtbl.length found < Hashtbl.length wanted then collect (node_route_related_blocks session route);
        if Hashtbl.length found < Hashtbl.length wanted then collect (node_route_linked_reference_blocks session route)) (state session).node_routes;
      if Hashtbl.length found < Hashtbl.length wanted then collect (outliner_context session).Outliner.blocks;
      if Hashtbl.length found < Hashtbl.length wanted then collect (base_outliner_context session).Outliner.blocks;
      List.iter (fun route ->
        if Hashtbl.length found < Hashtbl.length wanted then collect (node_route_context session route).Outliner.blocks) (state session).node_routes;
      let db = query_db session in
      let hydrate (block : Model.block) = match Rpc.visible_block_json block with
        | `Assoc fields when block.breadcrumbs <> [] ->
          `Assoc (with_breadcrumb_journal_days db block.breadcrumbs fields)
        | json -> json in
      success session (Rpc.json_object ["isOutlinerContentPatch", `Bool true;
        "selectedGraphId", (match (state session).config with Some config -> `String config.Api.graph_id | None -> `Null);
        "hydratedBlocks", Rpc.json_list (List.filter_map (fun id ->
          Option.map hydrate (Hashtbl.find_opt found id)) ids)])
  with Yojson.Json_error message -> Rpc.failure "invalid_params" message

let cached_image_gallery session uuid =
  let blocks = (outliner_context session).Outliner.blocks in
  match (List.find_opt (fun (block : Model.block) -> block.uuid = uuid) blocks,
         (state session).config) with
  | Some selected, Some config ->
    let images = List.filter_map (fun (block : Model.block) ->
      let kind = Api.normalize_asset_type (Option.value ~default:"" block.asset_type) in
      if not block.is_asset || block.parent_id <> selected.parent_id
         || not (List.mem kind ["png"; "jpg"; "jpeg"; "gif"; "webp"; "heic"]) then None
      else
        let cached = asset_cache_path session block.uuid kind in
        let local_path = match block.local_path with
          | Some _ as path -> path
          | None -> Option.bind (Model.read_block (state session).model block.uuid)
              (fun (local : Model.block) -> local.local_path) in
        let local = Option.map (host session).resolve_asset_path local_path in
        let path = match local with Some path when Sys.file_exists path -> path | _ -> cached in
        if Sys.file_exists path then Some (block, path) else None) blocks
      |> List.sort (fun (a, _) (b, _) -> compare (a.Model.order, a.uuid) (b.Model.order, b.uuid)) in
    let index = ref (-1) in
    let paths = List.mapi (fun position (block, path) ->
      if block.Model.uuid = uuid then index := position;
      `String path) images in
    if !index < 0 then Rpc.failure "asset_unavailable" "The image is not cached"
    else success session (Rpc.json_object ["paths", Rpc.json_list paths; "selectedIndex", `Int !index])
  | _ -> Rpc.failure "asset_unavailable" "The image is not in the active page"

let graph_asset session fields downloaded =
  let ( let* ) = Result.bind in
  let result =
    let* uuid = Rpc.required_string fields "uuid" in
    let* asset_type = Rpc.required_string fields "assetType" in
    let graph_id = match List.assoc_opt "graphId" fields with
      | Some (`String id) -> id
      | _ -> Option.fold ~none:"" ~some:(fun config -> config.Api.graph_id) (state session).config in
    match (state session).config with
    | Some config when config.Api.graph_id = graph_id ->
      let kind = Api.normalize_asset_type asset_type in
      let imported = Option.bind (Model.read_block (state session).model uuid)
        (fun (block : Model.block) ->
          if block.is_asset && Option.map Api.normalize_asset_type block.asset_type = Some kind
          then local_asset_path session uuid block.asset_checksum else None) in
      let path = match imported with
        | Some path when Sys.file_exists path -> path
        | _ -> asset_cache_path session uuid kind in
      let response () = Rpc.json_object ["graphId", `String graph_id; "localPath", `String path] in
      if Sys.file_exists path then Ok (response ())
      else if selected_graph_is_local_only session then
        Error "The asset file is missing on this device"
      else if not downloaded then
        let request = Api.request config "GET"
          ("/assets/" ^ Api.url_encode graph_id ^ "/" ^ Api.url_encode uuid ^ "." ^ Api.url_encode kind) None in
        Ok (Rpc.json_object ["graphId", `String graph_id; "request", Rpc.request_json 0 request None "application/octet-stream" []])
      else
        let* source = Rpc.required_string fields "path" in
        let* () =
          if selected_graph_is_encrypted session then
            let* bytes = Asset_files.read_file source in
            let* contents = match (host session).decrypt_asset with
              | Some decrypt -> decrypt graph_id bytes
              | None -> Error "Asset decryption is unavailable" in
            Asset_files.cache_download path contents
          else Asset_files.cache_download_file path source in
        Ok (response ())
    | _ -> Error "graph_changed"
  in
  match result with
  | Ok value -> success session value
  | Error "graph_changed" -> Rpc.failure "graph_changed" "The active graph changed during asset download"
  | Error message -> Rpc.failure "asset_download_failed" message

let ensure_journal session payload =
  let day = Option.bind payload int_of_string_opt in
  match day with
  | None -> Rpc.failure "invalid_params" "A journal date is required"
  | Some day when not (Journal.valid_day day) -> Rpc.failure "invalid_params" "The journal date is invalid"
  | Some day ->
    let existing = match (host session).Types.journal_page_id with
      | Some find -> find day
      | None -> Option.bind (query_db session) (fun db -> Graph_read.journal_page_uuid db day) in
    let result = match existing, projection_server_t session, (state session).config with
      | Some uuid, _, _ -> Ok uuid
      | None, Some base_t, Some _ ->
        let uuid = Rpc.journal_page_uuid day in
        let operation = { Ops.operation_id = fresh_squuid ();
          base_t; state = Ops.Queued;
          intent = Ops.Create_journal { Ops.page_uuid = uuid; block_uuid = fresh_squuid (); block_title = "";
            title = (match query_db session with Some db -> Journal.title db day | None -> Rpc.journal_day_title day); journal_day = day; created_at = now_ms () } } in
        Result.map (fun () -> uuid) (enqueue_semantic session operation)
      | None, _, _ -> Error "Select a graph before creating a journal"
    in
    match result with
    | Ok uuid -> success session (Rpc.json_object ["uuid", `String uuid])
    | Error message -> Rpc.failure "journal_creation_failed" message

let set_journal_title_format session fields =
  let result =
    let ( let* ) = Result.bind in
    let* graph_id = Rpc.required_string fields "graphId" in
    let* format = Rpc.required_string fields "format" in
    let* () = match (state session).config with
      | Some config when config.Api.graph_id = graph_id -> Ok ()
      | _ -> Error "The active graph changed. Reopen settings to change its date format" in
    let* () = if List.mem format Journal.built_in_journal_title_formatters then Ok ()
      else Error "Choose a supported date format" in
    let* db = Option.to_result ~none:"The graph is unavailable" (query_db session) in
    let* eid = Option.to_result ~none:"The Journal class is missing"
      (Datascript.entid db "db/ident" (Datascript.Keyword "logseq.class/Journal")) in
    let* uuid = Option.to_result ~none:"The Journal class has no UUID" (Graph_read.uuid_for_eid db eid) in
    let* base_t = match editing_cursor session with Ok value -> Ok value | Error (_, message) -> Error message in
    let* expected = match Graph_read.value db eid Journal.format_attr with
      | None -> Ok None
      | Some (Datascript.String value) -> Ok (Some (Ops.String_value value))
      | _ -> Error "The existing journal format is invalid" in
    let value = Some (Ops.String_value format) in
    if expected = value then Ok () else
    enqueue_semantic session {Ops.operation_id = fresh_squuid (); base_t; state = Ops.Queued;
      intent = Ops.Set_property {uuid; attr = Journal.format_attr; expected; value}}
  in
  match result with
  | Ok () -> snapshot_visible session
  | Error message -> Rpc.failure "date_format_failed" message

let select_page session payload =
  match payload, So.load_sidebar_pages session with
  | Some uuid, Some pages ->
    (match
       List.find_opt
         (fun (page : Model.entity_summary) -> page.uuid = uuid)
         (pages.Graph_read.favorites @ pages.recent_pages)
     with
     | Some page ->
       clear_node_navigation session;
       let destination, zoom = So.sidebar_node_destination session page in
       set_sidebar_page session page ~zoom;
       So.record_page_visit ~sidebar:pages session destination.uuid;
       snapshot_visible session
     | None ->
       Rpc.failure "unknown_page" "The selected page is not available")
  | _ -> Rpc.failure "invalid_params" "selectPage requires a page id"

let after_finishing_outliner_edit session navigate =
  match Outliner.editing_uuid (state session).outliner_state with
  | None -> navigate ()
  | Some _ ->
    let response = dispatch_outliner_event session {|{"type":"cancelEditing"}|} in
    if Json.Util.member "ok" (Json.from_string response) = `Bool true then navigate ()
    else response

let open_node_with_route ~replace session fields =
  match Rpc.required_string fields "uuid" with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok uuid when replace && (match (state session).node_routes with
      | [route] -> route.uuid = uuid
      | _ -> false) -> snapshot_visible session
  | Ok uuid ->
    (match
       (match (host session).Types.graph_node_destination with
        | Some resolve -> resolve uuid
        | None -> None)
       |> function
       | Some result -> Some result
       | None -> projected_node_destination session uuid
     with
     | Some (page, zoom) ->
       let reveal = zoom && List.assoc_opt "reveal" fields = Some (`Bool true) in
       let scroll_target = if reveal then Some uuid else None in
       let uuid = if reveal then page.uuid else uuid in
       let route = describe_node_route session ~uuid ~page ~scroll_target
         ~zoom_to_block:(zoom && not reveal) in
       let open_route () =
         if replace then clear_node_navigation session;
         push_node_route session route;
         So.record_page_visit session page.uuid;
         snapshot_visible session in
       if replace then after_finishing_outliner_edit session open_route
       else open_route ()
     | None ->
       if replace then Rpc.failure "invalid_deep_link" "The linked block is not available"
       else Rpc.failure "unknown_node" "The referenced node is not available")

let open_node session fields = open_node_with_route ~replace:false session fields

let send_message session payload =
  match Rpc.send_payload payload with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (text, uuid, now) ->
    if text = "" then snapshot_visible session
    else begin
      let now = match now with Some now -> now | None -> now_ms () in
      let uuid =
        match uuid with
        | Some uuid -> uuid
        | None -> "local-" ^ string_of_int now
      in
      let h = host session in
      if
        (state session).config <> None
        && h.Types.stage_operation <> None
        && h.prepare_operation <> None
      then
        match enqueue_capture session uuid text now None with
        | Ok () -> snapshot_visible session
        | Error message -> Rpc.failure "capture_failed" message
      else begin
        Model.cache_local_message (state session).model uuid text now;
        snapshot_visible session
      end
    end

let prepare_capture_tags session uuid tags (operation : Ops.pending_operation) now =
  let ( let* ) = Result.bind in
  let* db = match query_db session with Some db -> Ok db | None -> Error "The graph is unavailable" in
  let* tx = Pending_projection.compile db operation.intent in
  try
    let db = Datascript.db_with tx db in
    let field name = match tags with `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields)
      | _ -> invalid_arg "Invalid tags" in
    let strings name = match field name with
      | `Null -> []
      | `List values -> List.map (function `String value -> value | _ -> invalid_arg "Choose a tag") values
      | _ -> invalid_arg "Invalid tag selection" in
    let catalog = Hashtbl.create 32 in
    Graph_read.tag_pages (fun value -> Ok value) db |> List.iter (fun (tag : Model.entity_summary) ->
      let key = Dev_query.Unicode.lowercase tag.title in
      let previous = Option.value ~default:[] (Hashtbl.find_opt catalog key) in
      Hashtbl.replace catalog key (tag.uuid :: previous));
    let selected = ref (strings "selectedValues") and created = ref [] in
    let seen = Hashtbl.create 8 in
    List.iter (fun title ->
      let title = String.trim title in
      if title = "" then invalid_arg "Enter a tag name";
      let key = Dev_query.Unicode.lowercase title in
      if not (Hashtbl.mem seen key) then (
        Hashtbl.add seen key ();
        match Hashtbl.find_opt catalog key with
        | Some [uuid] -> selected := uuid :: !selected
        | Some _ -> invalid_arg "More than one tag has this name; choose the existing tag"
        | None -> created := title :: !created)) (strings "newValues");
    let property = Result_view.property_json ~include_candidates:false db ~owner:uuid ~attr:"block/tags" ~encode_block:(fun _ -> `Null) in
    let expected = match property with `Assoc fields -> Option.value ~default:`Null (List.assoc_opt "raw" fields) | _ -> `Null in
    let id = match Datascript.entid db "block/uuid" (Datascript.Uuid uuid) with Some id -> id | None -> invalid_arg "Missing capture" in
    let existing = Graph_read.entity_summaries (fun value -> Ok value) db id "block/tags"
      |> List.map (fun (tag : Model.entity_summary) -> tag.uuid) in
    let selected = List.sort_uniq String.compare (existing @ !selected) in
    let intent = Result_view.edit_property ~allow_builtin:true db ~now ~fresh_uuid:fresh_squuid
      (`Assoc ["blockUuid", `String uuid; "attr", `String "block/tags"; "expected", expected;
        "value", `String ""; "create", `Bool true;
        "selectedValues", `List (List.map (fun uuid -> `String uuid) selected);
        "newValues", `List (List.map (fun title -> `String title) (List.rev !created))]) in
    let* _ = Pending_projection.compile db intent in
    Ok intent
  with Invalid_argument message | Failure message -> Error message

let send_tagged session input fields =
  let ( let* ) = Result.bind in
  let prepared =
    let* text = Rpc.required_string fields "text" in
    let* uuid = Rpc.required_string fields "uuid" in
    let* now = Rpc.optional_int fields "now" in
    let* status = Rpc.optional_status_payload input in
    let task_date name = match List.assoc_opt name fields with
      | None | Some `Null -> Ok None
      | Some input -> (match Task_recurrence.parse_date_selection input with
          | Some date -> Ok (Some date)
          | None -> Error "Choose a valid date and time") in
    let* scheduled = task_date "scheduled" in
    let* deadline = task_date "deadline" in
    let now = Option.value ~default:(now_ms ()) now in
    let text = String.trim text in
    if text = "" then Error "Enter text to capture" else
    if status = None && (scheduled <> None || deadline <> None) then
      Error "Choose a task status before setting task dates" else
    let* operations = capture_operations session uuid text now None in
    match operations with
    | [] -> Error "The capture is unavailable"
    | first :: _ ->
      let operation = {first with Ops.operation_id = fresh_squuid ();
        intent = Ops.Atomic (List.map (fun (op : Ops.pending_operation) -> op.intent) operations)} in
      let tags = match input with `Assoc fields -> Option.value ~default:`Null (List.assoc_opt "tags" fields) | _ -> `Null in
      let* tag_intent = prepare_capture_tags session uuid tags operation now in
      let intent = Ops.Atomic [operation.intent; tag_intent] in
      let* intent = match status with
        | None -> Ok intent
        | Some status ->
          let* db = match query_db session with Some db -> Ok db | None -> Error "The graph is unavailable" in
          let* tx = Pending_projection.compile db intent in
          let db = Datascript.db_with tx db in
          Ok (Ops.Atomic [intent; Ops.Set_property {Ops.uuid; attr = "logseq.property/status";
            expected = Effects.stored_status_value db uuid;
            value = Some (Effects.status_reference status)}]) in
      let dates = List.filter_map (fun (attr, selection) ->
        Option.map (fun selection ->
          let timestamp, day = match selection with
            | Task_recurrence.Date_and_time timestamp -> timestamp, None
            | Task_recurrence.Calendar_day day ->
              let timestamp = Task_recurrence.midnight day in timestamp, Some (timestamp, day) in
          {Ops.attr; expected = None; value = Some (Ops.Int_value timestamp)}, (attr, day)) selection)
        ["logseq.property/scheduled", scheduled; "logseq.property/deadline", deadline] in
      let* intent = match dates with [] -> Ok intent | _ ->
        let* db = match query_db session with Some db -> Ok db | None -> Error "The graph is unavailable" in
        let changes, days = List.split dates in
        let calendar_dates = List.filter_map (fun (attr, day) -> Task_recurrence.calendar_day_edit db uuid attr day) days in
        Ok (Ops.Atomic (intent :: Ops.Set_properties {uuid; updated_at = None; changes} :: calendar_dates)) in
      Ok {operation with Ops.intent = intent}
  in
  match prepared with
  | Error message -> Rpc.failure "capture_failed" message
  | Ok operation -> (match enqueue_semantic session operation with
      | Ok () -> snapshot_visible session
      | Error message -> Rpc.failure "capture_failed" message)

let composer_tags session =
  let tags = match (host session).Types.graph_tag_pages with
    | Some load -> Option.value ~default:[] (load ())
    | None -> Option.fold ~none:[] ~some:(Graph_read.tag_pages (fun value -> Ok value)) (query_db session) in
  Rpc.success (`Assoc ["selectedGraphId", (match (state session).config with Some config -> `String config.graph_id | None -> `Null);
    "composerTagChoices", `List (List.map (fun (tag : Model.entity_summary) ->
      `Assoc ["uuid", `String tag.uuid; "title", `String tag.title]) tags)])

let composer_references session fields =
  match Rpc.required_string fields "query" with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok query ->
    Rpc.success (`Assoc ["selectedGraphId", (match (state session).config with Some config -> `String config.graph_id | None -> `Null);
      "composerReferences", `Assoc ["query", `String query;
        "candidates", Rpc.reference_candidates_json (outliner_context session) query]])

let apple_reminders_databases session fields =
  let ( let* ) = Result.bind in
  let* graph = Rpc.required_string fields "graphId" in
  let* device = Rpc.required_string fields "device" in
  match active_graph_db session graph, (state session).config, (host session).Types.authoritative_graph_db with
  | Some db, Some config, Some authoritative
    when config.Api.graph_id = graph && selected_graph_is_unlocked session && projection_server_t session <> None ->
    let* authoritative = Option.to_result ~none:"The graph is unavailable" (authoritative ()) in
    Ok (graph, device, db, authoritative)
  | _ -> Error "The graph is unavailable"

let configure_apple_reminders session fields =
  let ( let* ) = Result.bind in
  let result =
    let* _, device, db, authoritative = apple_reminders_databases session fields in
    let* expected = Rpc.optional_string fields "expected" in
    let* value = Rpc.optional_string fields "configuration" in
    let key = Apple_reminders.configuration_key in
    if Apple_reminders.configuration db <> expected
      || Apple_reminders.configuration authoritative <> expected then
      Error "The Apple Reminders configuration changed"
    else if (expected <> None && Apple_reminders.owner expected <> Some device)
      || (value <> None && Apple_reminders.owner value <> Some device) then
      Error "Another device manages Apple Reminders for this graph"
    else Ok (Apple_reminders.write db key value) in
  match result, editing_cursor session with
  | Ok intent, Ok cursor -> stage_result session (fresh_squuid ()) cursor intent
  | Error message, _ -> Rpc.failure "apple_reminders_configuration" message
  | _, Error (code, message) -> Rpc.failure code message

let change_apple_reminder session input fields =
  let ( let* ) = Result.bind in
  let result =
    let* _, device, db, authoritative = apple_reminders_databases session fields in
    let* uuid = Rpc.required_string fields "uuid" in
    let* expected = Rpc.optional_string fields "expectedLink" in
    let* link = Rpc.optional_string fields "link" in
    let* configuration = Rpc.required_string fields "configuration" in
    let* import = Rpc.optional_string fields "importTitle" in
    let key = Apple_reminders.configuration_key in
    let link_key = Apple_reminders.link_key uuid in
    if not (Ref_text.is_uuid uuid) then Error "Invalid task ID"
    else if Apple_reminders.configuration db <> Some configuration
      || Apple_reminders.configuration authoritative <> Some configuration
      || Apple_reminders.owner (Some configuration) <> Some device then
      Error "This device is not authorized to sync Apple Reminders"
    else if Apple_reminders.read db link_key <> expected then Error "The Apple reminder link changed"
    else
      let current = Apple_reminders.snapshot_task db uuid in
      let now = now_ms () in
      let edits = Yojson.Basic.Util.member "changes" input in
      let* edits = match edits with `Null -> Ok [] | `Assoc edits -> Ok edits | _ -> Error "Invalid task changes" in
      let* writes, db, current = match import with
        | None -> Ok ([], db, current)
        | Some title when current = `Null && Apple_reminders.live db uuid = None && expected = None ->
          let* operations = capture_operations session uuid (Apple_reminders.literal title) now None in
          let writes = List.map (fun (operation : Ops.pending_operation) -> operation.intent) operations in
          let* tx = Pending_projection.compile db (Ops.Atomic writes) in
          let db = Datascript.db_with tx db in
          Ok (writes, db, Apple_reminders.snapshot_task db uuid)
        | Some _ -> Error "The imported task already exists" in
      let expected_task = Yojson.Basic.Util.member "expectedTask" input in
      let same_task = match expected_task, current with
        | `Assoc expected, `Assoc current -> List.sort compare expected = List.sort compare current
        | _ -> expected_task = current in
      if import = None && not same_task then
        Error "The Logseq task changed"
      else
        try
          let task_edits = if edits = [] then []
            else if Apple_reminders.live db uuid = None then invalid_arg "The Logseq task is unavailable"
            else Apple_reminders.task_edits db ~uuid ~now ~new_uuid:fresh_squuid ~current edits in
          let link_write = Apple_reminders.write db link_key link in
          let require_owner = Apple_reminders.write db key (Some configuration) in
          let clear_manual = match expected, link with
            | (None | Some ""), Some value when value <> ""
              && Task_reminders.kv db (Task_reminders.reminder_key uuid) <> None ->
              [Task_reminders.set_reminder uuid None]
            | _ -> [] in
          Ok (Ops.Atomic (require_owner :: writes @ task_edits @ (link_write :: clear_manual)))
        with Invalid_argument message | Failure message -> Error message in
  match result, editing_cursor session with
  | Ok intent, Ok cursor -> stage_result session (fresh_squuid ()) cursor intent
  | Error message, _ -> Rpc.failure "apple_reminder_changed" message
  | _, Error (code, message) -> Rpc.failure code message

let send_task session input fields =
  match
    let ( let* ) = Result.bind in
    let* text = Rpc.required_string fields "text" in
    let* uuid = Rpc.required_string fields "uuid" in
    let* now = Rpc.optional_int fields "now" in
    let* status = Rpc.status_payload input in
    Ok (text, uuid, now, status)
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (text, uuid, now, status) ->
    let text = String.trim text in
    if text = "" then snapshot_visible session
    else begin
      let now = match now with Some now -> now | None -> now_ms () in
      let h = host session in
      if
        (state session).config <> None
        && h.Types.stage_operation <> None
        && h.prepare_operation <> None
      then
        match enqueue_capture session uuid text now (Some status) with
        | Ok () -> snapshot_visible session
        | Error message -> Rpc.failure "capture_failed" message
      else begin
        Model.cache_local_task (state session).model uuid text status now;
        snapshot_visible session
      end
    end

let update_block_status session input fields =
  if (host session).Types.stage_operation <> None then
    match
      let ( let* ) = Result.bind in
      let* uuid = Rpc.required_string fields "uuid" in
      let* operation_id = Rpc.required_string fields "operationId" in
      let* expected_uuid =
        Rpc.optional_string fields "expectedStatusUuid"
      in
      let* expected_ident =
        Rpc.optional_string fields "expectedStatusIdent"
      in
      let* status = Rpc.status_payload input in
      Ok (uuid, operation_id, expected_uuid, expected_ident, status)
    with
    | Error message -> Rpc.failure "invalid_params" message
    | Ok (uuid, operation_id, expected_uuid, expected_ident, status) ->
      (match editing_cursor session with
       | Error (code, message) -> Rpc.failure code message
       | Ok cursor ->
         let expected =
           match expected_ident with
           | Some ident -> Some (Ops.Ref_ident ident)
           | None ->
             (match expected_uuid with
              | Some uuid -> Some (Ops.Ref_uuid uuid)
              | None -> None)
         in
         let value = Some (Rpc.status_semantic_ref status) in
         let intent = Task_recurrence.status_edit ?db:(query_db session) ~now:(now_ms ()) ~uuid ~expected ~value
           (Ops.Set_property {Ops.uuid; attr = "logseq.property/status"; expected; value}) in
         stage_result session operation_id cursor intent)
  else
    match
      let ( let* ) = Result.bind in
      let* uuid = Rpc.required_string fields "uuid" in
      let* status = Rpc.status_payload input in
      Ok (uuid, status)
    with
    | Error message -> Rpc.failure "invalid_params" message
    | Ok (uuid, status) ->
      (match
         Model.update_block_status (state session).model uuid status
           (now_ms ())
       with
       | Ok () -> snapshot_visible session
       | Error message -> Rpc.failure "unknown_block" message)

let update_block session input fields =
  if (host session).Types.stage_operation <> None then
    match
      let ( let* ) = Result.bind in
      let* uuid = Rpc.required_string fields "uuid" in
      let* operation_id = Rpc.required_string fields "operationId" in
      let* expected = Rpc.required_string fields "expectedTitle" in
      let* title = Rpc.required_string fields "title" in
      Ok (uuid, operation_id, expected, String.trim title)
    with
    | Error message -> Rpc.failure "invalid_params" message
    | Ok (uuid, operation_id, expected, title) ->
      (match editing_cursor session with
       | Error (code, message) -> Rpc.failure code message
       | Ok cursor ->
         if title = "" then
           Rpc.failure "invalid_params"
             "updateBlock title must not be empty"
         else
           stage_result session operation_id cursor
             (Ops.Save_title
                { Ops.uuid; expected_title = expected; title }))
  else
    match
      let ( let* ) = Result.bind in
      let* uuid = Rpc.required_string fields "uuid" in
      let* title = Rpc.required_string fields "title" in
      let* status = Rpc.optional_status_payload input in
      Ok (uuid, String.trim title, status)
    with
    | Error message -> Rpc.failure "invalid_params" message
    | Ok (uuid, title, status) ->
      if title = "" then
        Rpc.failure "invalid_params"
          "updateBlock title must not be empty"
      else
        (match
           Model.update_block_title (state session).model uuid title
             (now_ms ())
         with
         | Error message -> Rpc.failure "unknown_block" message
         | Ok () ->
           (match status with
            | Some status ->
              ignore
                (Model.update_block_status (state session).model uuid
                   status (now_ms ()))
            | None -> ());
           snapshot_visible session)

let split_block session fields =
  match
    let ( let* ) = Result.bind in
    let* uuid = Rpc.required_string fields "uuid" in
    let* operation_id = Rpc.required_string fields "operationId" in
    let* expected = Rpc.optional_int fields "expectedServerT" in
    let* title = Rpc.required_string fields "expectedTitle" in
    let* before = Rpc.required_string fields "before" in
    let* after = Rpc.required_string fields "after" in
    let* new_uuid = Rpc.required_string fields "newUuid" in
    let* order = Rpc.required_string fields "newOrder" in
    let* created = Rpc.optional_int fields "createdAt" in
    Ok
      ( operation_id
      , expected
      , created
      , {
          Ops.uuid;
          expected_title = title;
          before;
          after;
          new_uuid;
          new_order = order;
          created_at = (match created with Some c -> c | None -> 0);
        } )
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (operation_id, expected, created, value) ->
    if created = None then
      Rpc.failure "invalid_params"
        "splitBlock requires integer cursor and timestamp"
    else
      checked_edit session operation_id expected "split"
        "splitBlock requires integer cursor and timestamp"
        (fun () ->
          if
            value.Ops.uuid = value.new_uuid
            || String_kit.is_blank value.new_uuid
            || String_kit.is_blank value.new_order
          then Error "Invalid split block fragments or identity"
          else Ok (Ops.Split_block value))

let merge_backward session fields =
  match
    let ( let* ) = Result.bind in
    let* uuid = Rpc.required_string fields "uuid" in
    let* operation_id = Rpc.required_string fields "operationId" in
    let* expected = Rpc.optional_int fields "expectedServerT" in
    let* expected_title = Rpc.required_string fields "expectedTitle" in
    let* title = Rpc.required_string fields "title" in
    let* previous = Rpc.required_string fields "previousUuid" in
    let* previous_title =
      Rpc.required_string fields "expectedPreviousTitle"
    in
    Ok
      ( operation_id
      , expected
      , {
          Ops.uuid;
          expected_title;
          title;
          previous_uuid = previous;
          expected_previous_title = previous_title;
          merged_title = None;
        } )
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (operation_id, expected, value) ->
    checked_edit session operation_id expected "merge"
      "mergeBackward requires expectedServerT"
      (fun () ->
        if value.Ops.uuid = value.previous_uuid then
          Error "merge source and target must differ"
        else Ok (Ops.Merge_backward value))

let move_blocks session input fields =
  match
    let ( let* ) = Result.bind in
    let* operation_id = Rpc.required_string fields "operationId" in
    let* expected = Rpc.optional_int fields "expectedServerT" in
    let* moves = Rpc.required_moves input in
    Ok (operation_id, expected, moves)
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (operation_id, expected, moves) ->
    checked_edit session operation_id expected "move"
      "moveBlocks requires expectedServerT"
      (fun () ->
        let uuids =
          List.sort_uniq compare
            (List.map (fun (move : Pending_ops.pending_move) -> move.uuid)
               moves)
        in
        if moves = [] || List.length moves <> List.length uuids then
          Error "moveBlocks requires distinct moves"
        else Ok (Ops.Move_blocks { Ops.moves }))

let delete_blocks session input fields =
  match
    let ( let* ) = Result.bind in
    let* operation_id = Rpc.required_string fields "operationId" in
    let* expected = Rpc.optional_int fields "expectedServerT" in
    let* uuids = Rpc.required_string_list "uuids" input in
    Ok (operation_id, expected, uuids)
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (operation_id, expected, uuids) ->
    checked_edit session operation_id expected "delete"
      "deleteBlocks requires expectedServerT"
      (fun () ->
        if uuids = [] then Error "deleteBlocks requires block ids"
        else
          Ok
            (Ops.Delete_blocks
               { Ops.uuids = List.sort_uniq compare uuids }))

let delete_block session fields =
  match
    let ( let* ) = Result.bind in
    let* uuid = Rpc.required_string fields "uuid" in
    let* operation_id = Rpc.required_string fields "operationId" in
    let* expected = Rpc.optional_int fields "expectedServerT" in
    Ok (uuid, operation_id, expected)
  with
  | Error message -> Rpc.failure "invalid_params" message
  | Ok (uuid, operation_id, expected) ->
    checked_edit session operation_id expected "delete"
      "deleteBlock requires expectedServerT"
      (fun () ->
        Ok (Ops.Delete_blocks { Ops.uuids = [ uuid ] }))

let flashcard_deck_state session =
  Flashcard_decks.for_graph (Option.map (fun c -> c.Api.graph_id) (state session).config)
    (state session).flashcard_decks

let flashcards_in_scope ?(all = false) session now = function
  | None when all -> (match query_db session with
      | Some db -> Ok (Flashcards.all_cards db now)
      | None -> Ok (match (host session).graph_due_flashcards with Some load -> load now | None -> []))
  | None -> Ok (match (host session).graph_due_flashcards with Some load -> load now | None -> [])
  | Some uuid -> (match query_db session with
      | Some db -> (if all then Flashcard_decks.all_cards else Flashcard_decks.due_cards) db now uuid
      | None -> Error "Open a graph before selecting a card group")

let publish_flashcards session (decks : Flashcard_decks.state) cards error =
  let choices = Option.fold ~none:[] ~some:Flashcard_decks.choices (query_db session) in
  session.Types.state := {(state session) with flashcards = cards;
    flashcard_decks = {decks with choices; error}}

let reload_flashcards ?(resume = false) session now =
  let decks = flashcard_deck_state session in
  match flashcards_in_scope ~all:true session now decks.selected with
  | Error message -> publish_flashcards session {decks with total_cards = 0} [] (Some message)
  | Ok all ->
    let decks = {decks with total_cards = List.length all} in
    let cards = match decks.practice_remaining with
      | None -> flashcards_in_scope session now decks.selected
      | Some remaining ->
        let by_uuid = Hashtbl.create (List.length all) in
        List.iter (fun (card : Flashcards.due_card) -> Hashtbl.replace by_uuid card.block.uuid card) all;
        Ok (List.filter_map (Hashtbl.find_opt by_uuid) remaining) in
    (match cards with
     | Ok cards ->
       let uuid (card : Flashcards.due_card) = card.block.uuid in
       let cards = if resume && decks.practice_remaining = None then begin
           let by_uuid = Hashtbl.create (List.length cards) in
           List.iter (fun card -> Hashtbl.replace by_uuid (uuid card) card) cards;
           let retained = List.filter_map (fun old ->
             let id = uuid old in
             let card = Hashtbl.find_opt by_uuid id in
             Hashtbl.remove by_uuid id;
             card) (state session).flashcards in
           retained @ List.filter (fun card -> Hashtbl.mem by_uuid (uuid card)) cards
         end else cards in
       let decks = {decks with practice_remaining = Option.map (fun _ -> List.map uuid cards) decks.practice_remaining} in
       publish_flashcards session decks cards None
     | Error message -> publish_flashcards session decks [] (Some message))

let flashcard_deck_action session fields =
  let string key = match List.assoc_opt key fields with Some (`String s) -> Some s | _ -> None in
  let decks = flashcard_deck_state session in
  let now = match List.assoc_opt "now" fields with Some (`Int now) -> now | _ -> now_ms () in
  let failure message = Rpc.failure "invalid_card_group" message in
  match (state session).config, query_db session with
  | None, _ | _, None -> failure "Open a graph before choosing card groups"
  | Some config, Some db when Option.fold ~none:false ~some:((<>) config.Api.graph_id) (string "graphId") ->
    failure "The selected graph has changed"
  | Some _, Some db ->
    match string "action" with
    | Some "select" ->
      (match List.assoc_opt "uuid" fields with
       | Some (`String _) | Some `Null ->
         let selected = string "uuid" in
         (match flashcards_in_scope session now selected with
          | Error message -> failure message
          | Ok cards ->
            publish_flashcards session {decks with selected; practice_remaining = None; completed = false} cards None;
            reload_flashcards session now;
            snapshot_visible session)
       | _ -> failure "Choose a card group or All cards")
    | Some "practice" ->
      (match flashcards_in_scope ~all:true session now decks.selected with
       | Error message -> failure message
       | Ok cards ->
         let remaining = List.map (fun (card : Flashcards.due_card) -> card.block.uuid) cards in
         publish_flashcards session {decks with practice_remaining = Some remaining;
           total_cards = List.length cards; completed = false} cards None;
         snapshot_visible session)
    | Some "search" ->
      let kind = Option.value ~default:"page" (string "kind") in
      if not (List.mem kind ["page"; "tag"]) then failure "Choose a page reference or tag"
      else
        let query = Option.value ~default:"" (string "query") in
        let search query = fst (search_page session ~offset:0 ~limit:100 query) in
        let targets = Flashcard_decks.search_targets db ~kind ~query ~search in
        session.Types.state := {(state session) with flashcard_decks =
          {decks with target_kind = kind; target_query = query; targets}};
        snapshot_visible session
    | Some "create" ->
      (match string "kind", string "targetUuid", string "title", editing_cursor session with
       | Some kind, Some target, Some title, Ok base_t ->
         (match Flashcard_decks.create db ~now ~kind ~target ~title ~fresh_uuid:fresh_squuid with
          | Error message -> failure message
          | Ok (uuid, intent) ->
            (match enqueue_semantic session {Ops.operation_id = fresh_squuid (); base_t; state = Ops.Queued; intent} with
             | Error message -> failure message
             | Ok () ->
               session.Types.state := {(state session) with flashcard_decks =
                 {decks with selected = Some uuid; created = Some uuid;
                   practice_remaining = None; completed = false}};
               reload_flashcards session now;
               snapshot_visible session))
       | _, _, _, Error (_, message) -> failure message
       | _ -> failure "Choose a page reference or tag and enter a card group name")
    | _ -> failure "Unknown card group action"

let sync_transport_editing session =
  let s = state session in
  Outliner.editing_uuid s.outliner_state <> None
  || List.exists (fun (route : Types.node_route) -> Outliner.editing_uuid route.state <> None) s.node_routes

let publish_sync_transport ?(projection_changed = true) session transport =
  let current = state session in
  let sync_connected = Sync_driver.connected transport in
  session.Types.state := { current with sync_transport = transport; sync_connected };
  if projection_changed || current.sync_connected <> sync_connected
     || (host session).Types.show_notifications = None then snapshot_visible session
  else
    Rpc.success (Rpc.json_object (("syncTransport", Sync_driver.to_yojson transport)
      :: pending_sync_fields session))

let begin_sync_transport session _input _fields =
  if selected_graph_is_local_only session then
    Rpc.failure "local_graph_sync_disabled" "Local graphs do not sync to a server"
  else
  match (state session).config with
  | Some config when config.Api.graph_id <> "" ->
    (match Sync_driver.begin_connection config
       ~cursor:(projection_server_t session) ~editing:(sync_transport_editing session)
       (state session).sync_transport with
     | Ok transport -> publish_sync_transport session transport
     | Error message -> Rpc.failure "invalid_sync_transport" message)
  | _ -> Rpc.failure "graph_not_configured" "Select a graph before starting sync"

let sync_transport_event session _input fields =
  let field name = Option.value ~default:`Null (List.assoc_opt name fields) in
  let previous = (state session).sync_transport in
  let current_graph = match (state session).config with Some config -> config.Api.graph_id | None -> "" in
  if field "generation" <> `Int (Sync_driver.generation previous)
     || field "graphId" <> `String current_graph
     || current_graph <> Sync_driver.graph_id previous then
    publish_sync_transport ~projection_changed:false session (Sync_driver.without_commands previous)
  else
    let message = match field "message" with `String value -> value | _ -> "Transport failed" in
    let event = match field "type" with
      | `String "opened" -> Some Sync_driver.Opened
      | `String "frame" -> (match field "body" with `String value -> Some (Sync_driver.Frame value) | _ -> None)
      | `String "failed" | `String "snapshot-failed" -> Some (Sync_driver.Failed message)
      | `String "closed" -> Some Sync_driver.Closed
      | `String "cancelled" -> Some Sync_driver.Cancelled
      | `String "snapshot-applied" -> Some Sync_driver.Snapshot_applied
      | `String "network" -> (match field "available" with `Bool value -> Some (Sync_driver.Network value) | _ -> None)
      | _ -> None in
    match event with
    | None -> Rpc.failure "invalid_sync_transport_event" "Sync event requires a supported type and payload"
    | Some event ->
      let previous_db = query_db session in
      let previous_revision = (state session).model.revision in
      let apply_frame body = match (host session).Types.apply_sync_event with
        | None -> Error "Graph sync transport is unavailable"
        | Some apply ->
          (match apply body with
           | Error "journal belongs to another graph" ->
             (* A stale transport frame for a graph the session switched
                away from; nothing to apply and not a user-facing failure. *)
             Ok (projection_server_t session)
           | Error _ as error -> error
           | Ok () -> reconcile_authoritative_blocks session; Ok (projection_server_t session)) in
      let receive event = Sync_driver.receive ~cursor:(projection_server_t session)
        ~editing:(sync_transport_editing session) ~apply_frame event previous in
      let transport = match event, (state session).semantic_active with
        | Sync_driver.Frame body, Some active when Sync_driver.connected previous ->
          let frame = try Json.from_string body with Yojson.Json_error _ -> `Null in
          let typ = match frame with `Assoc fields -> List.assoc_opt "type" fields | _ -> None in
          if typ = Some (`String "tx/batch/ok") || typ = Some (`String "tx/reject") then
            let baseline = match active.request.body with
              | Some body -> Yojson.Basic.Util.member "t-before" (Json.from_string body)
              | None -> `Null in
            let incoming = Yojson.Basic.Util.member "t-before" frame in
            if typ = Some (`String "tx/batch/ok") && incoming <> `Null && incoming <> baseline then
              Sync_driver.without_commands previous
            else
              let server_t = match Yojson.Basic.Util.member "t" frame with
                | `Int t when t >= 0 -> Some t | _ -> None in
              receive (Sync_driver.Submission_response (active.id, body, server_t))
          else receive event
        | _ -> receive event in
      let projection_changed = previous_revision <> (state session).model.revision ||
        match previous_db, query_db session with
        | Some before, Some after -> before != after
        | None, None -> false
        | _ -> true in
      publish_sync_transport ~projection_changed session transport

let child_context session parent_id =
  let current = outliner_context session in
  match (host session).Types.graph_node_destination with
  | Some resolve ->
    (match resolve parent_id with
     | Some (page, _) -> Option.value ~default:current (page_outliner_context session page.Model.uuid)
     | None -> current)
  | None -> current

let append_deep_link_result response extra =
  match Json.from_string response with
  | `Assoc envelope ->
    (match List.assoc_opt "result" envelope with
     | Some (`Assoc fields) ->
       Json.to_string (`Assoc (("result", `Assoc (extra @ fields)) :: List.remove_assoc "result" envelope))
     | _ -> response)
  | _ -> Rpc.failure "invalid_deep_link" "No application projection is available"

let deep_link_response session extra =
  append_deep_link_result (snapshot_visible session) extra

let widget_decrypt text = Ok text

let widget_block_is_visible db visible eid =
  Graph_read.value db eid "block/page" <> None
  && Graph_read.value db eid "block/name" = None
  && Graph_read.value db eid "logseq.property/built-in?" <> Some (Datascript.Bool true)
  && visible eid

let widget_title ?(minimum = 1) db eid =
  Option.bind (Graph_read.entity_summary widget_decrypt db eid) (fun (block : Model.entity_summary) ->
    let title = String.trim block.title in
    let rec preview offset length =
      if offset = String.length title || length = 160 then
        if length >= minimum then Some { block with title = String.sub title 0 offset } else None
      else
        let char = String.get_utf_8_uchar title offset in
        preview (offset + Uchar.utf_decode_length char) (length + 1)
    in
    preview 0 0)

let widget_block_fields (block : Model.entity_summary) =
  ["uuid", `String block.uuid; "title", `String block.title]

let widget_status = "logseq.property/status"
let widget_task_limit = 10

let widget_status_choices db eid =
  match Datascript.entid db "db/ident" (Datascript.Keyword widget_status) with
  | None -> []
  | Some property ->
    Graph_read.closed_value_eids db property
    |> Graph_read.scope_closed_value_eids db ~owner:eid
    |> List.filter_map (Graph_read.choice_metadata widget_decrypt db)

let widget_status_appearance (status : Model.status) =
  let style = Task_status_style.style ~ident:status.ident ~icon_id:status.icon_id ~title:status.title in
  let light, dark = Task_status_style.colors style ~custom:status.icon_color in
  `Assoc ["icon", `String (Task_status_style.icon style);
          "light", `String light; "dark", `String dark]

let widget_status_choice (status : Model.status) =
  match Rpc.status_response_json status with
  | `Assoc fields -> `Assoc (("appearance", widget_status_appearance status) :: fields)
  | json -> json

let widget_graph_locked session =
  selected_graph_is_encrypted session && not (selected_graph_is_unlocked session)

let active_widget_db session =
  match (state session).config with
  | Some config when config.Api.graph_id <> "" && not (widget_graph_locked session) ->
    (* The mobile host opens an encrypted local graph only after loading its key.
       The local projection can already be open while the catalog is loading. *)
    Option.map (fun db -> config.graph_id, db) (active_graph_db session config.graph_id)
  | _ -> None

let shortcut_capture_db session graph_id =
  match (state session).active_graph_id with
  | Some active when active = graph_id -> active_graph_db session graph_id
  | _ ->
    Option.bind (active_widget_db session) (fun (active, db) ->
      if active = graph_id then Some db else None)

let widget_random_interval_ms = 60 * 60 * 1000

let widget_random_sample db visible =
  let module Ds = Datascript in
  let attr = "block/page" in
  let first_eid seq = match Seq.uncons seq with
    | Some ((datom : Ds.datom), _) when datom.a = attr -> Some datom.e
    | _ -> None in
  let first_page_block = Ds.Db.seek_datoms db Ds.Aevt ~a:attr () in
  let last_page_block = Ds.Db.rseek_datoms db Ds.Aevt ~a:attr () in
  match first_eid first_page_block, first_eid last_page_block with
  | Some first, Some last ->
    let visited = Hashtbl.create 64 in
    let bounded datoms =
      datoms |> Seq.take 16 |> Seq.take_while (fun (datom : Ds.datom) -> datom.a = attr) in
    let window eid = bounded (Ds.Db.seek_datoms db Ds.Aevt ~a:attr ~e:eid ()) in
    (* Seek across the page membership index so built-in pages and properties
       do not crowd out blocks in sparse graphs. Bound both fallback windows. *)
    let starts = List.init 8 (fun _ -> Random.int_in_range ~min:first ~max:last) in
    let candidates = Seq.append (List.to_seq starts |> Seq.flat_map window)
      (Seq.append (bounded first_page_block) (bounded last_page_block)) in
    candidates |> Seq.filter_map (fun (datom : Ds.datom) ->
      if Hashtbl.mem visited datom.e then None else (
        Hashtbl.add visited datom.e ();
        if visible datom.e && not (Graph_read.entity_is_instance_of db datom.e "logseq.class/Asset") then
          Option.map (fun _ -> datom.e) (widget_title ~minimum:5 db datom.e)
        else None))
    |> Seq.take 24 |> List.of_seq
  | _ -> []

let widget_random_blocks db visible eids =
  eids |> List.filter_map (fun eid ->
    if visible eid && not (Graph_read.entity_is_instance_of db eid "logseq.class/Asset") then
      Option.map (fun block -> `Assoc (widget_block_fields block)) (widget_title ~minimum:5 db eid)
    else None)

let widget_snapshot ?(resample = false) session =
  let module Ds = Datascript in
  match active_widget_db session with
  | Some (graph_id, db) ->
    let now = now_ms () in
    let still_fresh = match !(session.Types.widget_random_sample) with
      | Some (id, sampled_at, _) ->
        id = graph_id && now >= sampled_at && now - sampled_at < widget_random_interval_ms
      | None -> false in
    (match !(session.Types.widget_snapshot) with
     | Some (id, previous, response) when id = graph_id && db == previous && still_fresh && not resample -> response
     | _ ->
       let visible = widget_block_is_visible db (Graph_read.related_candidate_is_visible db) in
       let tasks = ref [] in
       let add_task (datom : Ds.datom) =
         let eid = datom.e in
         if visible eid && not (List.exists (fun (_, _, id, _, _) -> id = eid) !tasks) then
           match Graph_read.status_for_eid widget_decrypt db eid, widget_title db eid with
           | Some status, Some block ->
             let completed = List.mem status.ident
               [Some "logseq.property/status.done"; Some "logseq.property/status.canceled"] in
             let updated = Option.value ~default:0
               (Graph_read.int_value (Graph_read.value db eid "block/updated-at")) in
             tasks := take widget_task_limit (List.sort (fun (a, t, id, _, _) (b, u, other, _, _) ->
               compare (a, -t, id) (b, -u, other)) ((completed, updated, eid, block, status) :: !tasks))
           | _ -> () in
       Ds.Db.datoms db Ds.Aevt ~a:widget_status () |> Seq.iter add_task;
       Ds.entid db "db/ident" (Ds.Keyword "logseq.class/Task")
       |> Option.iter (fun root -> Graph_read.class_descendants db root |> List.iter (fun tag ->
         Datascript_value.datoms_by_ref db Ds.Aevt "block/tags" tag |> Seq.iter add_task));
       let random_eids = match !(session.widget_random_sample) with
         | Some (_, _, eids) when still_fresh && not resample -> eids
         | _ ->
           let eids = widget_random_sample db visible in
           session.widget_random_sample := Some (graph_id, now, eids);
           eids in
       let random_blocks = widget_random_blocks db visible random_eids in
       let tasks = List.map (fun (_, _, eid, block, (status : Model.status)) ->
         let choices = widget_status_choices db eid |> List.map widget_status_choice in
         `Assoc (["status", `String status.title; "statusUuid", `String status.uuid;
           "statusAppearance", widget_status_appearance status; "statusChoices", `List choices] @ widget_block_fields block)) !tasks in
       let date_patterns = List.map (fun pattern -> `String pattern) (Journal.widget_date_patterns (Journal.format db)) in
       let response = Rpc.success (`Assoc ["graphId", `String graph_id; "tasks", `List tasks;
         "journalTitlePatterns", `List date_patterns;
         "randomBlocks", `List random_blocks; "randomBlocksVersion", `Int 2]) in
       session.widget_snapshot := Some (graph_id, db, response);
       response)
  | None ->
    session.widget_snapshot := None;
    session.widget_random_sample := None;
    Rpc.success (`Assoc ["tasks", `List []; "randomBlocks", `List [];
      "graphLocked", `Bool (widget_graph_locked session)])

let widget_task session graph_id uuid =
  let open Datascript in
  let ( let* ) = Option.bind in
  let* active_graph_id, db = active_widget_db session in
  if active_graph_id <> graph_id then None else
  let* eid = entid db "block/uuid" (Uuid uuid) in
  if not (widget_block_is_visible db (Graph_read.related_candidate_is_visible db) eid) then None else
  let* status = Graph_read.status_for_eid widget_decrypt db eid in
  Some (db, status, widget_status_choices db eid)

let set_widget_task_status session fields =
  let ( let* ) = Result.bind in
  let update =
    let* graph_id = Rpc.required_string fields "graphId" in
    let* uuid = Rpc.required_string fields "uuid" in
    let* expected_uuid = Rpc.required_string fields "expectedStatusUuid" in
    let* status_uuid = Rpc.required_string fields "statusUuid" in
    let* db, current, choices = match widget_task session graph_id uuid with
      | Some task -> Ok task | None -> Error "The task is no longer available" in
    if current.uuid = status_uuid then Ok None
    else if current.uuid <> expected_uuid then Error "The task status has changed" else
    let* status = match List.find_opt (fun (status : Model.status) -> status.uuid = status_uuid) choices with
      | Some status -> Ok status | None -> Error "The task status is no longer available" in
    let expected = Effects.stored_status_value db uuid in
    let value = Some (Effects.status_reference status) in
    Ok (Some (Task_recurrence.status_edit ~db ~now:(now_ms ()) ~uuid ~expected ~value
      (Ops.Set_property { uuid; attr = widget_status; expected; value }))) in
  match update with
  | Error message -> Rpc.failure "invalid_widget_task" message
  | Ok None -> snapshot_visible session
  | Ok (Some intent) ->
    (match editing_cursor session with
     | Ok cursor -> stage_result session (fresh_squuid ()) cursor intent
     | Error (code, message) -> Rpc.failure code message)

let graph_deep_link ?(from_widget = false) session graph page block =
  let current = state session in
  let graph = if graph = "" then Option.fold ~none:"" ~some:(fun (c : Api.api_config) -> c.graph_id) current.config else graph in
  let matches (candidate : Api.api_graph) = candidate.id = graph || candidate.name = graph in
  let candidates = List.filter matches current.available_graphs in
  let candidates = if candidates <> [] then candidates else
    List.filter (fun (candidate : Api.api_graph) ->
      Dev_query.Unicode.lowercase candidate.name = Dev_query.Unicode.lowercase graph) current.available_graphs in
  let target = match candidates with
    | [candidate] when candidate.Api.ready -> Ok candidate.id
    | [_] -> Error "The linked graph is not ready"
    | _ :: _ -> Error "More than one graph has this name; use its graph identifier"
    | [] -> (match current.config with
        | Some config when config.graph_id = graph || config.graph_name = Some graph -> Ok config.graph_id
        | _ -> Error "The linked graph is not available") in
  match target with
  | Error message -> Rpc.failure "invalid_deep_link" message
  | Ok target when Option.map (fun (config : Api.api_config) -> config.graph_id) current.config <> Some target ->
    let switch_graph () = deep_link_response session ["deepLinkGraphId", `String target] in
    if from_widget then after_finishing_outliner_edit session switch_graph
    else switch_graph ()
  | Ok _ ->
    (match block, page with
     | None, None -> deep_link_response session ["deepLinkQuickAction", `String "journal"]
     | _ ->
       let target = Option.get (match block with Some _ -> block | None -> page) in
       let uuid = Option.bind (query_db session) (fun db ->
         let id = match block with
           | Some _ -> Datascript.entid db "block/uuid" (Datascript.Uuid target)
           | None -> (match Seq.uncons (Datascript.Db.datoms db Datascript.Avet
               ~a:"block/name" ~v:(Datascript.String (Dev_query.Unicode.lowercase target)) ()) with
               | Some (datom, _) -> Some datom.Datascript.e
               | None -> Datascript.entid db "block/uuid" (Datascript.Uuid target)) in
         Option.bind id (Graph_read.uuid_for_eid db)) in
       match uuid with
       | Some uuid when from_widget ->
         let response = open_node_with_route ~replace:true session ["uuid", `String uuid] in
         let json = Json.from_string response in
         if Yojson.Basic.Util.member "ok" json = `Bool true then
           append_deep_link_result response ["widgetBlockUuid", `String uuid]
         else response
       | Some uuid -> deep_link_response session ["deepLinkNodeUuid", `String uuid]
       | None -> Rpc.failure "invalid_deep_link" "The linked page or block is not available")

let rec dispatch session action payload =
  let s = state session in
  let h = host session in
  let object_action handle =
    with_object action payload
      (action ^ " requires a JSON payload")
      handle
  in
  match action with
  | "appleRemindersSnapshot" -> object_action (fun _ fields ->
    match apple_reminders_databases session fields, Rpc.optional_string fields "uuid" with
    | Ok (graph, device, db, authoritative), Ok uuid ->
      let include_disconnected = List.assoc_opt "includeDisconnected" fields = Some (`Bool true) in
      Rpc.success (Apple_reminders.snapshot ~graph ~device ~include_disconnected ?uuid db authoritative)
    | Error message, _ | _, Error message -> Rpc.failure "apple_reminders_unavailable" message)
  | "configureAppleReminders" -> object_action (fun _ fields -> configure_apple_reminders session fields)
  | "changeAppleReminder" -> object_action (fun input fields -> change_apple_reminder session input fields)
  | "taskReminders" -> object_action (fun _ fields ->
    match Rpc.required_string fields "graphId" with
    | Ok graph_id when selected_graph_is_unlocked session && projection_server_t session <> None ->
      (match active_graph_db session graph_id, s.config with
       | Some db, Some config when config.Api.graph_id = graph_id ->
         Rpc.success (`Assoc ["ready", `Bool true; "complete", `Bool true; "graphId", `String graph_id;
           "tasks", `List (Task_reminders.reminders db)])
       | _ -> Rpc.failure "graph_unavailable" "The graph is not available")
    | _ -> Rpc.failure "graph_unavailable" "The graph is not available")
  | "setTaskReminder" -> object_action (fun _ fields ->
    let ( let* ) = Result.bind in
    let update =
      let* graph_id = Rpc.required_string fields "graphId" in
      let* uuid = Rpc.required_string fields "uuid" in
      let* time = Rpc.optional_int fields "timestampMs" in
      match active_graph_db session graph_id, s.config with
      | Some db, Some config when config.Api.graph_id = graph_id && selected_graph_is_unlocked session ->
        Task_reminders.set_manual db ~uuid ~now:(now_ms ()) time
      | _ -> Error "The graph is not available" in
    match update, editing_cursor session with
    | Ok intent, Ok cursor -> stage_result session (fresh_squuid ()) cursor intent
    | Error message, _ -> Rpc.failure "invalid_task_reminder" message
    | _, Error (code, message) -> Rpc.failure code message)
  | "widgetSnapshot" ->
    (match payload with
     | None -> widget_snapshot session
     | Some _ -> object_action (fun _ fields ->
       widget_snapshot ~resample:(List.assoc_opt "resampleRandomBlocks" fields = Some (`Bool true)) session))
  | "setWidgetTaskStatus" -> object_action (fun _ -> set_widget_task_status session)
  | "completeAssetTranscription" -> object_action (fun _ fields ->
    match Rpc.required_string fields "parentId", Rpc.required_string fields "text" with
    | Ok parent_id, Ok text ->
      let text = String.trim text in
      let blocks = (child_context session parent_id).Outliner.blocks in
      if text = "" || List.exists (fun (block : Model.block) -> block.parent_id = Some parent_id && block.title = text) blocks
      then snapshot_visible session
      else dispatch session "addChildBlock" (Some (Json.to_string (`Assoc [
        "uuid", `String (fresh_squuid ()); "parentId", `String parent_id; "title", `String text])))
    | _, Error message | Error message, _ -> Rpc.failure "invalid_transcript" message)
  | "captureShared" -> object_action (fun _ fields ->
    match Rpc.required_string fields "uuid", Shared_capture.text fields with
    | Ok uuid, Ok text ->
      let existing = Model.read_block (state session).model uuid <> None
        || (match h.graph_node_destination with Some lookup -> lookup uuid <> None | None -> false) in
      if existing then snapshot_visible session else
        send_message session (Some (Json.to_string (`Assoc ["uuid", `String uuid; "text", `String text])))
    | _, Error message | Error message, _ -> Rpc.failure "invalid_shared_capture" message)
  | "captureShortcutText" -> object_action (fun _ fields ->
    match Option.bind (Result.to_option (Rpc.required_string fields "graphId"))
      (shortcut_capture_db session) with
    | Some db ->
      if List.assoc_opt "task" fields = Some (`Bool true) then (
        let ( let* ) = Result.bind in
        let capture () =
          let* uuid = Rpc.required_string fields "uuid" in
          let* text = Shared_capture.text fields in
          let* now = Rpc.optional_int fields "now" in
          let* operations =
            capture_operations session uuid text (Option.value ~default:(now_ms ()) now) None in
          match operations with
          | [] -> Error "The capture is unavailable"
          | first :: _ ->
            let intents = List.map (fun op -> op.Ops.intent) operations in
            let* tx = Pending_projection.compile db (Ops.Atomic intents) in
            let inserted = Datascript.db_with tx db in
            let expected = Outliner_effects.stored_status_value inserted uuid in
            let status = Ops.Set_property {
              uuid; attr = "logseq.property/status"; expected;
              value = Some (Ops.Ref_ident "logseq.property/status.todo");
            } in
            enqueue_semantic session {first with Ops.intent = Ops.Atomic (intents @ [status])}
        in
        match capture () with
        | Ok () -> snapshot_visible session
        | Error message -> Rpc.failure "capture_failed" message)
      else dispatch session "captureShared" payload
    | _ -> Rpc.failure "capture_failed" "The selected graph is unavailable")
  | "handleDeepLink" -> object_action (fun _ fields ->
    match Shared_capture.deep_link fields with
    | Error message -> Rpc.failure "invalid_deep_link" message
    | Ok (`Capture text) -> dispatch session "captureShared" (Some (Json.to_string
        (`Assoc (("text", `String text) :: List.filter (fun (key, _) -> key <> "text" && key <> "title" && key <> "url") fields))))
    | Ok (`Graph (graph, page, block)) -> graph_deep_link session graph page block
    | Ok (`Widget_block (graph, uuid)) -> graph_deep_link ~from_widget:true session graph None (Some uuid)
    | Ok action ->
      let quick_action = match action with `Quick_action value -> `String value | _ -> `Null in
      let response = Json.from_string (snapshot_visible session) in
      (match response with
       | `Assoc envelope ->
         let result = match List.assoc_opt "result" envelope with Some (`Assoc fields) -> fields | _ -> [] in
         Json.to_string (`Assoc (("result", `Assoc (("deepLinkQuickAction", quick_action) :: result)) :: List.remove_assoc "result" envelope))
       | _ -> Rpc.failure "invalid_deep_link" "No application projection is available"))
  | "bootstrapGraph" -> object_action (fun input fields ->
    let requested = Rpc.required_string fields "graphId" in
    match requested, s.config with
    | Ok graph_id, Some config when graph_id = config.Api.graph_id ->
      let forced = Yojson.Basic.Util.member "forceSnapshot" input = `Bool true in
      let allowed = Yojson.Basic.Util.member "allowSnapshotDownload" input <> `Bool false in
      let respond kind =
        if kind = "download" then session.state := { !(session.state) with bootstrap_generation = (state session).bootstrap_generation + 1 };
        let has_token = match Yojson.Basic.Util.member "hasAccessToken" input with
          | `Bool value -> value | _ -> String.trim config.Api.token <> "" in
        let sync_allowed =
          has_token
          && selected_graph_is_unlocked session
          && kind <> "locked"
          && not (selected_graph_is_local_only session)
        in
        (* Interactive graph activation must finish the deferred sidebar load.
           Cold launch still uses openGraph and loads its sidebar afterward. *)
        let response = if kind = "ready" then sidebar_snapshot session else snapshot_visible session in
        let snapshot = Json.from_string response in
        match snapshot with
        | `Assoc envelope ->
          let result = match List.assoc_opt "result" envelope with Some (`Assoc fields) -> fields | _ -> [] in
          let plan = `Assoc ["kind", `String kind; "isEncrypted", `Bool (selected_graph_is_encrypted session);
            "syncAllowed", `Bool sync_allowed; "generation", `Int (state session).bootstrap_generation] in
          Json.to_string (`Assoc (("result", `Assoc (("graphBootstrap", plan) :: result)) :: List.remove_assoc "result" envelope))
        | _ -> Rpc.failure "invalid_bootstrap" "No graph projection is available" in
      if selected_graph_is_encrypted session && not (selected_graph_is_unlocked session) then respond "locked"
      else if not forced && s.active_graph_id = Some graph_id && projection_server_t session <> None then respond "ready"
      else
        let path = Rpc.required_string fields "activePath" and checkpoint = Rpc.required_string fields "checkpointPath" in
        (match path, checkpoint with
         | Ok active, Ok checkpoint ->
           let downloaded () = if allowed then respond "download"
             else Rpc.failure "snapshot_unavailable" "The graph is not cached and snapshot download is unavailable" in
           if not forced && Sys.file_exists active && Sys.file_exists checkpoint then
             let payload = Json.to_string (`Assoc (("isEncrypted", `Bool (selected_graph_is_encrypted session)) :: List.remove_assoc "isEncrypted" fields)) in
             let opened = dispatch session "openGraph" (Some payload) in
             if Yojson.Basic.Util.member "ok" (Json.from_string opened) = `Bool true then respond "ready" else downloaded ()
           else downloaded ()
         | _ -> Rpc.failure "invalid_params" "Graph storage paths are required")
    | _ -> Rpc.failure "graph_changed" "The requested graph is not selected")
  | "snapshotDownloadPlan" | "resolveSnapshotDownload" ->
    object_action (fun _ fields ->
      let result = if action = "snapshotDownloadPlan" then Snapshot_download.plan fields
        else Snapshot_download.resolve fields in
      match result with Ok value -> success session value | Error message -> Rpc.failure "invalid_snapshot_download" message)
  | "executeEffect" ->
    (match Core_effect.request ~now:now_ms ~fresh_id:fresh_squuid payload with
     | Ok (action, payload) -> dispatch session action payload
     | Error message -> Rpc.failure "invalid_effect" message)
  | "outlinerEvent" ->
    (match payload with
     | Some payload ->
       let fields = try match Json.from_string payload with `Assoc fields -> fields | _ -> [] with _ -> [] in
       if List.assoc_opt "type" fields <> Some (`String "pasteContent") || not (List.mem_assoc "assets" fields)
       then dispatch_outliner_event session payload
       else
         let ( let* ) = Result.bind in
         let prepared =
           let* uuid = Rpc.required_string fields "uuid" in
           let* title = Rpc.required_string fields "beforeTitle" in
           let* caret = Rpc.event_int fields "selectionStart" in
           let* () = match List.assoc_opt "targetBlockId" fields with
             | None -> Ok ()
             | Some (`String target) when target = uuid -> Ok ()
             | _ -> Error "The image paste belongs to a previous editor" in
           let* () = match s.outliner_state.editing with
             | Some editing when editing.uuid = uuid -> Ok ()
             | _ -> Error "The image paste target is no longer being edited" in
           let* assets = match List.assoc_opt "assets" fields with
             | Some (`List (_ :: _ as assets)) -> Ok assets
             | _ -> Error "Image paste requires at least one image" in
           let numbering = match List.assoc_opt "numbering" fields with Some (`List values) -> values | _ -> [] in
           let* assets = List.fold_left (fun result (index, asset) ->
             let* prepared = result in
             match asset with
             | `Assoc fields ->
               (match Rpc.asset_metadata fields with
                | Error (_, message) -> Error message
                | Ok _ ->
                  let style = match List.nth_opt numbering index with
                    | Some (`Bool _ as numbered) -> ["copiedNumbered", numbered] | _ -> [] in
                  let fields = List.remove_assoc "copiedNumbered" (List.remove_assoc "targetBlockId" fields) in
                  Ok (`Assoc (("targetBlockId", `String uuid) :: style @ fields) :: prepared))
             | _ -> Error "Invalid pasted image metadata") (Ok []) (List.mapi (fun index asset -> index, asset) assets) in
           Ok (title, caret, List.rev assets) in
         (match prepared with
          | Error message -> Rpc.failure "invalid_image_paste" message
          | Ok (title, caret, assets) ->
            let event fields = dispatch_outliner_event session (Json.to_string (`Assoc fields)) in
            let succeeded response = try Json.Util.member "ok" (Json.from_string response) = `Bool true with _ -> false in
            let changed = event ["type", `String "textChanged"; "title", `String title; "caretUTF16Offset", `Int caret] in
            if not (succeeded changed) then changed else
            let saved = event ["type", `String "saveEditing"] in
            if not (succeeded saved) then saved else
            let imported = List.fold_left (fun response asset ->
              if succeeded response then dispatch session "addAsset" (Some (Json.to_string asset)) else response) saved assets in
            if not (succeeded imported) then imported else (
              (* The saved empty target is now an image. Dismiss its editor
                 after import succeeds without committing an empty asset title. *)
              if String_kit.is_blank title then (
                let current = state session in
                session.state := {current with outliner_state =
                  {current.outliner_state with editing = None; autocomplete = None}});
              snapshot_visible session))
     | None ->
       Rpc.failure "invalid_params"
         "outlinerEvent requires a JSON payload")
  | "configure" -> object_action (configure session)
  | "setAccessToken" ->
    (match s.config, payload with
     | Some config, Some token when config.Api.token = token -> snapshot_visible session
     | Some config, Some token ->
       configure session `Null
         [ "baseUrl", `String config.Api.base_url;
           "graphId", `String config.graph_id;
           "graphName", (match config.graph_name with Some name -> `String name | None -> `Null);
           "token", `String token ]
     | None, _ -> Rpc.failure "not_configured" "Configure the session before updating authentication"
     | _, None -> Rpc.failure "invalid_params" "setAccessToken requires a token")
  | "beginSyncTransport" -> object_action (begin_sync_transport session)
  | "syncTransportEvent" -> object_action (sync_transport_event session)
  | "refresh" ->
    (match s.config with
     | Some config ->
       if String_kit.is_blank config.Api.graph_id then
         if String_kit.is_blank config.Api.token then
           snapshot_visible session
         else
           match discover_graphs session config with
           | Ok () -> snapshot_visible session
           | Error message ->
             Rpc.failure "graph_discovery_failed" message
       else if selected_graph_is_encrypted session then
         if selected_graph_is_unlocked session then
           snapshot_visible session
         else
           Rpc.failure "encrypted_graph_locked"
             "Unlock the encrypted graph first"
       else snapshot_visible session
     | None -> snapshot_visible session)
  | "flushMarkdownMirror" -> object_action (fun _ fields ->
    let force = List.assoc_opt "force" fields = Some (`Bool true) in
    match (host session).graph_flush_markdown_mirror with
    | None -> Rpc.failure "unsupported" "Markdown history requires a local graph host"
    | Some flush ->
      let asset_path uuid = match Model.read_block (state session).model uuid with
        | Some block ->
          let cached = Option.map (asset_cache_relative_path uuid) block.asset_type in
          let candidates = List.filter_map Fun.id [block.local_path; cached] in
          List.find_map (fun path -> let path = (host session).locate_asset_path path in if Sys.file_exists path then Some path else None) candidates
        | None -> None in
      let mirror_root = match List.assoc_opt "mirrorRoot" fields with Some (`String path) when path <> "" -> Some path | _ -> None in
      (match flush ~force ~mirror_root ~asset_path with
       | Error message -> Rpc.failure "markdown_mirror_failed" message
       | Ok (graph_id,(report:Markdown_mirror.report)) -> Rpc.success (`Assoc [
          "graphId",`String graph_id; "path",`String report.path;
          "hasChanges",`Bool report.has_changes;
          "changed",`List (if List.assoc_opt "includeInventory" fields=Some (`Bool false) then [] else List.map (fun s -> `String s) report.changed);
          "files",`List (if List.assoc_opt "includeInventory" fields=Some (`Bool false) then [] else List.map (fun s -> `String s) report.files);
          "errors",`List (List.map (fun s -> `String s) report.errors);
          "revision",`Int report.revision; "pending",`Bool report.pending])))
  | "acknowledgeMarkdownMirror" -> object_action (fun _ fields ->
    match (host session).graph_acknowledge_markdown_mirror,
      List.assoc_opt "graphId" fields, List.assoc_opt "revision" fields with
    | Some acknowledge, Some (`String graph_id), Some (`Int revision) ->
      (match acknowledge ~graph_id ~revision with Ok () -> Rpc.success (`Assoc [])
       | Error message -> Rpc.failure "markdown_mirror_failed" message)
    | _ -> Rpc.failure "invalid_params" "History acknowledgement requires graphId and revision")
  | "prepareGraphCatalog" ->
    (match s.config with
     | None -> graph_catalog_snapshot session
     | Some config when String_kit.is_blank config.Api.token ->
       graph_catalog_snapshot session
     | Some config -> success session (Rpc.json_object [
         "baseUrl", `String config.Api.base_url; "token", `String config.token;
         "request", Rpc.request_json 0 (Api.graphs_request config) None "application/json" []]))
  | "completeGraphCatalog" -> object_action (fun _ fields ->
    let string name = match List.assoc_opt name fields with Some (`String value) -> value | _ -> "" in
    match (state session).config with
    | Some config when string "baseUrl" = config.Api.base_url && string "token" = config.token ->
      let status = match List.assoc_opt "status" fields with Some (`Int value) -> value | _ -> 0 in
      if status < 200 || status >= 300 then Rpc.failure "graph_discovery_failed"
        (if string "error" <> "" then string "error" else "Logseq graphs API returned HTTP " ^ string_of_int status)
      else (try
        let body = string "body" in
        let remote = Api.graphs_from_graphs_body body in
        let graphs = Api.merge_graph_catalogs ~local:(state session).local_graphs ~remote in
        let name = List.find_opt (fun (graph : Api.api_graph) -> graph.id = config.graph_id) graphs
          |> Option.map (fun (graph : Api.api_graph) -> graph.name) in
        session.Types.state := { !(session.state) with available_graphs = graphs;
          config = Some {config with Api.graph_name = name} };
        Option.iter (fun save -> save body) (host session).save_graph_catalog;
        graph_catalog_snapshot session
      with error -> Rpc.failure "graph_discovery_failed" (Printexc.to_string error))
    | _ -> Rpc.failure "stale_graph_catalog" "Graph catalog belongs to a previous account or server")
  | "refreshGraphCatalog" ->
    (match s.config with
     | Some config ->
       (match discover_graphs session config with
        | Ok () ->
          let name =
            match
              List.find_opt
                (fun (graph : Api.api_graph) ->
                  graph.id = config.Api.graph_id)
                (state session).available_graphs
            with
            | Some graph -> Some graph.name
            | None -> None
          in
          session.Types.state :=
            {
              !(session.state) with
              config = Some { config with Api.graph_name = name };
            }
        | Error message ->
          debug ("graph catalog refresh failed: " ^ message));
       graph_catalog_snapshot session
     | None -> graph_catalog_snapshot session)
  | "createLocalGraph" ->
    (match h.Types.create_local_graph, payload with
     | None, _ ->
       Rpc.failure "graph_create_unavailable" "Local graph creation is unavailable"
     | _, None ->
       Rpc.failure "invalid_params" "createLocalGraph requires a JSON payload"
     | Some create_local, Some body ->
       (match create_local body with
        | Error message -> Rpc.failure "graph_create_failed" message
        | Ok (graph_id, name, schema_version) ->
          let graph : Api.api_graph =
            {
              id = graph_id;
              name;
              schema_version = Some schema_version;
              role = None;
              e2ee = false;
              ready = true;
              origin = Api.Local;
            }
          in
          let local =
            graph
            :: List.filter (fun (g : Api.api_graph) -> g.id <> graph_id) s.local_graphs
          in
          let remote =
            List.filter (fun (g : Api.api_graph) -> g.origin = Api.Remote) s.available_graphs
          in
          let available_graphs = Api.merge_graph_catalogs ~local ~remote in
          let config =
            match s.config with
            | Some config -> { config with Api.graph_id; graph_name = Some name }
            | None -> { Api.base_url = ""; graph_id; graph_name = Some name; token = "" }
          in
          session.Types.state :=
            {
              !(session.state) with
              local_graphs = local;
              available_graphs;
              accepted_server_t = None;
              config = Some config;
            };
          Option.iter (fun save -> save (Api.catalog_body_of_graphs local)) h.Types.save_local_graphs;
          snapshot_visible session))
  | "recoverLocalGraphs" -> object_action (fun _ fields ->
    match Rpc.required_string fields "graphsDirectory", h.Types.recover_local_graphs with
    | Error message, _ -> Rpc.failure "invalid_params" message
    | _, None -> graph_catalog_snapshot session
    | Ok graphs_dir, Some recover ->
      let known_ids =
        List.map (fun (g : Api.api_graph) -> g.id) s.available_graphs
        @ s.local_recovery_skipped
      in
      let recovered, newly_skipped = recover graphs_dir known_ids in
      let local_recovery_skipped =
        if newly_skipped = [] then s.local_recovery_skipped
        else
          let existing = Hashtbl.create (List.length s.local_recovery_skipped + List.length newly_skipped) in
          List.iter (fun id -> Hashtbl.replace existing id ()) s.local_recovery_skipped;
          let added =
            List.filter (fun id ->
              if Hashtbl.mem existing id then false
              else (Hashtbl.replace existing id (); true)) newly_skipped
          in
          let updated = s.local_recovery_skipped @ added in
          if added <> [] then
            Option.iter (fun save -> save updated) h.Types.save_local_recovery_skipped;
          updated
      in
      if recovered <> [] || newly_skipped <> [] then begin
        let local = s.local_graphs @ recovered in
        let remote =
          List.filter (fun (g : Api.api_graph) -> g.origin = Api.Remote) s.available_graphs
        in
        let available_graphs = Api.merge_graph_catalogs ~local ~remote in
        session.Types.state :=
          { !(session.state) with local_graphs = local; local_recovery_skipped; available_graphs };
        if recovered <> [] then
          Option.iter (fun save -> save (Api.catalog_body_of_graphs local)) h.Types.save_local_graphs
      end;
      graph_catalog_snapshot session)
  | "createSyncGraph" ->
    Rpc.create_sync_graph s.config payload h.send
      h.Types.ensure_user_keys
      h.Types.provision_graph_key
      (fun config encrypted ->
        Rpc.upload_initial_graph_snapshot config encrypted
          h.encrypt_title h.upload_file h.cleanup_file)
      (fun config -> discover_graphs session config)
      (fun config ->
        session.Types.state :=
          {
            !(session.state) with
            accepted_server_t = None;
            config = Some config;
          };
        snapshot_visible session)
  | "selectGraph" -> select_graph session payload
  | "ensureJournal" -> ensure_journal session payload
  | "setJournalTitleFormat" ->
    with_object "setJournalTitleFormat" payload "A date format is required"
      (fun _ fields -> set_journal_title_format session fields)
  | "selectPage" -> select_page session payload
  | "documentTitles" -> document_titles session payload
  | "hydrateOutlinerRows" -> hydrate_outliner_rows session payload
  | "queryBlock" ->
    (match payload, query_db session with
     | Some uuid, Some db -> success session (Rpc.json_object ["query",
         Option.value ~default:`Null (query_for session db uuid)])
     | None, _ -> Rpc.failure "invalid_params" "A query block UUID is required"
     | _, None -> Rpc.failure "graph_unavailable" "No graph is open")
  | "resultRows" ->
    (match payload, query_db session with
     | Some payload, Some db ->
       (try
         let input = Json.from_string payload in
         let member name = function `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields) | _ -> `Null in
         let required name = match member name input with `String value when value <> "" -> value | _ -> invalid_arg ("Missing " ^ name) in
         let integer name default = match member name input with `Int value -> value | _ -> default in
         let graph = member "graphId" input in
         if graph <> `Null && graph <> Option.fold ~none:`Null ~some:(fun c -> `String c.Api.graph_id) (state session).config
         then Rpc.failure "stale_graph" "The active graph changed. Reopen the editor"
         else
           let owner = required "ownerUuid" and feature = required "featureType" and view_uuid = required "viewUuid" in
           let window = {Result_view.view_uuid = Some view_uuid; offset = max 0 (integer "offset" 0);
             limit = min 64 (max 1 (integer "limit" 12))} in
           let search = match member "input" input with `String value -> value | _ -> "" in
           match Result_view.render ~cache:session.result_view_cache ~input:search ~include_values:false ~window db ~owner ~feature
             ~encode_block:(result_block_encoder session db) with
           | Error message -> Rpc.failure "invalid_view" message
           | Ok result -> (match member "views" result with
             | `List [view] -> Rpc.success (Rpc.with_node_icons (node_icon session) (with_local_assets session
               (`Assoc ["isQueryPatch", `Bool true; "resultRows", `Assoc ["key", `String (required "key"); "view", view]])))
             | _ -> Rpc.failure "invalid_view" "This view is unavailable")
       with error -> Rpc.failure "invalid_view" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "propertyValues" ->
    (match payload, query_db session with
     | Some payload, Some db ->
       (try
         let input = Json.from_string payload in
         let member name = function `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields) | _ -> `Null in
         let required name json = match member name json with `String value when value <> "" -> value | _ -> invalid_arg ("Missing " ^ name) in
         let key = required "key" input and owner = required "ownerUuid" input
           and attr = required "attr" input in
         let graph = member "graphId" input in
         if graph <> `Null && graph <> Option.fold ~none:`Null ~some:(fun c -> `String c.Api.graph_id) (state session).config
         then Rpc.failure "stale_graph" "The active graph changed. Reopen the editor"
         else
           let column = if member "mode" input = `String "taskDates" then
             Journal_task_dates.values db (Journal_task_dates.targets db
               (Json.Util.to_list (member "targets" input)))
           else if member "mode" input = `String "taskReminder" then
             `Assoc ["targets", `List [`Assoc (Task_reminders.reminder_details db owner)]]
           else if member "mode" input = `String "filter" then
             Result_view.filter_values db ~owner ~feature:(required "featureType" input) ~attr
           else if attr = "block/title" || attr = "block/tags" || String.starts_with ~prefix:"user.property/" attr
             || String.starts_with ~prefix:"logseq.property/" attr then
             Result_view.property_json db ~owner ~attr ~encode_block:(result_block_encoder session db)
           else invalid_arg "This property is unavailable" in
           Rpc.success (`Assoc ["isQueryPatch", `Bool true; "propertyValues", `Assoc ["key", `String key; "column", column]])
       with error -> Rpc.failure "invalid_property" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "nodeProperties" ->
    (match payload, query_db session with
     | Some owner, Some db -> (match Node_property.render db ~owner ~encode_block:(result_block_encoder session db) with
         | Ok value -> success session (`Assoc ["nodeProperties", value])
         | Error message -> Rpc.failure "invalid_property" message)
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "collaboration" ->
    (match payload, collaboration_identity session, query_db session with
     | Some payload, Some (graph, actor), Some db ->
       (try
          let open Yojson.Basic.Util in
          let input = Json.from_string payload in
          let str key = member key input |> to_string in
          let reply () = success session (`Assoc ["isCollaborationPatch", `Bool true]) in
          if str "graphId" <> graph then Rpc.failure "stale_graph" "The active graph changed"
          else
            let target = str "target" in
            match str "action" with
            | "open" ->
              session.Types.discussion := Some (graph, target);
              reply ()
            | "close" ->
              if !(session.Types.discussion) = Some (graph, target) then session.discussion := None;
              reply ()
            | ("comment" | "reaction") as action ->
              (match editing_cursor session with
               | Error (code, message) -> Rpc.failure code message
               | Ok cursor ->
                 let uuid = fresh_squuid () and created_at = now_ms () in
                 let intent = if action = "comment" then
                   let targets = match member "targets" input with
                     | `Null -> [target] | value -> List.map to_string (to_list value) in
                   let reply_to = member "replyTo" input |> to_string_option in
                   Ops.Add_comment {targets; thread = fresh_squuid (); reply_to; uuid;
                     text = String.trim (str "text"); created_at}
                 else
                   let emoji = str "emoji" in
                   let active = Collaboration.own_reactions db ~target ~actor ~emoji = [] in
                   Ops.Set_reaction {target; actor; uuid; emoji; active; created_at} in
                 stage_result session (fresh_squuid ()) cursor intent)
            | _ -> Rpc.failure "invalid_collaboration" "Unknown discussion action"
        with Yojson.Json_error _ | Yojson.Basic.Util.Type_error _ ->
          Rpc.failure "invalid_collaboration" "Invalid discussion request")
     | _ -> Rpc.failure "graph_unavailable" "Open a signed-in graph to use discussions")
  | "pdfAnnotation" ->
    (match payload, query_db session, (state session).config with
     | Some payload, Some db, Some config ->
       (try
         let input = Json.from_string payload in
         let get key = match input with `Assoc fields -> Option.value ~default:`Null (List.assoc_opt key fields) | _ -> `Null in
         let text = function `String value -> value | _ -> "" in
         let asset_uuid = text (get "assetUuid") in
         let respond ?snapshot () =
           match query_db session with
           | None -> Rpc.failure "graph_unavailable" "No graph is open"
           | Some current -> (match Pdf_annotation.read current ~asset_uuid with
             | Error message -> Rpc.failure "invalid_pdf_annotation" message
             | Ok (`Assoc fields) ->
               session.Types.pdf_workspace := Some (config.graph_id, asset_uuid, current);
               let pdf = `Assoc (("graphId", `String config.graph_id) :: fields) in
               (match snapshot with
                | None -> Rpc.success (`Assoc ["isPdfPatch", `Bool true; "pdfWorkspace", pdf])
                | Some body -> (match Json.from_string body with
                  | `Assoc envelope ->
                    (match List.assoc_opt "result" envelope with
                     | Some (`Assoc fields) -> Json.to_string (`Assoc
                       (("result", `Assoc (("pdfWorkspace", pdf) :: List.remove_assoc "pdfWorkspace" fields)) :: List.remove_assoc "result" envelope))
                     | _ -> body)
                  | _ -> body))
             | Ok _ -> assert false) in
         if get "graphId" <> `String config.graph_id then
           Rpc.failure "stale_graph" "The active graph changed. Reopen the PDF"
         else if get "action" = `String "close" then begin
           (match !(session.Types.pdf_workspace) with
            | Some (graph_id, watched_asset, _) when graph_id = config.graph_id && watched_asset = asset_uuid ->
              session.pdf_workspace := None
            | _ -> ());
           Rpc.success (`Assoc ["isPdfPatch", `Bool true])
         end
         else if get "action" = `String "load" then respond ()
         else (match editing_cursor session with
           | Error (code, message) -> Rpc.failure code message
           | Ok cursor -> (match Pdf_annotation.mutation db ~now:(now_ms ()) input with
             | Error message -> Rpc.failure "invalid_pdf_annotation" message
             | Ok None -> respond ()
             | Ok (Some intent) -> respond ~snapshot:(stage_result session (fresh_squuid ()) cursor intent) ()))
       with error -> Rpc.failure "invalid_pdf_annotation" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "nodeProperty" ->
    (match payload, query_db session with
     | Some payload, Some db ->
       (try
         let input = Json.from_string payload in
         let requested_graph = match input with `Assoc fields -> List.assoc_opt "graphId" fields | _ -> None in
         let same_graph = match requested_graph, (state session).config with
           | None, _ -> true
           | Some (`String graph), Some config -> graph = config.Api.graph_id
           | _ -> false in
         if not same_graph then Rpc.failure "stale_graph" "The active graph changed. Reopen the editor"
         else if Json.Util.member "action" input = `String "setTaskReminder" then
           dispatch session "setTaskReminder" (Some payload)
         else if Json.Util.member "action" input = `String "refreshJournalTasks" then (
           let day = `Int (Model.journal_day_for_ms (now_ms ())) in
           if Json.Util.member "day" input = day then
             ignore (journal_tasks_projection ~force:true session);
           snapshot_visible session)
         else if Json.Util.member "action" input = `String "saveTaskDates" then (
           match editing_cursor session with
           | Error (code, message) -> Rpc.failure code message
           | Ok cursor ->
             let intent = Journal_task_dates.mutation db ~now:(now_ms ()) input in
             let flush = match Json.Util.member "editingUuid" input, (state session).outliner_state.editing with
               | `Null, _ -> Ok ()
               | `String uuid, Some editing when editing.uuid = uuid ->
                 let response = dispatch_outliner_event session {|{"type":"saveEditing"}|} in
                 (match Json.Util.member "ok" (Json.from_string response) with
                  | `Bool true -> Ok ()
                  | _ -> Error response)
               | _ -> Error (Rpc.failure "stale_editor" "The active block changed. Reopen Task dates") in
             (match flush, intent with
              | Error response, _ -> response
              | Ok (), None -> snapshot_visible session
              | Ok (), Some intent ->
                let after_stage () =
                  let current = state session in
                  let disclosed = match Json.Util.member "agendaDisclosedGroups" input with
                    | `Null -> Json.Util.member "agendaCollapsedSections" input
                    | groups -> groups in
                  match disclosed, Json.Util.member "editingUuid" input,
                        current.outliner_state.editing, Json.Util.member "tasksView" input with
                  | `List groups, `String uuid, Some editing, (`Assoc _ as view) when editing.uuid = uuid ->
                    let boolean key = Json.Util.member key view = `Bool true in
                    let visible =
                      match Json.Util.member "section" view with
                      | `String ("today" | "upcoming" | "all" as section) ->
                        Option.exists (fun (_, projection) ->
                          Journal_task_dates.projection_task_is_visible projection ~section
                            ~disclosed_groups:(List.filter_map (function `String key -> Some key | _ -> None) groups)
                            ~group_by_page:(boolean "groupByPage") ~show_completed:(boolean "showCompleted")
                            ~show_past:(boolean "showPast") uuid) (journal_tasks_projection session)
                      | _ -> false in
                    if not visible then session.state := {current with
                      outliner_state = {current.outliner_state with editing = None; autocomplete = None}}
                  | _ -> () in
                stage_result_with ~after_stage session (fresh_squuid ()) cursor intent))
         else match editing_cursor session with
         | Error (code, message) -> Rpc.failure code message
         | Ok cursor when Yojson.Basic.Util.member "action" input = `String "editText" ->
           let uuid, intent = Result_view.begin_text_edit db ~now:(now_ms ()) ~fresh_uuid:fresh_squuid input in
           let staged = match intent with
             | Some intent -> stage_result session (fresh_squuid ()) cursor intent
             | None -> snapshot_visible session in
           if Yojson.Basic.Util.member "ok" (Json.from_string staged) <> `Bool true then staged
           else dispatch_outliner_event session (Json.to_string (`Assoc ["type", `String "tapBlock"; "uuid", `String uuid]))
         | Ok cursor -> (match Node_property.mutation db ~now:(now_ms ()) ~fresh_uuid:fresh_squuid input with
             | Ok intent -> stage_result session (fresh_squuid ()) cursor intent
             | Error message -> Rpc.failure "invalid_property" message)
        with
        | Invalid_argument message -> Rpc.failure "invalid_property" message
        | error -> Rpc.failure "invalid_property" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "resultViews" ->
    (match payload, query_db session with
     | Some payload, Some db ->
       (try let json = Json.from_string payload in
         let string key = match json with `Assoc fields ->
           (match List.assoc_opt key fields with Some (`String s) -> s | _ -> "") | _ -> "" in
         (match Result_view.render ~input:(string "input") db ~owner:(string "ownerUuid")
           ~feature:(string "featureType") ~encode_block:Rpc.block_json with
          | Ok value -> success session value
          | Error message -> Rpc.failure "invalid_view" message)
        with error -> Rpc.failure "invalid_view" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "resultView" ->
    (match payload, query_db session with
     | Some payload, Some db ->
       (try
         let input = Json.from_string payload in
         let get name = match input with `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields) | _ -> `Null in
         if get "action" = `String "setExpanded" then (
           match get "ownerUuid", get "featureType", get "expanded" with
           | `String uuid, `String "query-result", `Bool expanded when Query_block.is_query db uuid ->
             let key = query_expansion_key session uuid in
             let current = state session in
             session.Types.state := {current with expanded_queries =
               (if expanded then Outliner.Sset.add else Outliner.Sset.remove) key current.expanded_queries};
             Rpc.success (Rpc.with_node_icons (node_icon session) (`Assoc [
               "isQueryPatch", `Bool true; "queryOwnerUuid", `String uuid;
               "selectedGraphId", (match current.config with
                 | Some config -> `String config.Api.graph_id | None -> `Null);
               "query", (match query_projection session db uuid with
                 | Some (`Assoc fields) when expanded -> `Assoc (List.remove_assoc "rows" fields)
                 | Some value -> value | None -> `Null)]))
           | _ -> Rpc.failure "invalid_query" "A query block and expansion state are required")
         else match editing_cursor session with
           | Error (code, message) -> Rpc.failure code message
           | Ok cursor ->
             (match Result_view.mutation db ~now:(now_ms ()) ~fresh_uuid:fresh_squuid input with
              | Ok intent -> stage_result session (fresh_squuid ()) cursor intent
              | Error message -> Rpc.failure "invalid_view" message)
        with error -> Rpc.failure "invalid_view" (Printexc.to_string error))
     | _ -> Rpc.failure "graph_unavailable" "No graph is open")
  | "cachedImageGallery" ->
    (match payload with Some uuid -> cached_image_gallery session uuid
     | None -> Rpc.failure "invalid_params" "An image UUID is required")
  | "prepareAssetDownload" ->
    with_object action payload "Asset metadata is required" (fun _input fields -> graph_asset session fields false)
  | "cacheDownloadedAsset" ->
    with_object action payload "Asset download is required" (fun _input fields -> graph_asset session fields true)
  | "loadPageReferences" ->
    (match payload with
     | None -> Rpc.failure "invalid_params" "A page UUID is required"
     | Some uuid ->
       So.load_page_references session uuid;
       let blocks = So.references_for_node session uuid in
       success session (Rpc.json_object [
         "isReferencePatch", `Bool true; "referenceUuid", `String uuid;
         "selectedGraphId", (match (state session).config with
           | Some config -> `String config.Api.graph_id | None -> `Null);
         "referenceBlocks", reference_blocks_json session (state session).outliner_state Rpc.visible_block_json blocks]))
  | "openNode" ->
    with_object action payload "openNode requires a node id"
      (fun _input fields -> open_node session fields)
  | "closeNode" ->
    pop_node_route session;
    snapshot_visible session
  | "clearSelectedPage" ->
    clear_node_navigation session;
    session.Types.state :=
      { !(session.state) with selected_sidebar_page = None };
    reset_outliner session;
    snapshot_visible session
  | "loadOlderJournals" ->
    (match h.Types.load_older_journals with
     | Some load -> load ()
     | None -> ());
    snapshot_visible session
  | "loadSidebar" -> sidebar_snapshot session
  | "loadFlashcards" ->
    let now =
      match payload with
      | Some value ->
        (match int_of_string_opt value with
         | Some now -> now
         | None -> now_ms ())
      | None -> now_ms ()
    in
    let resume = (state session).flashcards <> [] in
    if not resume then
      session.Types.state := {(state session) with flashcard_decks =
        {(flashcard_deck_state session) with practice_remaining = None; completed = false}};
    reload_flashcards ~resume session now;
    debug
      ("loadFlashcards count="
       ^ string_of_int (List.length (state session).flashcards)
       ^ " now=" ^ string_of_int now);
    snapshot_visible session
  | "flashcardDeck" -> object_action (fun _ fields -> flashcard_deck_action session fields)
  | "reviewFlashcard" ->
    Rpc.review_flashcard payload h.Types.graph_review_flashcard now_ms
      (fun now uuid ->
        let had_cards = (state session).flashcards <> [] in
        let decks = flashcard_deck_state session in
        session.Types.state := {(state session) with flashcard_decks =
          {decks with practice_remaining = Option.map (List.filter ((<>) uuid)) decks.practice_remaining}};
        if (state session).config <> None then
          restore_semantic_queue session;
        reload_flashcards session now;
        let decks = flashcard_deck_state session in
        session.Types.state := {(state session) with flashcard_decks =
          {decks with completed = had_cards && (state session).flashcards = [] && decks.error = None}};
        snapshot_visible session)
  | "setPageFavorite" ->
    Rpc.set_page_favorite payload h.Types.graph_set_page_favorite
      (s.config <> None) now_ms
      (fun () ->
        if (state session).config <> None then
          restore_semantic_queue session;
        sidebar_snapshot session)
  | "deletePage" ->
    Rpc.delete_page payload h.Types.graph_delete_page
      (s.config <> None) now_ms
      (fun () ->
        if (state session).config <> None then
          restore_semantic_queue session;
        refresh_retained_search session;
        snapshot_visible session)
  | "unlockGraph" ->
    (match (s.config, h.Types.unlock_graph, payload) with
     | Some config, Some unlock, Some password ->
       if selected_graph_is_encrypted session then
         match unlock config password with
         | Ok () -> snapshot_visible session
         | Error message -> Rpc.failure "graph_unlock_failed" message
       else snapshot_visible session
     | _ ->
       if s.config <> None && not (selected_graph_is_encrypted session)
       then snapshot_visible session
       else if h.unlock_graph = None then
         Rpc.failure "graph_unlock_unavailable"
           "Graph unlock is unavailable"
       else
         Rpc.failure "invalid_params"
           "unlockGraph requires a selected graph and password")
  | "importSnapshot" ->
    let forced, graph_id, generation = match payload with
      | Some body -> (try
          let input = Yojson.Basic.from_string body in
          (Yojson.Basic.Util.member "forceSnapshot" input = `Bool true,
           Yojson.Basic.Util.member "graphId" input, Yojson.Basic.Util.member "generation" input)
        with _ -> (false, `Null, `Null))
      | None -> (false, `Null, `Null) in
    let graph_changed = match s.config, graph_id with
      | Some config, `String id -> id <> config.Api.graph_id
      | _ -> false in
    let stale_generation = match generation with `Int value -> value <> s.bootstrap_generation | _ -> false in
    if graph_changed || stale_generation then
      Rpc.failure "graph_changed" "The graph operation changed during snapshot download"
    else if forced && sync_transport_editing session then
      Rpc.failure "snapshot_deferred" "Snapshot import waits for editing to finish"
    else
      let graph_snapshot_recovery = forced && match s.active_graph_id with
        | Some id -> graph_id = `String id
        | None -> false in
      Rpc.import_snapshot payload h.Types.import_snapshot
        (fun payload -> switch_graph_model ~preserve_navigation:graph_snapshot_recovery session payload)
        (fun () -> sidebar_snapshot ~graph_snapshot_recovery session)
  | "closeGraph" -> object_action (fun _ fields ->
    match Rpc.required_string fields "graphId", h.Types.close_graph with
    | Ok graph_id, Some close ->
      (match close graph_id with
       | Error message -> Rpc.failure "graph_close_failed" message
       | Ok () ->
         Journal_task_dates.remove_cached_graph session.journal_tasks graph_id;
         if s.active_graph_id = Some graph_id
            || Option.exists (fun (config : Api.api_config) -> config.graph_id = graph_id) s.config
         then begin
           cancel_pending_sync session;
           let empty = Types.create_session h in
           session.state := { (state empty) with
             config = Option.map (fun (config : Api.api_config) ->
               { config with graph_id = ""; graph_name = None }) s.config;
             local_graphs = s.local_graphs;
             local_recovery_skipped = s.local_recovery_skipped;
             available_graphs = s.available_graphs;
             bootstrap_generation = s.bootstrap_generation + 1;
             next_pending_request_id = s.next_pending_request_id;
             outliner_revision = s.outliner_revision + 1 };
           Hashtbl.clear session.reference_cache;
           Hashtbl.clear session.collapsed_nodes;
           session.reference_generation := None;
           session.pdf_workspace := None
         end;
         snapshot_visible session)
    | Error message, _ -> Rpc.failure "invalid_params" message
    | _, None -> Rpc.failure "graph_close_unavailable" "Graph close is unavailable")
  | "removeLocalGraph" -> object_action (fun _ fields ->
    match Rpc.required_string fields "graphId" with
    | Error message -> Rpc.failure "invalid_params" message
    | Ok graph_id ->
      let local =
        List.filter (fun (graph : Api.api_graph) -> graph.id <> graph_id) s.local_graphs
      in
      if List.length local <> List.length s.local_graphs then begin
        let remote =
          List.filter (fun (graph : Api.api_graph) -> graph.origin = Api.Remote) s.available_graphs
        in
        let available_graphs = Api.merge_graph_catalogs ~local ~remote in
        session.Types.state := { !(session.state) with local_graphs = local; available_graphs };
        Option.iter (fun save -> save (Api.catalog_body_of_graphs local)) h.Types.save_local_graphs
      end;
      graph_catalog_snapshot session)
  | "openGraph" ->
    Rpc.open_graph payload h.Types.open_graph
      (fun payload -> switch_graph_model session payload)
      (fun () -> snapshot_visible session)
  | "startWebSocket" ->
    session.Types.state := { !(session.state) with sync_connected = true };
    snapshot_visible session
  | "applySyncEvent" ->
    Rpc.apply_sync_event payload h.Types.apply_sync_event (fun () ->
        reconcile_authoritative_blocks session;
        snapshot_visible session)
  | "stopWebSocket" ->
    session.Types.state := { !(session.state) with sync_connected = false };
    snapshot_visible session
  | "searchNodes" | "searchNodesPage" ->
    let query, offset, journal_day = if action = "searchNodes" then Option.value ~default:"" payload, 0, None
      else match payload with
        | None -> "", -1, None
        | Some payload -> (try
          let json = Yojson.Basic.from_string payload in
          let query = Yojson.Basic.Util.member "query" json |> Yojson.Basic.Util.to_string in
          let offset = Yojson.Basic.Util.member "offset" json |> Yojson.Basic.Util.to_int in
          let journal_day = if offset = 0 then
            (match Yojson.Basic.Util.member "journalDay" json with `Int day -> Some day | _ -> None)
            else s.search_journal_day in
          query, offset, journal_day with _ -> "", -1, None) in
    let valid = offset = 0 || (offset = s.search_result_count && query = s.search_query) in
    let found, has_more =
      if not valid || String_kit.is_blank query then [], false
      else search_page session ?journal_day ~offset ~limit:search_result_page_size query in
    if valid then session.Types.state :=
      { !(session.state) with search_query = query; search_journal_day = journal_day; search_has_more = has_more;
        search_result_pages = (if offset = 0 then [found] else found :: s.search_result_pages);
        search_result_count = offset + List.length found };
    if h.Types.outliner_projection_limit = None then snapshot_visible session
    else success session (Rpc.json_object ["isSearchPatch", `Bool true;
      "selectedGraphId", (match (state session).config with Some config -> `String config.Api.graph_id | None -> `Null);
      "searchQuery", `String query; "searchOffset", `Int offset; "searchHasMore", `Bool has_more;
      "searchResults", Rpc.json_list (List.map (search_hit_json (query_db session)) found)])
  | "maintainSearchIndex" -> object_action (fun _ fields ->
    match Rpc.required_string fields "graphId" with
    | Ok graph_id ->
      let ready = match s.config, h.Types.graph_maintain_search_index with
        | Some config, Some maintain when config.Api.graph_id = graph_id -> maintain graph_id
        | _ -> false in
      success session (`Assoc ["searchIndexReady", `Bool ready])
    | Error message -> Rpc.failure "invalid_search_maintenance" message)
  | "maintainStorage" ->
    let collected =
      match h.Types.graph_maintain_storage with
      | Some maintain -> maintain ()
      | None -> false
    in
    success session (`Assoc ["storageCollected", `Bool collected])
  | "composerTags" -> composer_tags session
  | "composerReferences" -> object_action (fun _ fields -> composer_references session fields)
  | "sendTagged" -> object_action (send_tagged session)
  | "send" -> send_message session payload
  | "sendTask" -> object_action (send_task session)
  | "addAsset" ->
    let asset_fields = lazy (match payload with
      | Some raw -> (try match Json.from_string raw with `Assoc fields -> fields | _ -> [] with _ -> [])
      | None -> []) in
    let asset_field key = List.assoc_opt key (Lazy.force asset_fields) in
    let graph_available = match asset_field "graphId" with
      | None | Some `Null -> true
      | Some (`String graph) -> Option.is_some (shortcut_capture_db session graph)
      | _ -> false in
    if not graph_available then Rpc.failure "capture_failed" "The selected graph is unavailable" else
    let prepare_view () =
      let before = outliner_context session in
      let previous = (state session).outliner_state in
      fun () ->
        if selected_graph_is_local_only session then
          reconcile_authoritative_blocks session;
        let s = state session in
        if s.selected_sidebar_page = None && s.node_routes = [] then
          structural_outliner_patch false session before previous
            (outliner_context session)
        else snapshot_visible session
    in
    let target uuid =
      match Outliner.find_block (outliner_context session) uuid with
      | Some _ as found -> found
      | None when h.graph_db = None -> Model.read_block s.model uuid
      | None ->
        Option.bind h.graph_node_destination (fun locate ->
          Option.bind (locate uuid) (fun (page, _) ->
            Outliner.find_block (So.asset_page_context session page.Model.uuid) uuid)) in
    let order_after_target (target : Model.block) previous_uuid =
      let context = So.asset_page_context session target.page_id in
      let anchor = match Option.bind previous_uuid (Outliner.find_block context) with
        | Some previous when previous.is_asset && previous.page_id = target.page_id
            && previous.parent_id = target.parent_id -> previous
        | _ -> target in
      Fractional_order.between anchor.order (Outliner_effects.next_order context anchor) in
    let stage () =
      if (state session).config = None then None else
      Option.map (fun stage operation ->
        match asset_field "tags" with
        | None -> stage operation
        | Some tags ->
          let ( let* ) = Result.bind in
          let uuid = match operation.Ops.intent with Ops.Create_asset asset -> asset.uuid | _ -> "" in
          let* intent = prepare_capture_tags session uuid tags operation (now_ms ()) in
          let* () = stage operation in
          stage {operation with Ops.operation_id = fresh_squuid (); state = Ops.Queued; intent})
        (host session).Types.stage_operation
    in
    let can_replace_target uuid = match Option.bind h.graph_db (fun load -> load ()) with
      | None -> true
      | Some db -> (match Datascript.entid db "block/uuid" (Datascript.Uuid uuid) with
        | None -> false
        | Some eid -> Seq.is_empty (Datascript_value.datoms_by_ref db Datascript.Aevt "block/parent" eid)
          && Graph_read.value db eid "block/name" = None
          && Graph_read.value db eid "logseq.property/deleted-at" = None) in
    Rpc.add_asset ~prepare_file:h.import_asset_file ~can_replace_target ~order_after_target
      payload s.model now_ms target prepare_view
      (fun order block ->
        Pump.asset_datoms_operation ?order session block Ops.Applied |> Result.map
          (fun (operation : Ops.pending_operation) ->
            match operation.intent, asset_field "copiedNumbered" with
            | Ops.Create_asset asset, Some (`Bool numbered) ->
              let numbering = Some (if numbered then `Numbered (fresh_squuid ()) else `Bullet) in
              {operation with intent = Ops.Create_asset {asset with numbering}}
            | _ -> operation))
      stage
  | "addChildBlock" ->
    Rpc.add_child_block payload s.model now_ms
      (fun () ->
        ((state session).config, projection_server_t session))
      (child_context session)
      (fun _config operation -> enqueue_semantic session operation)
      fresh_squuid (fun () -> snapshot_visible session)
  | "beginPendingSync" ->
    let revision = s.model.revision in
    (match s.config with
     | Some config when not (Option.exists ((<>) config.Api.graph_id) s.active_graph_id) ->
       (match resolve_graph config with
        | Ok config -> begin_pending_sync session config
        | Error _ -> ())
     | _ -> ());
    (* Request preparation can mark blocks failed. Publish those changes if it did. *)
    if (state session).model.revision = revision then pending_sync_patch session
    else snapshot_visible session
  | "completePendingSync" ->
    (match payload with
     | Some payload ->
       let semantic = s.semantic_active <> None in
       (match complete_pending_sync session payload with
        | Ok () ->
          if semantic && h.Types.apply_sync_event = None then pending_sync_patch session
          else if semantic then begin
            reconcile_authoritative_blocks session;
            snapshot_visible session
          end
          else snapshot_visible session
        | Error message ->
          Rpc.failure "invalid_pending_sync_completion" message)
     | None ->
       Rpc.failure "invalid_params"
         "completePendingSync requires a JSON payload")
  | "cancelPendingSync" ->
    cancel_pending_sync session;
    snapshot_visible session
  | "clearRelated" ->
    session.Types.state := { !(session.state) with related_blocks = [] };
    snapshot_visible session
  | "updateBlockStatus" -> object_action (update_block_status session)
  | "updateBlock" -> object_action (update_block session)
  | "splitBlock" ->
    object_action (fun _input fields -> split_block session fields)
  | "mergeBackward" ->
    object_action (fun _input fields -> merge_backward session fields)
  | "moveBlocks" -> object_action (move_blocks session)
  | "deleteBlocks" -> object_action (delete_blocks session)
  | "deleteBlock" ->
    object_action (fun _input fields -> delete_block session fields)
  | "select" ->
    (match payload with
     | Some uuid ->
       (match Model.select s.model uuid with
        | Ok () -> snapshot_visible session
        | Error message -> Rpc.failure "unknown_block" message)
     | None ->
       Rpc.failure "invalid_params" "select requires a block uuid")
  | "clearSelection" ->
    Model.clear_selection s.model;
    snapshot_visible session
  | _ -> Rpc.failure "unknown_action" ("unknown action: " ^ action)

let call session request =
  Rpc.call
    (fun () -> snapshot_visible session)
    (fun action payload -> dispatch session action payload)
    request
