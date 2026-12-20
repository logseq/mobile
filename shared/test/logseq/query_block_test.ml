open Test_util
module Ds = Datascript
module Json = Yojson.Basic
module Session = Rpc_session
module Types = Session_types

let owner = "10000000-0000-4000-8000-000000000001"
let definition = "10000000-0000-4000-8000-000000000002"
let page = "10000000-0000-4000-8000-000000000003"
let alpha = "10000000-0000-4000-8000-000000000004"
let beta = "10000000-0000-4000-8000-000000000005"
let project = "10000000-0000-4000-8000-000000000006"
let member = Rpc_test.member
let items name json = match member name json with `List xs -> xs | _ -> []
let ref_uuid uuid = Ds.Lookup_ref ("block/uuid", Ds.Uuid uuid)
let put uuid attr value = Ds.Add (ref_uuid uuid, attr, value)

let fixture source =
  let db = match Graph_bootstrap.database "query-tests" false (fun s -> Ok s) with
    | Ok db -> db | Error message -> fail message in
  let schema = ("user.property/score", {Storage_codec.default_schema_attr with
    Ds.indexed = true; value_type = Some Ds.NumberType}) :: db.Ds.schema in
  let db = {db with Ds.schema} in
  let add_entity uuid title = [Ds.Add (Ds.Entity_id (900000 + int_of_string (String.sub uuid 24 12)), "block/uuid", Ds.Uuid uuid);
    put uuid "block/title" (Ds.String title)] in
  let block uuid title order = add_entity uuid title @ [
    put uuid "block/page" (Ds.Ref_to (ref_uuid page));
    put uuid "block/parent" (Ds.Ref_to (ref_uuid page));
    put uuid "block/order" (Ds.String order)] in
  Ds.db_with (add_entity page "Workspace" @ [put page "block/name" (Ds.String "workspace")]
    @ [Ds.Add (Ds.Entity_id 900010, "db/ident", Ds.Keyword "user.property/score");
       Ds.Add (Ds.Entity_id 900010, "block/title", Ds.String "Score");
       Ds.Add (Ds.Entity_id 900010, "block/tags", Ds.Ref_to (Ds.Ident "logseq.class/Property"))]
    @ add_entity project "Project" @ [put project "block/name" (Ds.String "project");
       put project "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Tag"))]
    @ block owner "My query" "a0" @ [
      put owner "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Query"));
      put owner "logseq.property/query" (Ds.Ref_to (ref_uuid definition))]
    @ block definition source "a1"
    @ block alpha "Alpha **result**" "a2" @ [
      put alpha "block/tags" (Ds.Ref_to (ref_uuid project));
      put alpha "block/refs" (Ds.Ref_to (ref_uuid project));
      put alpha "user.property/score" (Ds.Int64 2L)]
    @ block beta "Beta result" "a3" @ [put beta "user.property/score" (Ds.Int64 1L)]) db

let make_session ?(limit = None) db =
  let db = ref db in
  let blocks () = Graph_read.blocks_for_page (fun s -> Ok s) !db page in
  let session = Session.create_session {Session.default_options with
    outliner_projection_limit = limit;
    graph_blocks = Some (fun () -> Some (blocks ()));
    graph_page_blocks = Some (fun _ -> Some (blocks ()))} in
  let model = (Types.state session).model in
  model.Cache_model.db <- !db;
  let set_db value = db := value; model.db <- value; model.revision <- model.revision + 1 in
  session, set_db

let dispatch session action payload = Rpc_test.response_result (Rpc_test.dispatch_json session action payload)
let open_results session =
  ignore (Rpc_test.dispatch_json session "resultView" (Json.to_string (`Assoc [
    "ownerUuid", `String owner; "featureType", `String "query-result";
    "action", `String "setExpanded"; "expanded", `Bool true])))
let query session = member "query" (dispatch session "queryBlock" owner)
let query_source source = let session, _ = make_session (fixture source) in query session
let row_ids query = List.filter_map (fun row -> match member "uuid" (member "block" row) with
  | `String s -> Some s | _ -> None) (items "rows" query) |> List.sort compare
let cells query = List.concat_map (fun row -> items "cells" row) (items "rows" query)
let expect_ids source expected =
  let result = query_source source in
  check_eq ~msg:(Json.to_string result) (member "error" result) `Null;
  check_eq ~msg:source (row_ids result) (List.sort compare expected)

let simple_queries () =
  List.iter (fun source -> expect_ids source [alpha])
    ["#Project"; "[[Project]]"; "(and #Project (not \"Beta\"))";
     "(and (property :user.property/score 2) #Project)";
     "(or #Project \"not found\")"];
  expect_ids "(page Workspace)" [alpha; beta]

let advanced_queries () =
  expect_ids "{:query [:find (pull ?b [*]) :where [?b :user.property/score ?s] [(> ?s 1)]]}" [alpha];
  expect_ids "{:query [:find [?b ...] :where [?b :user.property/score ?s]]}" [alpha; beta];
  let result = query_source "{:query [:find (count ?b) :where [?b :user.property/score]]}" in
  check_eq (cells result) [`String "2"];
  let tuples = query_source "{:query [:find ?t ?s :where [?b :user.property/score ?s] [?b :block/title ?t]]}" in
  check_eq (List.length (items "rows" tuples)) 2;
  check (List.mem (`String "Alpha **result**") (cells tuples))

let contextual_inputs_and_rules () =
  expect_ids "{:query [:find (pull ?b [*]) :in $ ?p :where [?p-e :block/name ?p] [?b :block/page ?p-e] [?b :user.property/score]] :inputs [:query-page]}" [alpha; beta];
  expect_ids "{:query [:find (pull ?b [*]) :in $ ?p :where [?p-e :block/name ?p] [?b :block/page ?p-e] [?b :user.property/score]] :inputs [:current-page]}" [alpha; beta];
  expect_ids "{:query [:find (pull ?b [*]) :in $ % :where (scored ?b)] :rules [[(scored ?b) [?b :user.property/score 2]]]}" [alpha];
  let today = Cache_model.journal_day_for_ms (Session_types.now_ms ()) in
  let result = query_source "{:query [:find ?day . :in $ ?day :where] :inputs [:today]}" in
  check_eq (cells result) [`String (string_of_int today)]

let transforms () =
  expect_ids "{:query [:find (pull ?b [*]) :where [?b :user.property/score]] :result-transform (fn [rows] (take 1 (sort-by :user.property/score rows)))}" [beta];
  let result = query_source "{:query [:find ?s :where [?b :user.property/score ?s]] :result-transform (fn [rows] (map (fn [row] [(inc (first row))]) rows))}" in
  check_eq (List.sort compare (cells result)) [`String "2"; `String "3"]

let invalid_and_empty_queries () =
  List.iter (fun source -> let q = query_source source in
    check ~msg:("expected a query-local error: " ^ source)
      (match member "error" q with `String s -> s <> "" | _ -> false))
    ["(and"; "(unknown-operator foo)"; "{:query [:find ?x :where (missing ?x)]}";
     "{:query [:find ?x :where] :view (fn [x] [:div x])}";
     "{:query [:find ?x :where] :result-transform (fn [rows] (unknown-fn rows))}"];
  check_eq (items "rows" (query_source "#Missing")) [];
  check_eq (member "error" (query_source "")) `Null

let missing_definition_is_isolated () =
  let db = fixture "#Project" in
  let missing = Ds.db_with [Ds.RetractEntity (ref_uuid definition)] db in
  let session, _ = make_session missing in
  let q = query session in
  check (match member "error" q with `String _ -> true | _ -> false);
  let ordinary = member "query" (dispatch session "queryBlock" alpha) in
  check_eq ordinary `Null

let filters_recursive_and_hidden_results () =
  let db = fixture ("{:query [:find (pull ?b [*]) :where [?p :block/uuid #uuid \"" ^ page ^ "\"] [?b :block/page ?p]]}") in
  let db = Ds.db_with [put beta "logseq.property/hide?" (Ds.Bool true)] db in
  let session, _ = make_session db in
  let q = query session in
  check_eq ~msg:(Json.to_string q) (row_ids q) [alpha]

let live_updates_and_hydration () =
  let db = fixture "#Project" in
  let session, set_db = make_session ~limit:(Some 1) db in
  open_results session;
  let snapshot () = Rpc_test.response_result (Json.from_string (Session.snapshot_visible session)) in
  let owner_block response = List.find (fun b -> member "uuid" b = `String owner) (items "blocks" response) in
  check_eq (row_ids (member "query" (owner_block (snapshot ())))) [alpha];
  let db = Ds.db_with [put beta "block/tags" (Ds.Ref_to (ref_uuid project));
    put beta "block/refs" (Ds.Ref_to (ref_uuid project))] db in
  set_db db;
  let q = member "query" (owner_block (snapshot ())) in
  check_eq ~msg:(Json.to_string q) (row_ids q) [alpha; beta];
  let hydrated = dispatch session "hydrateOutlinerRows" (Json.to_string (`List [`String owner])) in
  check_eq (row_ids (member "query" (List.hd (items "hydratedBlocks" hydrated)))) [alpha; beta];
  set_db (Ds.db_with [put definition "block/title" (Ds.String "\"Beta\"")] db);
  check_eq (row_ids (query session)) [beta]

let query_result_block uuid title = `Assoc ["uuid", `String uuid; "title", `String title;
  "pageId", `String page; "markup", `List [`Assoc ["type", `String "text"; "text", `String title]]]

let ui_response ?(collapsed = false) ?(rows = []) ?(error = `Null) () =
  let q = `Assoc ["kind", `String "simple"; "source", `String "#Project";
    "rows", `List rows; "error", error] in
  let block = match query_result_block owner "My query" with `Assoc fields -> `Assoc (("query", q) :: fields) | x -> x in
  Json.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
    "selectedGraphId", `String "test-graph"; "graphName", `String "Query graph";
    "outlinerRows", `List [`Assoc ["block", block; "depth", `Int 0;
      "hasChildren", `Bool false; "isCollapsed", `Bool collapsed]]]])

let with_ui backend response f =
  let app = App.create (backend ()) in
  Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app)) (fun () ->
    App_test.start app;
    (match Response_snapshot.decode_response response with
     | Error message -> fail message
     | Ok projection -> App_test.send app (Model.ApplyCoreSnapshot projection));
    App_test.flush app;
    f app)

let ui_results_and_navigation () =
  List.iter (fun backend ->
    with_ui backend (ui_response ~rows:[`Assoc ["block", query_result_block alpha "Alpha result"]] ()) (fun app ->
      let runtime = Lui_app.runtime app in
      let root = Lui_app.root_node app in
      let result = App_test.descendant_with_identifier runtime root ("query.result." ^ owner ^ ".0") in
      check ~msg:"query result is mounted on both native hosts" (result <> -1);
      let rendered = App_test.descendant_with_identifier runtime result ("outliner.block." ^ alpha) in
      check ~msg:"results reuse the full block row" (rendered <> -1);
      let native = App_test.descendant_with_extension runtime app rendered "outliner-block-row" in
      if native <> -1 then
        App_test.dispatch app (Lui_protocol.ExtensionEvent (native, "outliner-block-row", "open-node",
          Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue alpha)))
      else App_test.dispatch app (Lui_protocol.Press
        (App_test.descendant_with_identifier runtime rendered ("button.outliner.zoom." ^ alpha ^ ".Alpha result")));
      App_test.flush app;
      check ~msg:"result navigation targets its block"
        (List.exists (function Model.OpenAppNodeEffect (_, uuid) -> uuid = alpha | _ -> false)
           ((App.model app).pending_effects @ (App.model app).in_flight_effects))))
    [App_test.ios_backend; App_test.kotlin_backend]

let ui_states_and_disclosure () =
  let find app suffix = App_test.descendant_with_identifier (Lui_app.runtime app)
    (Lui_app.root_node app) ("query." ^ suffix ^ "." ^ owner) in
  List.iter (fun backend ->
    with_ui backend (ui_response ()) (fun app -> check (find app "empty" <> -1));
    with_ui backend (ui_response ~error:(`String "Invalid query") ())
      (fun app ->
        check_eq (find app "error") (-1);
        check (List.mem "Invalid query" (App_test.reported_errors (App.model app))));
    with_ui backend (ui_response ~collapsed:true ()) (fun app -> check_eq (find app "empty") (-1));
    let rows = List.init 25 (fun i -> `Assoc ["cells", `List [`String (string_of_int i)]]) in
    with_ui backend (ui_response ~rows ()) (fun app ->
      let more = find app "more" in
      check ~msg:"large results initially mount a bounded slice" (more <> -1);
      App_test.dispatch app (Lui_protocol.Press more); App_test.flush app;
      check_eq ~msg:"show more reveals the remaining results" (find app "more") (-1);
      let fold = find app "toggle" in
      check (fold <> -1);
      check_eq ~msg:"expanded results use the block disclosure icon"
        (App_test.property_string (Lui_app.runtime app) (find app "disclosure") Lui_protocol.IconName) "app:disclosure-down";
      App_test.dispatch app (Lui_protocol.Press fold); App_test.flush app;
      check_eq ~msg:"collapsed results use the block disclosure icon"
        (App_test.property_string (Lui_app.runtime app) (find app "disclosure") Lui_protocol.IconName) "app:disclosure-right";
      check_eq (find app "rows") (-1)))
    [App_test.ios_backend; App_test.kotlin_backend]

let task_priority_and_date_queries () =
  let db = fixture "(and (task Todo) (priority High))" in
  let db = Ds.db_with [
    put alpha "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Task"));
    put alpha "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.todo"));
    put alpha "logseq.property/priority" (Ds.Ref_to (Ds.Ident "logseq.property/priority.high"))] db in
  let session, set_db = make_session db in
  check_eq ~msg:(Json.to_string (query session)) (row_ids (query session)) [alpha];
  let today = Cache_model.journal_day_for_ms (Types.now_ms ()) in
  let db = Ds.db_with [put page "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Journal"));
    put page "block/journal-day" (Ds.Int64 (Int64.of_int today));
    put definition "block/title" (Ds.String "(between today today)")] db in
  set_db db;
  check_eq (row_ids (query session)) [alpha; beta]

let projected_database_is_authoritative_for_queries () =
  Graph_runtime_test.with_store (fun path ->
    let db = fixture "\"Beta\"" in
    let conn = Ds.conn_from_db db in
    let runtime = Graph_runtime.create path 42 conn {Graph_runtime.default_options with auto_create_today = false} in
    let session = Session.create_session {Session.default_options with
      graph_db = Some (fun () -> Some (Graph_runtime.db runtime));
      graph_blocks = Some (fun () -> Some (Graph_runtime.blocks_for_page runtime page))} in
    check_eq (row_ids (query session)) [beta];
    let operation = {Pending_ops.operation_id = "query-edit"; base_t = 42; state = Pending_ops.Queued;
      intent = Pending_ops.Save_title {uuid = beta; expected_title = "Beta result"; title = "Gamma result"}} in
    check_ok (Graph_runtime.stage runtime operation);
    check_eq ~msg:"queries see pending edits instead of the confirmed DB" (row_ids (query session)) [];
    check_eq (Graph_read.string_value (Graph_read.value (Ds.conn_db conn)
      (Option.get (Ds.entid db "block/uuid" (Ds.Uuid beta))) "block/title")) (Some "Beta result");
    ignore (Ds.transact_conn conn [put alpha "block/title" (Ds.String "Beta from remote")]);
    Graph_runtime.rebase runtime 43 [] [alpha];
    check_eq ~msg:"remote changes re-evaluate over the remaining pending projection" (row_ids (query session)) [alpha];
    Graph_runtime_test.cleanup_store path)

let invalid_advanced_options_are_rejected () =
  List.iter (fun option ->
    let q = query_source ("{:query [:find ?b :where [?b :user.property/score]] " ^ option ^ "}") in
    check ~msg:("invalid query options: " ^ option ^ " -> " ^ Json.to_string q)
      (match member "error" q with `String _ -> true | _ -> false))
    [":inputs \"invalid\""; ":rules \"invalid\""; ":remove-block-children? \"invalid\""]

let query_results_do_not_recurse () =
  let db = fixture "(page Workspace)" in
  let db = Ds.db_with [put beta "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Query"));
    put beta "logseq.property/query" (Ds.Ref_to (ref_uuid definition))] db in
  let session, _ = make_session db in
  open_results session;
  let response = Rpc_test.response_result (Json.from_string (Session.snapshot_visible session)) in
  let block = List.find (fun b -> member "uuid" b = `String owner) (items "blocks" response) in
  let results = items "rows" (member "query" block) in
  check_eq (List.length results) 2;
  List.iter (fun row -> check_eq (member "query" (member "block" row)) `Null) results

let result_body_taps_edit_blocks () =
  List.iter (fun backend ->
    with_ui backend (ui_response ~rows:[`Assoc ["block", query_result_block alpha "Alpha result"]] ()) (fun app ->
      let runtime = Lui_app.runtime app in
      let result = App_test.descendant_with_identifier runtime (Lui_app.root_node app) ("query.result." ^ owner ^ ".0") in
      let native = App_test.descendant_with_extension runtime app result "outliner-block-row" in
      let content, extension = if native <> -1 then native, "outliner-block-row" else
        App_test.descendant_with_extension runtime app result "outliner-block-content", "outliner-block-content" in
      check (content <> -1);
      App_test.dispatch app (Lui_protocol.ExtensionEvent (content, extension, "edit",
        Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue alpha)));
      App_test.flush app;
      check_eq (App.model app).outliner_editing None;
      check ~msg:"tapping result text uses the ordinary block editing pipeline"
        (List.exists (function Model.TapOutlinerBlockEffect (_, uuid) -> uuid = alpha | _ -> false)
          ((App.model app).pending_effects @ (App.model app).in_flight_effects))))
    [App_test.ios_backend; App_test.kotlin_backend]

let result_list_breadcrumbs_and_local_children () =
  let child = query_result_block beta "Child result" in
  let block = match query_result_block alpha "Parent result" with
    | `Assoc fields -> `Assoc (("children", `List [child]) ::
        ("breadcrumbs", `List [`Assoc ["uuid", `String page; "title", `String "Workspace"]]) :: fields)
    | x -> x in
  List.iter (fun backend ->
    with_ui backend (ui_response ~rows:[`Assoc ["block", block]] ()) (fun app ->
      let runtime = Lui_app.runtime app in
      let root = Lui_app.root_node app in
      let result = App_test.descendant_with_identifier runtime root ("query.result." ^ owner ^ ".0") in
      check ~msg:"list rows show native navigable breadcrumbs"
        (App_test.descendant_with_identifier runtime result "breadcrumb.related-blocks" <> -1);
      let find uuid = App_test.descendant_with_identifier runtime result ("outliner.block." ^ uuid) in
      check (find alpha <> -1);
      check_eq ~msg:"children start folded" (find beta) (-1);
      let toggle () =
        let native = App_test.descendant_with_extension runtime app (find alpha) "outliner-block-row" in
        if native <> -1 then App_test.dispatch app (Lui_protocol.ExtensionEvent
          (native, "outliner-block-row", "collapse",
            Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue alpha)))
        else App_test.dispatch app (Lui_protocol.Press
          (App_test.descendant_with_identifier runtime (find alpha) ("button.outliner.collapse." ^ alpha)));
        App_test.flush app in
      toggle ();
      check ~msg:"expansion reveals full child blocks" (find beta <> -1);
      check ~msg:"result folding does not change source outline folding"
        (not (List.exists (function Model.ToggleOutlinerCollapsedEffect _ -> true | _ -> false)
          ((App.model app).pending_effects @ (App.model app).in_flight_effects)));
      toggle ();
      check_eq (find beta) (-1))) [App_test.ios_backend; App_test.kotlin_backend]

let cross_page_session ?(task = false) () =
  let other = "10000000-0000-4000-8000-000000000007" in
  let db = fixture "#Project" in
  let db = Ds.db_with [Ds.Add (Ds.Entity_id 900007, "block/uuid", Ds.Uuid other);
    put other "block/title" (Ds.String "Other page"); put other "block/name" (Ds.String "other page");
    put alpha "block/page" (Ds.Ref_to (ref_uuid other));
    put alpha "block/parent" (Ds.Ref_to (ref_uuid other));
    put beta "block/page" (Ds.Ref_to (ref_uuid other));
    put beta "block/parent" (Ds.Ref_to (ref_uuid alpha))] db in
  let db = if task then Ds.db_with [put alpha "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Task"))] db else db in
  let session = Session.create_session {Session.default_options with
    load_graph_catalog = Some (fun () -> Some Rpc_test.plain_graph_catalog);
    graph_db = Some (fun () -> Some db);
    graph_blocks = Some (fun () -> Some (Graph_read.blocks_for_page (fun s -> Ok s) db page));
    graph_page_blocks = Some (fun uuid -> Some (Graph_read.blocks_for_page (fun s -> Ok s) db uuid))} in
  let session = Rpc_test.configure_plain_session session in
  open_results session;
  session

let cross_page_result_actions () =
  let session = cross_page_session () in
  let event fields = Rpc_test.outliner_event session (Json.to_string (`Assoc fields)) in
  ignore (event ["type", `String "longPressBlock"; "uuid", `String alpha]);
  let copied = event ["type", `String "toolbar"; "action", `String "copy"] in
  check ~msg:"select bar copies the actual result from another page"
    (List.exists (fun command ->
      if member "type" command <> `String "setClipboardBlocks" then false else
      match member "text" command with
      | `String payload ->
        let payload = Json.from_string payload in
        let markdown = match member "plainText" payload with `String text -> text | _ -> "" in
        String_kit.index_of ~sub:"- Alpha **result**" ~start:0 markdown <> None
        && String_kit.index_of ~sub:"\t- Beta result" ~start:0 markdown <> None
      | _ -> false)
      (items "outlinerCommands" copied));
  let edited = event ["type", `String "tapBlock"; "uuid", `String alpha] in
  check_eq ~msg:"result editing resolves blocks outside the visible page"
    (member "uuid" (member "editing" (member "outlinerState" edited))) (`String alpha);
  let response = Rpc_test.response_result (Json.from_string (Session.snapshot_visible session)) in
  check ~msg:"loading result action targets does not duplicate them into the main outline"
    (not (List.exists (fun row -> member "uuid" (member "block" row) = `String alpha) (items "outlinerRows" response)));
  let owner = List.find (fun block -> member "uuid" block = `String owner) (items "blocks" response) in
  let result = List.hd (items "rows" (member "query" owner)) in
  check_eq ~msg:"result trees include nonmatching children"
    (List.map (member "uuid") (items "children" (member "block" result))) [`String beta]

let cross_page_task_result_shows_editor_dates () =
  List.iter (fun backend ->
    let session = cross_page_session ~task:true () in
    ignore (Rpc_test.outliner_block_event session "tapBlock" alpha);
    with_ui backend (Session.snapshot_visible session) (fun app ->
      let model = App.model app in
      check (not (List.exists (fun (row : Model.outline_row) -> row.row_uuid = alpha) model.outliner_rows));
      let find = App_test.descendant_with_identifier (Lui_app.runtime app) (Lui_app.root_node app) in
      List.iter (fun field -> check (find ("button.outliner.editor." ^ field) <> -1)) ["scheduled"; "deadline"]))
    [App_test.ios_backend; App_test.kotlin_backend]

let result_selection_toolbar () =
  List.iter (fun backend ->
    let session = cross_page_session () in
    with_ui backend (Session.snapshot_visible session) (fun app ->
      let runtime = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier runtime (Lui_app.root_node app) id in
      let result = find ("query.result." ^ owner ^ ".0") in
      check ~msg:"real session query result is visible" (result <> -1);
      let native = App_test.descendant_with_extension runtime app result "outliner-block-row" in
      if native <> -1 then App_test.dispatch app (Lui_protocol.ExtensionEvent
        (native, "outliner-block-row", "long-press",
          Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue alpha)))
      else App_test.dispatch app (Lui_protocol.ExtensionEvent
        (App_test.descendant_with_extension runtime app result "outliner-block-content",
          "outliner-block-content", "drag-start",
          Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue alpha)));
      App_test.flush app;
      check ~msg:"result long press enters normal selection"
        (List.exists (function Model.LongPressOutlinerBlockEffect (_, uuid) -> uuid = alpha | _ -> false)
          ((App.model app).pending_effects @ (App.model app).in_flight_effects));
      let response = Json.to_string (Rpc_test.dispatch_json session "outlinerEvent"
        (Json.to_string (`Assoc ["type", `String "longPressBlock"; "uuid", `String alpha]))) in
      (match Response_snapshot.decode_response response with
       | Error message -> fail message
       | Ok projection -> App_test.send app (Model.ApplyCoreSnapshot projection));
      App_test.flush app;
      check ~msg:"selecting a result displays the shared select bar" (find "toolbar.outliner.selection" <> -1);
      check ~msg:"selected result uses full block selection styling"
        (App_test.property_bool runtime (find ("outliner.block." ^ alpha)) Lui_protocol.Selected);
      App_test.dispatch app (Lui_protocol.Press (find "button.outliner.selection.copy"));
      App_test.flush app;
      check (List.exists (function Model.OutlinerToolbarEffect (_, "copy") -> true | _ -> false)
        ((App.model app).pending_effects @ (App.model app).in_flight_effects))))
    [App_test.ios_backend; App_test.kotlin_backend]

let interactive_patches_refresh_query_results () =
  let db = fixture "\"Beta\"" in
  let session, set_db = make_session db in
  open_results session;
  let before = match Response_snapshot.decode_response (Session.snapshot_visible session) with
    | Ok value -> Model.update (Model.initial ()) (Model.ApplyCoreSnapshot value)
    | Error message -> fail message in
  let row_query model =
    let row = List.find (fun row -> row.Model.row_uuid = owner) model.Model.outliner_rows in
    Json.from_string row.query_json in
  check_eq (row_ids (row_query before)) [beta];
  set_db (Ds.db_with [put beta "block/title" (Ds.String "Gamma result")] db);
  let patch = Session.outliner_patch session (Session.outliner_context session) [beta] in
  let after = match Response_snapshot.decode_response patch with
    | Ok value -> Model.update before (Model.ApplyCoreSnapshot value)
    | Error message -> fail message in
  check_eq ~msg:"editing another row must update the query without reopening its page"
    (row_ids (row_query after)) []

let current_query_children_remain_visible () =
  let db = fixture "(page Workspace)" in
  let db = Ds.db_with [put alpha "block/parent" (Ds.Ref_to (ref_uuid owner))] db in
  let session, set_db = make_session db in
  check_eq ~msg:"excluding the owner must not exclude its matching children" (row_ids (query session)) [alpha; beta];
  let db = Ds.db_with [put beta "block/parent" (Ds.Ref_to (ref_uuid alpha))] db in
  set_db db;
  check_eq (row_ids (query session)) [alpha];
  set_db (Ds.db_with [put definition "block/title" (Ds.String "{:query (page Workspace) :remove-block-children? false}")] db);
  check_eq (row_ids (query session)) [alpha; beta]

let collapsed_queries_do_not_evaluate_until_opened () =
  let session, set_db = make_session (fixture "{:query [:find ?x :where (unsupported ?x)]}") in
  ignore (Rpc_test.configure_plain_session session);
  let current () =
    let response = Session.snapshot_visible session |> Json.from_string |> Rpc_test.response_result in
    let block = List.find (fun b -> member "uuid" b = `String owner) (items "blocks" response) in
    member "query" block in
  let folded = current () in
  check_eq ~msg:"query results start collapsed" (member "expanded" folded) (`Bool false);
  check_eq ~msg:"collapsed queries do not evaluate invalid query definitions" (member "error" folded) `Null;
  check_eq (items "rows" folded) [];
  let expand value = Rpc_test.dispatch_json session "resultView" (Json.to_string (`Assoc [
    "ownerUuid", `String owner; "featureType", `String "query-result";
    "action", `String "setExpanded"; "expanded", `Bool value])) in
  let opened = expand true in
  check_eq (member "ok" opened) (`Bool true);
  check ~msg:"query errors are evaluated only on explicit expansion" (match member "error" (current ()) with `String _ -> true | _ -> false);
  ignore (expand false);
  set_db (fixture "#Project");
  check_eq (member "expanded" (current ())) (`Bool false);
  check_eq (items "rows" (current ())) [];
  ignore (expand true);
  check_eq ~msg:"reopening evaluates the current graph rather than stale results" (row_ids (current ())) [alpha];
  List.iter (fun backend ->
    ignore (expand false);
    with_ui backend (Session.snapshot_visible session) (fun app ->
      let runtime = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier runtime (Lui_app.root_node app) id in
      let block = find ("outliner.block." ^ owner) in
      check ~msg:"folding results preserves the ordinary query block" (block <> -1);
      let native = App_test.descendant_with_extension runtime app block "outliner-block-row" in
      let content = if native <> -1 then native else
        App_test.descendant_with_extension runtime app block "outliner-block-content" in
      check ~msg:"the query owner keeps the normal block renderer" (content <> -1);
      check_eq (find ("query.result." ^ owner ^ ".0")) (-1);
      App_test.dispatch app (Lui_protocol.Press (find ("query.toggle." ^ owner))); App_test.flush app;
      check ~msg:"expanding requests results through the core boundary"
        (List.exists (function Model.ResultViewEffect (_, id, payload) -> id = owner &&
          member "action" (Json.from_string payload) = `String "setExpanded" | _ -> false)
          (App.model app).pending_effects))) [App_test.ios_backend; App_test.kotlin_backend]

let results_disclosure_executes_real_session () =
  List.iter (fun backend ->
    List.iter (fun source ->
      let session, _ = make_session (fixture source) in
      ignore (Rpc_test.configure_plain_session session);
      List.iter (fun zoom ->
        ignore (dispatch session "resultView" (Json.to_string (`Assoc ["ownerUuid", `String owner;
          "featureType", `String "query-result"; "action", `String "setExpanded"; "expanded", `Bool false])));
        if zoom then ignore (dispatch session "openNode" (Json.to_string (`Assoc ["uuid", `String owner])));
        with_ui backend (Session.snapshot_visible session) (fun app ->
          let runtime = Lui_app.runtime app in
          let find id = App_test.descendant_with_identifier runtime (Lui_app.root_node app) id in
          let toggle () =
            let button = find ("query.toggle." ^ owner) in
            check ~msg:"the query disclosure remains reachable" (button <> -1);
            App_test.dispatch app (Lui_protocol.Press button);
            App_test.flush app;
            let eff = List.find (function Model.ResultViewEffect _ -> true | _ -> false)
              (App.model app).pending_effects in
            let id = Model.effect_id eff in
            App_test.send app (Model.DequeueEffect id);
            let response = Core_effect_test.execute session "result-view"
              ["text", (match eff with Model.ResultViewEffect (_, _, payload) -> `String payload | _ -> assert false)] in
            check_eq ~msg:(Json.to_string response) (member "ok" response) (`Bool true);
            App_test.send app (Model.ResolveEffect (id, true, Json.to_string response));
            (match Response_snapshot.decode_response (Json.to_string response) with
             | Ok projection -> App_test.send app (Model.ApplyCoreSnapshot projection)
             | Error message -> fail message);
            App_test.flush app in
          check_eq (find ("query.result." ^ owner ^ ".0")) (-1);
          toggle ();
          check ~msg:("real query results must mount after expansion: " ^ source)
            (find ("query.result." ^ owner ^ ".0") <> -1);
          toggle ();
          check_eq ~msg:"folded results unmount after a real core response"
            (find ("query.result." ^ owner ^ ".0")) (-1);
          toggle ();
          check ~msg:"queries can run again after folding"
            (find ("query.result." ^ owner ^ ".0") <> -1))) [false; true])
      ["#Project"; "{:query [:find (pull ?b [*]) :where [?b :user.property/score ?s] [(> ?s 1)]]}"])
    [App_test.ios_backend; App_test.kotlin_backend]

let result_encoding_reads_subtrees_without_hydrating_page_siblings () =
  let db = fixture "#Project" in
  let siblings = List.init 5_000 Fun.id |> List.concat_map (fun index ->
    let id = Ds.Entity_id (1_000_000 + index) in
    [Ds.Add (id, "block/uuid", Ds.Uuid (Printf.sprintf "30000000-0000-4000-8000-%012d" index));
     Ds.Add (id, "block/title", Ds.String ("Unrelated sibling " ^ string_of_int index));
     Ds.Add (id, "block/page", Ds.Ref_to (ref_uuid page));
     Ds.Add (id, "block/parent", Ds.Ref_to (ref_uuid page))]) in
  let db = Ds.db_with (put beta "block/parent" (Ds.Ref_to (ref_uuid alpha)) :: siblings) db in
  let storage = Ds.memory_storage () in
  let snapshot = match Graph_bootstrap.snapshot_rows db with Ok rows -> rows | Error error -> fail error in
  storage.Ds.storage_store (List.map (fun (row : Snapshot.snapshot_row) ->
    string_of_int row.addr, Storage_codec.decode row.addresses row.content) snapshot);
  let reads = ref 0 in
  let counted = {storage with Ds.storage_restore = (fun address ->
    incr reads; storage.storage_restore address)} in
  let db = match Ds.restore counted with Some db -> db | None -> fail "missing restored query db" in
  let session = Session.create_session {Session.default_options with graph_db = Some (fun () -> Some db)} in
  reads := 0;
  let result = query session in
  check_eq (row_ids result) [alpha];
  let block = member "block" (List.hd (items "rows" result)) in
  check_eq ~msg:"nonmatching children remain available under the result"
    (List.map (member "uuid") (items "children" block)) [`String beta];
  check ~msg:(Printf.sprintf "encoding one result must not hydrate 5k unrelated siblings (%d storage reads)" !reads)
    (!reads < 300)

let reference_query_keeps_bound_values_indexed value expected () =
  let source = Printf.sprintf "(property :user.property/assignee %S)" value in
  let db = fixture source in
  let attr = "user.property/assignee" in
  let db = {db with Ds.schema = (attr, {Storage_codec.default_schema_attr with
    Ds.cardinality = Ds.Many; value_type = Some Ds.RefType}) :: db.schema} in
  let extras = List.init 5_000 (fun index ->
    Ds.Add (Ds.Entity_id (1_000_000 + index), "block/title", Ds.String ("Unrelated title " ^ string_of_int index))) in
  let db = Ds.db_with ([
    Ds.Add (Ds.Entity_id 920000, "db/ident", Ds.Keyword attr);
    Ds.Add (Ds.Entity_id 920000, "db/cardinality", Ds.Keyword "db.cardinality/many");
    Ds.Add (Ds.Entity_id 920000, "db/valueType", Ds.Keyword "db.type/ref");
    Ds.Add (Ds.Entity_id 920000, "logseq.property/type", Ds.Keyword "node");
    Ds.Add (Ds.Entity_id 920000, "block/tags", Ds.Ref_to (Ds.Ident "logseq.class/Property"));
    Ds.Add (Ds.Entity_id 920001, "block/title", Ds.String "Alice");
    Ds.Add (Ds.Entity_id 920002, "block/title", Ds.String "Bob");
    put alpha attr (Ds.Ref 920001); put alpha attr (Ds.Ref 920002);
    put beta attr (Ds.Ref 920002)] @ extras) db in
  let storage = Ds.memory_storage () in
  let snapshot = match Graph_bootstrap.snapshot_rows db with Ok rows -> rows | Error error -> fail error in
  storage.Ds.storage_store (List.map (fun (row : Snapshot.snapshot_row) ->
    string_of_int row.addr, Storage_codec.decode row.addresses row.content) snapshot);
  let reads = ref 0 in
  let counted = {storage with Ds.storage_restore = (fun address ->
    incr reads; storage.storage_restore address)} in
  let db = Option.get (Ds.restore counted) in
  reads := 0;
  let rows = Option.get (Dev_query.Db_query_dsl.execute_query db source {
    opt_cards = false; opt_block_attrs = Some "[:db/id]";
    opt_current_page_title = None; opt_today_day = None}) in
  let ids = List.filter_map (function
    | [Ds.Result_pull entity] -> Some entity.Ds.pulled_id | _ -> None) rows in
  check_eq (List.sort Int.compare ids)
    (List.map (fun uuid -> Option.get (Ds.entid db "block/uuid" (Ds.Uuid uuid))) expected |> List.sort Int.compare);
  check ~msg:(Printf.sprintf "bound reference values must not scan 5k unrelated titles (%d storage reads)" !reads)
    (!reads < 100)

let disclosure_only_projects_its_query () =
  let db = fixture "#Project" in
  let reads = ref 0 in
  let blocks () = incr reads; Graph_read.blocks_for_page (fun text -> Ok text) db page in
  let session = Session.create_session {Session.default_options with
    graph_db = Some (fun () -> Some db); graph_blocks = Some (fun () -> Some (blocks ()))} in
  ignore (Rpc_test.configure_plain_session session);
  List.iter (fun expanded ->
    reads := 0;
    let response = dispatch session "resultView" (Json.to_string (`Assoc [
      "ownerUuid", `String owner; "featureType", `String "query-result";
      "action", `String "setExpanded"; "expanded", `Bool expanded])) in
    check_eq ~msg:"query disclosure must not reload the surrounding page" !reads 0;
    check_eq ~msg:"query disclosure returns a dedicated patch" (member "isQueryPatch" response) (`Bool true);
    check_eq (member "queryOwnerUuid" response) (`String owner);
    check_eq (member "expanded" (member "query" response)) (`Bool expanded);
    List.iter (fun field -> check_eq ~msg:("query patches omit " ^ field) (member field response) `Null)
      ["blocks"; "outlinerRows"; "nodeRoutes"];
    if expanded then (
      check_eq ~msg:"the query patch carries result rows only once" (member "rows" (member "query" response)) `Null;
      check_eq (row_ids (List.hd (items "views" (member "query" response)))) [alpha])
    else check_eq (items "rows" (member "query" response)) []) [true; false; true]

let query_patch_preserves_page_and_editing () =
  let root = Rpc_test.response_result (Json.from_string (ui_response ())) in
  let response = Json.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
    "selectedGraphId", `String "test-graph"; "outlinerRows", member "outlinerRows" root;
    "nodeRoutes", `List [`Assoc ["uuid", `String owner; "outlinerRows", member "outlinerRows" root]]]]) in
  let before = match Response_snapshot.decode_response response with
    | Ok projection -> Model.update (Model.initial ()) (Model.ApplyCoreSnapshot projection)
    | Error message -> fail message in
  let before = {before with Model.outliner_editing = Some {editing_uuid = alpha;
    editing_is_task = None;
    editing_title = "Unsaved local draft"; caret_utf16_offset = 3}} in
  let patch graph expanded = Json.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
    "isQueryPatch", `Bool true; "selectedGraphId", graph;
    "queryOwnerUuid", `String owner; "query", `Assoc ["expanded", `Bool expanded;
      "ownerUuid", `String owner; "featureType", `String "query-result"; "rows", `List []; "views", `List []]]]) in
  let apply current body = match Response_snapshot.decode_response body with
    | Ok projection -> Model.update current (Model.ApplyCoreSnapshot projection)
    | Error message -> fail message in
  let after = apply before (patch (`String "test-graph") true) in
  check_eq ~msg:"query patches retain local editing" after.outliner_editing before.outliner_editing;
  check_eq (List.map (fun (row : Model.outline_row) -> row.row_uuid) after.outliner_rows)
    (List.map (fun (row : Model.outline_row) -> row.row_uuid) before.outliner_rows);
  check_eq (List.map (fun (route : Model.node_projection) -> route.node_uuid) after.node_routes) [owner];
  check ~msg:"query patches update the zoomed owner" (List.exists (fun (row : Model.outline_row) ->
    row.row_uuid = owner && member "expanded" (Json.from_string row.query_json) = `Bool true) after.outliner_rows);
  let stale = apply after (patch (`String "other-graph") false) in
  check_eq ~msg:"query patches from another graph are ignored" stale after

let disclosure_does_not_reparse_unchanged_results () =
  let rows = List.init 400 (fun index -> `Assoc [
    "block", query_result_block (Printf.sprintf "result-%d" index) ("Result " ^ string_of_int index);
    "properties", `List [`Assoc ["attr", `String "user.property/Notes"; "text", `String (String.make 4096 'x')]]]) in
  let query = `Assoc ["ownerUuid", `String owner; "featureType", `String "query-result";
    "expanded", `Bool true; "rows", `List rows; "views", `List [`Assoc [
      "uuid", `String (owner ^ ":default"); "name", `String "All"; "type", `String "list";
      "columns", `List []; "rows", `List rows]]] in
  let response = Json.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
    "selectedGraphId", `String "test-graph"; "graphName", `String "Query graph";
    "outlinerRows", `List [`Assoc ["depth", `Int 0; "block", `Assoc [
      "uuid", `String owner; "title", `String "Large query"; "pageId", `String page; "query", query]]]]]) in
  List.iter (fun backend -> with_ui backend response (fun app ->
    let runtime = Lui_app.runtime app in
    let find id = App_test.descendant_with_identifier runtime (Lui_app.root_node app) id in
    check (find ("query.result." ^ owner ^ ".0") <> -1);
    let allocated operation = let before = Gc.allocated_bytes () in operation (); Gc.allocated_bytes () -. before in
    let cost = allocated (fun () ->
      App_test.dispatch app (Lui_protocol.Press (find ("query.toggle." ^ owner))); App_test.flush app) in
    check ~msg:(Printf.sprintf "disclosure must not reparse megabytes of unchanged results (allocated %.1f MB)" (cost /. 1e6))
      (cost < 4e6);
    check ~msg:"results remain available until the expansion response" (find ("query.result." ^ owner ^ ".0") <> -1)))
    [App_test.ios_backend; App_test.kotlin_backend]

let tapped_caret_survives_the_core_boundary () =
  let db = Ds.db_with [put alpha "block/title" (Ds.String "Hello 👋 world")] (fixture "#Project") in
  let session, _ = make_session db in
  ignore (Rpc_test.configure_plain_session session);
  List.iter (fun (caret, expected) ->
    let result = dispatch session "outlinerEvent" (Json.to_string (`Assoc [
      "type", `String "tapBlock"; "uuid", `String alpha; "caretUTF16Offset", `Int caret])) in
    check_eq ~msg:"native tap positions survive into the editor draft"
      (member "caretUTF16Offset" (member "editing" (member "outlinerState" result))) (`Int expected))
    [0, 0; 3, 3; 8, 8; -1, 0; 999, 14]

let tapped_caret_resolves_reference_lengths () =
  List.iter (fun (source, expected) ->
    let title = source ^ " after" in
    let db = Ds.db_with [put alpha "block/title" (Ds.String title)] (fixture "#Project") in
    let session, _ = make_session db in
    ignore (Rpc_test.configure_plain_session session);
    let result = dispatch session "outlinerEvent" (Json.to_string (`Assoc [
      "type", `String "tapBlock"; "uuid", `String alpha;
      "caretUTF16Offset", `Int (String.length source + 2)])) in
    check_eq ~msg:"reference UUIDs resolve before positioning the editor caret"
      (member "caretUTF16Offset" (member "editing" (member "outlinerState" result))) (`Int expected))
    [("[[" ^ project ^ "]]", 13); ("#[[" ^ project ^ "]]", 10)]

let contains text fragment =
  try ignore (Str.search_forward (Str.regexp_string fragment) text 0); true with Not_found -> false

let embedded = "10000000-0000-4000-8000-000000000007"
let nested_embed = "10000000-0000-4000-8000-000000000008"
let note = "10000000-0000-4000-8000-000000000009"

let embedded_fixture source =
  Ds.db_with [
    Ds.Add (Ds.Entity_id 900007, "block/uuid", Ds.Uuid embedded);
    put embedded "block/title" (Ds.String "");
    put embedded "block/link" (Ds.Ref_to (ref_uuid owner));
    put embedded "block/page" (Ds.Ref_to (ref_uuid page));
    put embedded "block/parent" (Ds.Ref_to (ref_uuid page));
    put embedded "block/order" (Ds.String "a4");
    put definition "block/parent" (Ds.Ref_to (ref_uuid owner));
    put definition "logseq.property.code/lang" (Ds.String "clojure");
    Ds.Add (Ds.Entity_id 900009, "block/uuid", Ds.Uuid note);
    put note "block/title" (Ds.String "Ordinary child code");
    put note "logseq.property.code/lang" (Ds.String "clojure");
    put note "block/page" (Ds.Ref_to (ref_uuid page));
    put note "block/parent" (Ds.Ref_to (ref_uuid owner));
    put note "block/order" (Ds.String "a2")] (fixture source)

let expand_query session uuid expanded =
  dispatch session "resultView" (Json.to_string (`Assoc [
    "ownerUuid", `String uuid; "featureType", `String "query-result";
    "action", `String "setExpanded"; "expanded", `Bool expanded]))

let embedded_queries_execute_and_render () =
  List.iter (fun (source, expected) ->
    let session, _ = make_session (embedded_fixture source) in
    ignore (Rpc_test.configure_plain_session session);
    let q = member "query" (dispatch session "queryBlock" embedded) in
    check_eq ~msg:(Json.to_string q) (row_ids q) expected;
    check_eq (member "error" q) `Null;
    let patch = expand_query session embedded true in
    check_eq (member "queryOwnerUuid" patch) (`String embedded);
    check_eq (member "ownerUuid" (member "query" patch)) (`String embedded);
    let response = Json.from_string (Session.snapshot_visible session) |> Rpc_test.response_result in
    let block = List.find (fun b -> member "uuid" b = `String embedded) (items "blocks" response) in
    check_eq (row_ids (member "query" block)) expected;
    let markup = Json.to_string (member "markup" block) in
    check ~msg:"embedded queries must not display their definition as code"
      (not (contains markup source));
    let children = items "embedChildren" block in
    check_eq ~msg:"query definitions are omitted from the embedded outline"
      (List.map (member "uuid") children) [`String note];
    check ~msg:"ordinary child code renders in its own row"
      (contains (Json.to_string (member "markup" (List.hd children))) "Ordinary child code");
    let collapsed = expand_query session embedded false in
    check_eq (member "expanded" (member "query" collapsed)) (`Bool false);
    List.iter (fun backend -> with_ui backend (Json.to_string (`Assoc ["ok", `Bool true; "result", response])) (fun app ->
      let runtime = Lui_app.runtime app in
      check ~msg:"embedded query results mount on both native hosts"
        (App_test.descendant_with_identifier runtime (Lui_app.root_node app)
          ("query.result." ^ embedded ^ ".0") <> -1)))
      [App_test.ios_backend; App_test.kotlin_backend])
    ["(property :user.property/score)", [alpha; beta];
     "{:query [:find (pull ?b [*]) :where [?b :user.property/score ?s] [(> ?s 1)]]}", [alpha]]

let embedded_query_context_and_interactive_updates () =
  let source = "{:query [:find ?p . :in $ ?p :where] :inputs [:current-page]}" in
  let destination = "10000000-0000-4000-8000-000000000011" in
  let db = Ds.db_with [
    Ds.Add (Ds.Entity_id 900011, "block/uuid", Ds.Uuid destination);
    put destination "block/title" (Ds.String "Journal");
    put destination "block/name" (Ds.String "journal");
    put embedded "block/page" (Ds.Ref_to (ref_uuid destination));
    put embedded "block/parent" (Ds.Ref_to (ref_uuid destination))] (embedded_fixture source) in
  let session, set_db = make_session db in
  let q () = member "query" (dispatch session "queryBlock" embedded) in
  check_eq (cells (q ())) [`String "journal"];
  set_db (Ds.db_with [put definition "block/title" (Ds.String
    "{:query [:find ?p . :in $ ?p :where] :inputs [:query-page]}")] db);
  check_eq (cells (q ())) [`String "workspace"];
  let db = embedded_fixture "\"Beta\"" in
  let session, set_db = make_session db in
  ignore (expand_query session embedded true);
  let before = match Response_snapshot.decode_response (Session.snapshot_visible session) with
    | Ok value -> Model.update (Model.initial ()) (Model.ApplyCoreSnapshot value)
    | Error message -> fail message in
  let row_query model =
    let row = List.find (fun row -> row.Model.row_uuid = embedded) model.Model.outliner_rows in
    Json.from_string row.query_json in
  check_eq (row_ids (row_query before)) [beta];
  set_db (Ds.db_with [put beta "block/title" (Ds.String "Gamma result")] db);
  let patch = Session.outliner_patch session (Session.outliner_context session) [beta] in
  let after = match Response_snapshot.decode_response patch with
    | Ok value -> Model.update before (Model.ApplyCoreSnapshot value)
    | Error message -> fail message in
  check_eq ~msg:"embedded results refresh when another row changes" (row_ids (row_query after)) []

let embedded_queries_follow_live_source_and_links () =
  let db = embedded_fixture "\"Beta\"" in
  let db = Ds.db_with [
    Ds.Add (Ds.Entity_id 900008, "block/uuid", Ds.Uuid nested_embed);
    put nested_embed "block/title" (Ds.String "");
    put nested_embed "block/link" (Ds.Ref_to (ref_uuid embedded));
    put nested_embed "block/page" (Ds.Ref_to (ref_uuid page));
    put nested_embed "block/parent" (Ds.Ref_to (ref_uuid page));
    put nested_embed "block/order" (Ds.String "a5")] db in
  let session, set_db = make_session ~limit:(Some 1) db in
  ignore (expand_query session nested_embed true);
  let q () = member "query" (dispatch session "queryBlock" nested_embed) in
  check_eq (row_ids (q ())) [beta];
  let owners = Query_block.owner_uuids db in
  check ~msg:"interactive refresh includes transitive embedded query owners"
    (List.mem embedded owners && List.mem nested_embed owners);
  let hydrated = dispatch session "hydrateOutlinerRows" (Json.to_string (`List [`String nested_embed])) in
  let block = List.hd (items "hydratedBlocks" hydrated) in
  check_eq (row_ids (member "query" block)) [beta];
  check_eq (member "embedSourceUuid" block) (`String owner);
  set_db (Ds.db_with [put definition "block/title" (Ds.String "#Project")] db);
  check_eq (row_ids (q ())) [alpha];
  let missing = Ds.db_with [Ds.RetractEntity (ref_uuid definition)] db in
  set_db missing;
  check ~msg:"missing embedded definitions produce a query-local error"
    (match member "error" (q ()) with `String _ -> true | _ -> false);
  let cycle = Ds.db_with [put owner "block/link" (Ds.Ref_to (ref_uuid nested_embed))] db in
  set_db cycle;
  check_eq ~msg:"cyclic embeds terminate without executing an unrelated query" (q ()) `Null;
  set_db (Ds.db_with [Ds.RetractEntity (ref_uuid owner)] db);
  check_eq ~msg:"missing embedded sources remain isolated" (q ()) `Null

let embedded_query_excludes_its_visible_instance source () =
  let journal = "10000000-0000-4000-8000-000000000011" in
  let db = Ds.db_with [
    Ds.Add (Ds.Entity_id 900011, "block/uuid", Ds.Uuid journal);
    put journal "block/title" (Ds.String "Journal");
    put journal "block/name" (Ds.String "journal");
    put embedded "block/title" (Ds.String "A self-matching embedded query");
    put embedded "block/page" (Ds.Ref_to (ref_uuid journal));
    put embedded "block/parent" (Ds.Ref_to (ref_uuid journal));
    put beta "block/page" (Ds.Ref_to (ref_uuid journal));
    put beta "block/parent" (Ds.Ref_to (ref_uuid journal))] (embedded_fixture source) in
  let session, _ = make_session db in
  let result = member "query" (dispatch session "queryBlock" embedded) in
  check_eq ~msg:(Json.to_string result) (member "error" result) `Null;
  check_eq ~msg:("the embed must be excluded before transforms: " ^ Json.to_string result)
    (row_ids result) [beta];
  let expanded = member "query" (expand_query session embedded true) in
  check_eq ~msg:"disclosure retains the embedded owner" (member "ownerUuid" expanded) (`String embedded);
  let view_rows = List.hd (items "views" expanded) |> items "rows" in
  check_eq ~msg:"expanded views exclude the visible query instance"
    (List.map (fun row -> member "uuid" (member "block" row)) view_rows) [`String beta]

let embedded_query_excludes_source_definition_and_instance () =
  let session, _ = make_session (embedded_fixture "(page Workspace)") in
  let result = member "query" (dispatch session "queryBlock" embedded) in
  check_eq ~msg:(Json.to_string result) (member "error" result) `Null;
  check_eq ~msg:"same-page queries exclude both owners and the definition, retaining ordinary children"
    (row_ids result) [alpha; beta; note]

let journal_task_query_resolves_a_page_uuid () =
  let journal = "10000000-0000-4000-8000-000000000011" in
  let source uuid = Printf.sprintf "(and (task \"Todo\") (page [[%s]]))" uuid in
  let on_journal uuid =
    [put uuid "block/page" (Ds.Ref_to (ref_uuid journal));
     put uuid "block/parent" (Ds.Ref_to (ref_uuid journal))] in
  let status uuid name =
    put uuid "logseq.property/status" (Ds.Ref_to (Ds.Ident ("logseq.property/status." ^ name))) in
  let db = Ds.db_with ([
    Ds.Add (Ds.Entity_id 900011, "block/uuid", Ds.Uuid journal);
    put journal "block/title" (Ds.String "December 2nd, 2026");
    put journal "block/name" (Ds.String "december 2nd, 2026");
    put journal "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Journal"));
    put journal "block/journal-day" (Ds.Int64 20261202L);
    status alpha "todo"; status beta "doing"; status note "todo"]
    @ List.concat_map on_journal [embedded; alpha; beta]) (embedded_fixture (source journal)) in
  let session, set_db = make_session db in
  let expect expected_source expected_rows =
    let result = member "query" (dispatch session "queryBlock" embedded) in
    check_eq ~msg:(Json.to_string result) (member "error" result) `Null;
    check_eq (member "source" result) (`String expected_source);
    check_eq ~msg:expected_source (row_ids result) expected_rows in
  expect (source journal) [alpha];
  set_db (Ds.db_with [put journal "block/name" (Ds.String "dec 2, 2026");
    put journal "block/title" (Ds.String "Dec 2, 2026")] db);
  expect (source journal) [alpha];
  let missing = source "10000000-0000-4000-8000-000000000099" in
  set_db (Ds.db_with [put definition "block/title" (Ds.String missing)] db);
  expect missing []

let split_unicode () =
  let split limit expected =
    let transform = Printf.sprintf {|(fn [_] (clojure.string/split "A😀BC" #"" %d))|} limit in
    let result = Dev_query.Edn_eval.apply_edn ~entity_attr:(fun _ _ -> Ds.Nil) transform [] in
    check_eq ~msg:transform result (Dev_query.Wire.Array (List.map (fun s -> Dev_query.Wire.String s) expected))
  in
  split 0 [""; "A"; "😀"; "B"; "C"];
  split 4 [""; "A"; "😀"; "BC"];
  split (-1) [""; "A"; "😀"; "B"; "C"; ""]

let cases = [
  case "empty-pattern split counts whole Unicode scalars" split_unicode;
  case "embedded journal task queries resolve page UUIDs" journal_task_query_resolves_a_page_uuid;
  case "embedded simple queries exclude their visible instance"
    (embedded_query_excludes_its_visible_instance "(page Journal)");
  case "embedded advanced queries exclude their visible instance"
    (embedded_query_excludes_its_visible_instance
      "{:query [:find (pull ?b [*]) :where [?b :block/page ?p] [?p :block/name \"journal\"]]}");
  case "embedded transforms receive results without the visible query instance"
    (embedded_query_excludes_its_visible_instance
      "{:query [:find (pull ?b [*]) :where [?b :block/page ?p] [?p :block/name \"journal\"]] :result-transform (fn [rows] (take 1 (sort-by :block/title rows)))}");
  case "embedded queries exclude the source definition and visible instance together"
    embedded_query_excludes_source_definition_and_instance;
  case "embedded queries retain context and refresh through interactive patches" embedded_query_context_and_interactive_updates;
  case "embedded simple and advanced queries render results on both native hosts" embedded_queries_execute_and_render;
  case "embedded queries follow live source definitions and isolate broken links" embedded_queries_follow_live_source_and_links;
  case "block taps account for resolved reference lengths" tapped_caret_resolves_reference_lengths;
  case "query disclosure patches do not reload the page" disclosure_only_projects_its_query;
  case "query patches preserve navigation drafts and graph isolation" query_patch_preserves_page_and_editing;
  case "disclosure does not reparse unchanged large results" disclosure_does_not_reparse_unchanged_results;
  case "block taps retain requested UTF16 caret positions" tapped_caret_survives_the_core_boundary;
  case "reference queries retain bound index probes" (reference_query_keeps_bound_values_indexed "Alice" [alpha]);
  case "multi-valued reference queries retain bound index probes" (reference_query_keeps_bound_values_indexed "Bob" [alpha; beta]);
  case "unmatched reference queries retain bound index probes" (reference_query_keeps_bound_values_indexed "Nobody" []);
  case "result encoding reads only the requested subtree on large pages" result_encoding_reads_subtrees_without_hydrating_page_siblings;
  case "results disclosure executes and folds real simple and advanced queries" results_disclosure_executes_real_session;
  case "queries stay unevaluated until expanded and refresh when reopened" collapsed_queries_do_not_evaluate_until_opened;
  case "result lists render breadcrumbs and independently folded children" result_list_breadcrumbs_and_local_children;
  case "cross-page results retain editing and select bar actions" cross_page_result_actions;
  case "cross-page Task results show both editor date controls" cross_page_task_result_shows_editor_dates;
  case "result long press displays the functional shared selection toolbar" result_selection_toolbar;
  case "query children survive owner filtering and honor nested result options" current_query_children_remain_visible;
  case "interactive patches refresh unchanged query owners" interactive_patches_refresh_query_results;
  case "task priority and relative date queries use DB properties" task_priority_and_date_queries;
  case "queries share pending and remote graph projections" projected_database_is_authoritative_for_queries;
  case "malformed advanced options produce local errors" invalid_advanced_options_are_rejected;
  case "query blocks returned as results do not recurse" query_results_do_not_recurse;
  case "native result body taps edit full blocks" result_body_taps_edit_blocks;
  case "simple queries execute against DB graph semantics" simple_queries;
  case "advanced queries display blocks aggregates and tuples" advanced_queries;
  case "dynamic inputs and user rules resolve in query context" contextual_inputs_and_rules;
  case "result transforms operate on real query rows" transforms;
  case "invalid and empty queries stay local" invalid_and_empty_queries;
  case "missing definitions and ordinary blocks are isolated" missing_definition_is_isolated;
  case "results filter hidden definition and current blocks" filters_recursive_and_hidden_results;
  case "snapshots and hydration follow live database and definition updates" live_updates_and_hydration;
  case "both native hosts render query results and navigate" ui_results_and_navigation;
  case "both native hosts render states fold and show more" ui_states_and_disclosure;
]
