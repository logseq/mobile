open Test_util
module Ds = Datascript
module J = Yojson.Basic
module Q = Query_block_test
module R = Result_view_test
let member = Q.member
let items = Q.items
let text = R.text
let put = Q.put
let result response =
  check_eq ~msg:(J.to_string response) (member "ok" response) (`Bool true);
  member "result" response
let event session kind fields = result (Rpc_test.dispatch_json session "outlinerEvent"
  (J.to_string (`Assoc (("type", `String kind) :: fields))))
let snapshot session = result (J.from_string (Rpc_session.snapshot_visible session))
let state response = member "outlinerState" response
let draft response = member "editing" (state response)
let choices response = items "outlinerAutocompleteCandidates" response
let type_at session title caret = event session "textChanged"
  ["title", `String title; "caretUTF16Offset", `Int caret]
let start session title =
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  type_at session title (Outliner_state.utf16_length title)
let choose session value = event session "chooseAutocomplete" ["value", `String value]
let command session label =
  let response = snapshot session in
  match List.find_opt (fun row -> member "label" row = `String label) (choices response) with
  | Some row -> choose session (text (member "value" row))
  | None -> fail ("Missing command: " ^ label ^ " in " ^ J.to_string (`List (choices response)))
let run session label = ignore (start session "/"); command session label
let value runtime uuid attr =
  let db = Graph_runtime.db runtime in
  Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (fun eid -> Graph_read.value db eid attr)
let save session = ignore (event session "saveEditing" [])
let submit session value = event session "submitAutocomplete" ["value", `String value]
let rebase runtime conn tx =
  ignore (Ds.transact_conn conn tx);
  Graph_runtime.rebase runtime (Graph_runtime.state runtime).server_t [] []

let pasted_markers_do_not_open_completion () = R.with_runtime (fun session _ _ ->
  List.iter (fun title ->
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    let response = event session "textChanged" ["title", `String title;
      "caretUTF16Offset", `Int (Outliner_state.utf16_length title); "inputOrigin", `String "paste"] in
    check_eq ~msg:("paste stays literal: " ^ title) (member "autocomplete" (state response)) `Null;
    let response = event session "caretMoved" ["caretUTF16Offset", `Int (Outliner_state.utf16_length title)] in
    check_eq ~msg:"selection changes do not reopen pasted syntax" (member "autocomplete" (state response)) `Null;
    let response = type_at session (title ^ "x") (Outliner_state.utf16_length title + 1) in
    check_eq ~msg:"typing ordinary text after a paste does not activate pasted syntax"
      (member "autocomplete" (state response)) `Null;
    let typed = title ^ "x /" in
    let response = type_at session typed (Outliner_state.utf16_length typed) in
    check_eq ~msg:"a freshly typed trigger starts a new completion"
      (member "kind" (member "autocomplete" (state response))) (`String "command"))
    ["Pasted text /"; "🙂 /"; "Pasted [["; "Pasted #"; "/Heading 1"])

let catalog_search_and_literal_boundaries () = R.with_runtime (fun session _ _ ->
  let response = start session "/" in
  check_eq ~msg:"slash uses the shared completion state"
    (member "kind" (member "autocomplete" (state response))) (`String "command");
  let labels = List.map (fun row -> text (member "label" row)) (choices response) in
  List.iter (fun label -> check ~msg:("built-in command missing: " ^ label) (List.mem label labels))
    ["Node embed"; "Link"; "Image link"; "Underline"; "Code block"; "Quote"; "Math block";
     "Clear heading"; "Heading 1"; "Heading 6"; "Deadline"; "Scheduled";
     "Tomorrow"; "Yesterday"; "Today"; "Current time"; "Date picker"; "Number list";
     "Number children"; "Calculator"; "Template"; "Embed HTML"; "Embed Video URL";
     "Embed YouTube timestamp"; "Embed Twitter tweet"; "Cloze"; "No priority"];
  List.iter (fun label -> check ~msg:("excluded command: " ^ label) (not (List.mem label labels)))
    ["Query"; "Advanced Query"; "Query function"; "Add property"; "Add comment";
     "Upload an asset"; "Node reference"; "Normal text"];
  let response = start session "/h6" in
  check ~msg:"command search is fuzzy" (List.exists (fun row -> member "label" row = `String "Heading 6") (choices response));
  List.iter (fun title -> let response = start session title in
    check_eq ~msg:("literal marker: " ^ title) (member "autocomplete" (state response)) `Null)
    ["https://example.com/a"; "a/b"; "`/head`"; "```\n/head"; "\\/head"; "{{video /head}}"];
  ignore (start session "Keep /head");
  let response = event session "dismissAutocomplete" [] in
  check_eq (member "title" (draft response)) (`String "Keep /head");
  check_eq (member "autocomplete" (state response)) `Null;
  ignore (choose session "command:heading-1");
  check_eq (member "title" (draft (snapshot session))) (`String "Keep /head"))

let inline_commands_preserve_caret_and_suffix () =
  List.iter (fun (label, inserted, backward) -> R.with_runtime (fun session _ _ ->
    ignore (start session "🙂 中文 / suffix");
    ignore (type_at session "🙂 中文 / suffix" 7);
    let response = command session label in
    check_eq (member "title" (draft response)) (`String ("🙂 中文 " ^ inserted ^ " suffix"));
    check_eq (member "caretUTF16Offset" (draft response))
      (`Int (6 + Outliner_state.utf16_length inserted - backward));
    check_eq (member "autocomplete" (state response)) `Null))
    ["Underline", "<ins></ins>", 6; "Embed HTML", "@@html: @@", 2;
     "Embed Video URL", "{{video }}", 2; "Embed Twitter tweet", "{{tweet }}", 2;
     "Cloze", "{{cloze }}", 2]

let graph_choices_headings_and_block_types () = R.with_runtime (fun session runtime conn ->
  let custom = "30000000-0000-4000-8000-000000000001" in
  rebase runtime conn (R.entity 100 custom "Critical" @ [
    put custom "block/closed-value-property" (Ds.Ref_to (Ds.Ident "logseq.property/priority"));
    put custom "block/order" (Ds.String "a0")]);
  ignore (run session "Critical"); save session;
  check ~msg:"graph priorities are selectable" (value runtime Q.alpha "logseq.property/priority" <> None);
  ignore (run session "No priority"); save session;
  check_eq (value runtime Q.alpha "logseq.property/priority") None;
  List.iter (fun n -> ignore (run session ("Heading " ^ string_of_int n)); save session;
    check_eq (value runtime Q.alpha "logseq.property/heading") (Some (Ds.Int64 (Int64.of_int n)))) [1;2;3;4;5;6];
  ignore (run session "Clear heading"); save session;
  check_eq (value runtime Q.alpha "logseq.property/heading") None;
  List.iter (fun (label, typ) -> let response = run session label in
    let uuid = text (member "uuid" (draft response)) in
    save session;
    check_eq (value runtime uuid "logseq.property.node/display-type") (Some (Ds.Keyword typ));
    if label = "Calculator" then check_eq (value runtime uuid "logseq.property.code/lang") (Some (Ds.String "calc")))
    ["Quote", "quote"; "Math block", "math"; "Code block", "code"; "Calculator", "code"];
  ignore (run session "Clear heading"); save session;
  check_eq (value runtime Q.alpha "logseq.property/heading") None;
  ignore (run session "Todo"); save session;
  check ~msg:"task statuses are graph choices" (value runtime Q.alpha "logseq.property/status" <> None);
  List.iter (fun operation -> match Graph_runtime.prepare_sync runtime operation with
    | Ok _ -> () | Error message -> fail message) (Graph_runtime.pending_operations runtime))

let links_and_dates_use_shared_prompts () = R.with_runtime (fun session runtime _ ->
  ignore (run session "Link");
  let response = submit session {|{"url":"https://logseq.com/a b","label":"Logseq"}|} in
  check_eq (member "title" (draft response)) (`String "[Logseq](https://logseq.com/a%20b)"); save session;
  ignore (run session "Image link");
  let response = submit session {|{"url":"https://logseq.com/pic.png","label":"Picture"}|} in
  check_eq (member "title" (draft response)) (`String "![Picture](https://logseq.com/pic.png)");
  ignore (run session "Date picker");
  let response = submit session "2026-10-23" in
  check ~msg:"date selection inserts a journal reference" (String_kit.starts_with ~prefix:"[[" (text (member "title" (draft response))));
  List.iter (fun label -> ignore (run session label); let response = snapshot session in
    check ~msg:label (String.length (text (member "title" (draft response))) > 0)) ["Today"; "Yesterday"; "Tomorrow"; "Current time"];
  List.iter (fun (label, attr) -> ignore (run session label);
    ignore (submit session "1792719000000"); save session;
    let prop = Node_property_test.property attr (Node_property_test.result (Node_property_test.read session Q.alpha)) in
    check_eq (member "editorValue" prop) (`String "1792719000000"))
    ["Deadline", "logseq.property/deadline"; "Scheduled", "logseq.property/scheduled"];
  ignore (run session "Embed YouTube timestamp");
  let response = submit session "01:32" in
  check_eq (member "title" (draft response)) (`String "{{youtube-timestamp 92}}");
  ignore (run session "Link");
  let before = List.length (Graph_runtime.pending_operations runtime) in
  let bad = Rpc_test.dispatch_json session "outlinerEvent" {|{"type":"submitAutocomplete","value":"{\"url\":\"javascript:alert(1)\"}"}|} in
  check_eq (member "ok" bad) (`Bool false);
  check_eq (List.length (Graph_runtime.pending_operations runtime)) before;
  check ~msg:"invalid input leaves the prompt open" (member "autocomplete" (state (snapshot session)) <> `Null))

let date_commands_survive_late_native_caret_events () = R.with_runtime (fun session _ _ ->
  let open_picker query label kind =
    ignore (start session ("/" ^ query));
    let opened = command session label in
    let moved = event session "caretMoved" ["caretUTF16Offset", `Int 0] in
    check_eq (member "kind" (member "autocomplete" (state moved))) (`String kind);
    check_eq (draft moved) (draft opened)
  in
  open_picker "date" "Date picker" "date";
  let inserted = submit session "2026-10-23" in
  check ~msg:"the Date picker still inserts a journal reference"
    (String_kit.starts_with ~prefix:"[[" (text (member "title" (draft inserted))));
  open_picker "schedule" "Scheduled" "scheduled";
  ignore (submit session "1792719000000");
  save session;
  let prop = Node_property_test.property "logseq.property/scheduled"
    (Node_property_test.result (Node_property_test.read session Q.alpha)) in
  check_eq (member "editorValue" prop) (`String "1792719000000"))

let embeds_delete_only_the_wrapper () = R.with_runtime (fun session runtime conn ->
  let child = "30000000-0000-4000-8000-000000000002" in
  rebase runtime conn (R.entity 101 child "Source child" @ [
    put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
    put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.beta)); put child "block/order" (Ds.String "a0")]);
  ignore (run session "Node embed");
  let response = event session "searchAutocomplete" ["query", `String "Beta"] in
  check ~msg:"embed search uses shared node candidates" (List.exists (fun row -> member "value" row = `String Q.beta) (choices response));
  ignore (choose session Q.beta); save session;
  let db = Graph_runtime.db runtime in
  let target = Option.get (Ds.entid db "block/uuid" (Ds.Uuid Q.beta)) in
  check_eq (value runtime Q.alpha "block/link") (Some (Ds.Ref target));
  ignore (event session "longPressBlock" ["uuid", `String Q.alpha]);
  ignore (event session "toolbar" ["action", `String "delete"]);
  ignore (event session "confirmDelete" []);
  check_eq (value runtime Q.alpha "block/title") None;
  check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Beta result"));
  check_eq (value runtime child "block/title") (Some (Ds.String "Source child"));
  List.iter (fun operation -> match Graph_runtime.prepare_sync runtime operation with
    | Ok _ -> () | Error message -> fail message) (Graph_runtime.pending_operations runtime))

let linked_blocks_edit_source_contents () =
  List.iter (fun outside_page -> R.with_runtime (fun session runtime conn ->
    ignore (run session "Node embed");
    ignore (choose session Q.beta);
    save session;
    if outside_page then begin
      let page = "30000000-0000-4000-8000-000000000021" in
      rebase runtime conn (R.entity 121 page "Source page" @ [
        put page "block/name" (Ds.String "source page");
        put Q.beta "block/page" (Ds.Ref_to (Q.ref_uuid page));
        put Q.beta "block/parent" (Ds.Ref_to (Q.ref_uuid page))])
    end;
    let target = Option.get (Ds.entid (Graph_runtime.db runtime) "block/uuid" (Ds.Uuid Q.beta)) in
    check_eq ~msg:"The fixture must contain a link to the source block"
      (value runtime Q.alpha "block/link") (Some (Ds.Ref target));
    let response = event session "tapBlock" ["uuid", `String Q.alpha] in
    check_eq ~msg:"The editor stays mounted at the linked row"
      (member "uuid" (draft response)) (`String Q.alpha);
    check_eq ~msg:"Editing a linked block loads its source content instead of the empty wrapper"
      (member "title" (draft response)) (`String "Beta result");
    List.iter (fun backend ->
      Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
        let editor = App_test.extension_node app "outliner-editor" in
        check ~msg:"The linked row mounts a native editor" (editor <> -1);
        check_eq ~msg:"Both native hosts receive the linked source text"
          (App_test.extension_property app editor "title")
          (Some (Lui_protocol.StringValue "Beta result"));
        check_eq ~msg:"Native editor events retain the displayed row identity"
          (App_test.extension_property app editor "block-id")
          (Some (Lui_protocol.StringValue Q.alpha))))
      [App_test.ios_backend; App_test.kotlin_backend];
    let pending = List.length (Graph_runtime.pending_operations runtime) in
    save session;
    check_eq ~msg:"Opening and saving an unchanged linked block adds no write"
      (List.length (Graph_runtime.pending_operations runtime)) pending;
    List.iter (fun title ->
      ignore (type_at session title (Outliner_state.utf16_length title));
      save session;
      check_eq ~msg:"Edits are saved to the source block"
        (value runtime Q.beta "block/title") (Some (Ds.String title));
      check_eq ~msg:"Editing must not put a duplicate title on the link wrapper"
        (value runtime Q.alpha "block/title") (Some (Ds.String "")))
      ["Edited linked content"; "Edited linked content again"];
    ignore (event session "cancelEditing" []);
    let response = event session "tapBlock" ["uuid", `String Q.alpha] in
    check_eq ~msg:"Reopening a linked editor reads the saved source"
      (member "title" (draft response)) (`String "Edited linked content again");
    check_eq ~msg:"Editing retains the live block link"
      (value runtime Q.alpha "block/link") (Some (Ds.Ref target)))) [false; true]

let linked_pages_edit_the_unrendered_source () = R.with_runtime (fun session runtime conn ->
  rebase runtime conn [
    put Q.alpha "block/title" (Ds.String "");
    put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
    put Q.beta "block/name" (Ds.String "beta result");
    put Q.beta "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Page"))];
  let before = snapshot session in
  check ~msg:"The source page is not rendered alongside its link"
    (not (List.exists (fun row -> member "uuid" (member "block" row) = `String Q.beta)
      (items "outlinerRows" before)));
  let response = event session "tapBlock" ["uuid", `String Q.alpha] in
  check_eq ~msg:"A link to a source page enters editing in the current row"
    (member "uuid" (draft response)) (`String Q.alpha);
  check_eq ~msg:"A source page loads its title without being rendered first"
    (member "title" (draft response)) (`String "Beta result");
  ignore (type_at session "Renamed source page" 19);
  save session;
  check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Renamed source page"));
  check_eq ~msg:"Source page edits preserve the shared page naming rules"
    (value runtime Q.beta "block/name") (Some (Ds.String "renamed source page"));
  check_eq ~msg:"The link wrapper remains an empty live link"
    (value runtime Q.alpha "block/title") (Some (Ds.String ""));
  ignore (event session "cancelEditing" []);
  let response = event session "tapBlock" ["uuid", `String Q.alpha] in
  check_eq (member "title" (draft response)) (`String "Renamed source page"))

let linked_pages_validate_saved_names () =
  List.iter (fun invalid -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn [
      put Q.alpha "block/title" (Ds.String "");
      put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
      put Q.beta "block/name" (Ds.String "beta result")];
    let response = event session "tapBlock" ["uuid", `String Q.alpha] in
    check_eq ~msg:"The page link must open before testing name validation"
      (member "title" (draft response)) (`String "Beta result");
    ignore (type_at session invalid (Outliner_state.utf16_length invalid));
    let response = Rpc_test.dispatch_json session "outlinerEvent" {|{"type":"saveEditing"}|} in
    check_eq ~msg:"Linked page edits must retain shared name validation" (member "ok" response) (`Bool false);
    check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Beta result"));
    check_eq (value runtime Q.beta "block/name") (Some (Ds.String "beta result"))))
    [""; "invalid#page"; "invalid/page"]

let linked_pages_keep_name_protections () =
  List.iter (fun protected -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn ([
      put Q.alpha "block/title" (Ds.String "");
      put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
      put Q.beta "block/name" (Ds.String "beta result")] @ protected);
    let pending = List.length (Graph_runtime.pending_operations runtime) in
    let response = event session "tapBlock" ["uuid", `String Q.alpha] in
    check_eq ~msg:"Protected page names cannot be edited through a link" (draft response) `Null;
    check_eq (List.length (Graph_runtime.pending_operations runtime)) pending))
    [[put Q.beta "logseq.property/built-in?" (Ds.Bool true)];
     [put Q.beta "block/journal-day" (Ds.Int64 20261024L)]]

let linked_content_changes_refresh_visible_wrappers () = R.with_runtime (fun session runtime conn ->
  rebase runtime conn [
    put Q.alpha "block/title" (Ds.String "");
    put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
    put R.gamma "block/title" (Ds.String "");
    put R.gamma "block/link" (Ds.Ref_to (Q.ref_uuid Q.alpha))];
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  ignore (type_at session "Updated source" 14);
  let response = event session "saveEditing" [] in
  List.iter (fun uuid ->
    match List.find_opt (fun block -> member "uuid" block = `String uuid) (items "blocks" response) with
    | None -> fail "A source title change must patch every visible linked wrapper"
    | Some block ->
      let content = `List [`Assoc ["type", `String "text"; "text", `String "Updated source"]] in
      check_eq ~msg:"A patched link renders normal source markup without an added quote"
        (member "markup" block) content)
    [Q.alpha; R.gamma];
  let response = event session "tapBlock" ["uuid", `String R.gamma] in
  check_eq ~msg:"Chained links edit the final source content"
    (member "title" (draft response)) (`String "Updated source"))

let node_completion_renders_resolved_references () =
  List.iter (fun embed -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn [
      put Q.beta "block/title" (Ds.String "Referenced node");
      put R.gamma "block/title" (Ds.String ("Hello [[" ^ Q.beta ^ "]]"));
      put R.gamma "block/refs" (Ds.Ref_to (Q.ref_uuid Q.beta))];
    let response = if embed then begin
      ignore (run session "Node embed");
      event session "searchAutocomplete" ["query", `String "Hello"]
    end else start session "[[Hello" in
    let index, candidate = List.mapi (fun i c -> i, c) (choices response)
      |> List.find (fun (_, c) -> member "value" c = `String R.gamma) in
    check_eq ~msg:"Both node and embed completion resolve referenced labels"
      (member "label" candidate) (`String "Hello Referenced node");
    let markup = items "markup" candidate in
    check ~msg:"Node completion carries the shared node-reference markup"
      (List.exists (fun node -> member "type" node = `String "nodeReference"
        && member "uuid" node = `String Q.beta && member "title" node = `String "Referenced node") markup);
    List.iter (fun backend -> Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let button = App_test.descendant_with_identifier host (Lui_app.root_node app)
        ("button.outliner.autocomplete." ^ string_of_int index) in
      check ~msg:"Resolved completion has a native selection action" (button <> -1);
      let renderer = App_test.descendant_with_extension host app button "outliner-block-content" in
      check ~msg:"Completion reuses the existing block/reference renderer" (renderer <> -1);
      App_test.dispatch app (Lui_protocol.Press button); App_test.flush app;
      check ~msg:"Tapping a reference-containing candidate chooses the original node"
        (List.exists (function Model.ChooseOutlinerAutocompleteEffect (_, value) -> value = R.gamma | _ -> false)
          ((App.model app).Model.pending_effects @ (App.model app).Model.in_flight_effects))))
      [App_test.ios_backend; App_test.kotlin_backend])) [false; true]

let linked_blocks_preserve_source_formatting () =
  List.iter (fun quoted -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn ([
      put Q.alpha "block/title" (Ds.String "");
      put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta))] @
      if quoted then [put Q.beta "logseq.property.node/display-type" (Ds.Keyword "quote")] else []);
    let response = snapshot session in
    let markup uuid = member "markup" (List.find (fun row -> member "uuid" row = `String uuid) (items "blocks" response)) in
    check_eq ~msg:"Link presentation preserves the source markup without wrapping it in another quote"
      (markup Q.alpha) (markup Q.beta);
    let projection = match Response_snapshot.decode_response (Rpc_session.snapshot_visible session) with
      | Ok value -> value | Error message -> fail message in
    let linked = List.find (fun (row : Model.outline_row) -> row.row_uuid = Q.alpha) projection.outliner_rows in
    check_eq ~msg:"Native caret hit testing uses the source title, not the empty wrapper title"
      linked.row_title "Beta result")) [false; true]

let linked_content_keeps_outline_boundaries () =
  List.iter (fun (kind, caret, zoomed, page) -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn ([
      put Q.alpha "block/title" (Ds.String "");
      put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta))]
      @ if page then [put Q.beta "block/name" (Ds.String "beta result")] else []);
    if zoomed then ignore (result (Rpc_test.dispatch_json session "openNode"
      (J.to_string (`Assoc ["uuid", `String Q.alpha]))));
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    ignore (type_at session "Edited source" caret);
    ignore (event session kind (if kind = "backspacePressed" then ["selectionLength", `Int 0] else []));
    check_eq ~msg:"Outline boundary editing keeps the linked source alive"
      (value runtime Q.beta "block/title")
      (Some (Ds.String (if kind = "returnPressed" && caret = 6 then "Edited" else "Edited source")));
    if kind = "returnPressed" then
      check_eq ~msg:"Splitting a linked row retains its empty wrapper title"
        (value runtime Q.alpha "block/title") (Some (Ds.String ""))
    else check_eq ~msg:"Backspace removes the wrapper, not the linked source"
      (value runtime Q.alpha "block/title") None))
    ["returnPressed", 13, false, false; "returnPressed", 6, false, false;
     "returnPressed", 0, false, false; "backspacePressed", 0, false, false;
     "returnPressed", 0, true, false; "returnPressed", 0, true, true;
     "returnPressed", 0, false, true]

let linked_editing_tracks_the_captured_source () = R.with_runtime (fun session runtime conn ->
  rebase runtime conn [
    put Q.alpha "block/title" (Ds.String "");
    put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta))];
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  rebase runtime conn [put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid R.gamma))];
  ignore (type_at session "Captured source" 15);
  save session;
  check_eq ~msg:"A retargeted wrapper cannot redirect an existing edit to another source"
    (value runtime Q.beta "block/title") (Some (Ds.String "Captured source"));
  check_eq (value runtime R.gamma "block/title") (Some (Ds.String "Gamma result")))

let cyclic_links_do_not_open_an_empty_editor () = R.with_runtime (fun session runtime conn ->
  rebase runtime conn [
    put Q.alpha "block/title" (Ds.String "");
    put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
    put Q.beta "block/link" (Ds.Ref_to (Q.ref_uuid Q.alpha))];
  let pending = List.length (Graph_runtime.pending_operations runtime) in
  let response = event session "tapBlock" ["uuid", `String Q.alpha] in
  check_eq ~msg:"Cyclic links have no editable source" (draft response) `Null;
  check_eq ~msg:"Tapping an invalid link does not create a write"
    (List.length (Graph_runtime.pending_operations runtime)) pending)

let switching_linked_rows_preserves_unsaved_content () = R.with_runtime (fun session runtime conn ->
  rebase runtime conn [
    put Q.alpha "block/title" (Ds.String "");
    put Q.alpha "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta));
    put R.gamma "block/title" (Ds.String "");
    put R.gamma "block/link" (Ds.Ref_to (Q.ref_uuid Q.beta))];
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  ignore (type_at session "Unsaved source" 14);
  let response = event session "tapBlock" ["uuid", `String R.gamma] in
  check_eq ~msg:"Switching between linked rows cannot restore stale source text"
    (member "title" (draft response)) (`String "Unsaved source");
  ignore (type_at session "Unsaved source continued" 24);
  save session;
  check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Unsaved source continued")))

let templates_clone_without_mutating_the_source () = R.with_runtime (fun session runtime conn ->
  let child = "30000000-0000-4000-8000-000000000004" in
  let grandchild = "30000000-0000-4000-8000-000000000005" in
  let target = "30000000-0000-4000-8000-000000000006" in
  rebase runtime conn (R.entity 105 target "" @ [
      put target "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
      put target "block/parent" (Ds.Ref_to (Q.ref_uuid Q.page)); put target "block/order" (Ds.String "a5");
      put Q.beta "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Template"))]
    @ R.entity 103 child "Meeting <%current page%> #Task"
    @ [put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
       put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.beta)); put child "block/order" (Ds.String "a0");
       put child "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Task"));
       put child "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.doing"));
       put child "logseq.property/heading" (Ds.Int64 2L)]
    @ R.entity 104 grandchild "Nested note"
    @ [put grandchild "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
       put grandchild "block/parent" (Ds.Ref_to (Q.ref_uuid child)); put grandchild "block/order" (Ds.String "a0")]);
  ignore (event session "tapBlock" ["uuid", `String target]);
  ignore (type_at session "/" 1);
  ignore (command session "Template");
  ignore (event session "searchAutocomplete" ["query", `String "Beta"]);
  ignore (choose session Q.beta); save session;
  let inserted = value runtime target "block/title" in
  check ~msg:"templates insert their children and resolve target-page variables"
    (match inserted with Some (Ds.String title) -> String_kit.starts_with ~prefix:"Meeting [[" title | _ -> false);
  check_eq (value runtime target "logseq.property/heading") (Some (Ds.Int64 2L));
  let blocks = Graph_runtime.blocks_for_page runtime Q.page in
  let inserted = List.find (fun (b : Cache_model.block) -> b.uuid = target) blocks in
  check_eq ~msg:"templates preserve task status alongside inline tags"
    (Option.bind inserted.status (fun status -> status.Cache_model.ident)) (Some "logseq.property/status.doing");
  let children = List.filter (fun (b : Cache_model.block) -> b.parent_id = Some target) blocks in
  check ~msg:"nested template children have new identities" (List.exists (fun (b : Cache_model.block) ->
    b.title = "Nested note" && b.uuid <> grandchild) children);
  check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Beta result"));
  check_eq (value runtime target "block/link") None)

let templates_apply_to_new_tags_and_resolve_missing_dates () = R.with_runtime (fun _ runtime conn ->
  let source = "30000000-0000-4000-8000-000000000021" in
  let item = "30000000-0000-4000-8000-000000000022" in
  let existing = "30000000-0000-4000-8000-000000000023" in
  let journal_template = "30000000-0000-4000-8000-000000000024" in
  let journal_entry = "30000000-0000-4000-8000-000000000025" in
  let node n uuid title parent = R.entity n uuid title @
    [put uuid "block/parent" (Ds.Ref_to (Q.ref_uuid parent));
     put uuid "block/page" (Ds.Ref_to (Q.ref_uuid Q.page)); put uuid "block/order" (Ds.String "a0")] in
  rebase runtime conn (R.entity 121 source "Project template"
    @ [put source "logseq.property/template-applied-to" (Ds.Ref_to (Q.ref_uuid Q.project))]
    @ node 122 item "Follow up <%tomorrow%>" source
    @ node 123 existing "Existing child" Q.beta
    @ R.entity 124 journal_template "Journal template"
    @ [put journal_template "logseq.property/template-applied-to" (Ds.Ref_to (Ds.Ident "logseq.class/Journal"));
       put journal_entry "block/parent" (Ds.Ref_to (Q.ref_uuid journal_template));
       put journal_entry "block/page" (Ds.Ref_to (Q.ref_uuid journal_template));
       put journal_entry "block/order" (Ds.String "a0")]
    @ R.entity 125 journal_entry "Journal entry");
  let stage_intent operation_id intent =
    check_ok (Graph_runtime.stage runtime {Pending_ops.operation_id; base_t = 42; state = Pending_ops.Queued; intent}) in
  let stage operation_id = stage_intent operation_id (Pending_ops.Add_tag {uuid = Q.beta; tag_uuid = Q.project}) in
  let retitle operation_id title =
    let expected_title = match value runtime Q.beta "block/title" with
      | Some (Ds.String title) -> title | _ -> "" in
    stage_intent operation_id (Pending_ops.Save_title {uuid = Q.beta; expected_title; title}) in
  let following_seconds, _ = Unix.mktime (let now = Unix.localtime (Unix.gettimeofday ()) in
    {now with tm_mday = now.tm_mday + 1}) in
  let tomorrow = Cache_model.journal_day_for_ms (int_of_float (following_seconds *. 1000.)) in
  stage "apply-tag-template";
  stage "repeat-tag";
  retitle "retain-tag" "Beta result #Project";
  retitle "edit-with-retained-tag" "Beta edited #Project";
  let children = Graph_runtime.blocks_for_page runtime Q.page
    |> List.filter (fun (b : Cache_model.block) -> b.parent_id = Some Q.beta)
    |> List.sort Outliner_state.compare_blocks in
  let db = Graph_runtime.db runtime in
  let tomorrow_uuid = Option.get (Graph_read.journal_page_uuid db tomorrow) in
  check_eq (List.map (fun (block : Cache_model.block) -> block.title) children)
    ["Follow up [[" ^ tomorrow_uuid ^ "]]"; "Existing child"];
  let copied = List.hd children in
  check_eq (List.map (fun (ref : Cache_model.entity_summary) -> ref.uuid) copied.references) [tomorrow_uuid];
  check_eq ~msg:"a journal created by a template date gets the journal template"
    (List.map (fun (block : Cache_model.block) -> block.title) (Graph_runtime.blocks_for_page runtime tomorrow_uuid))
    ["Journal entry"])

let typed_quote_marker_converts_only_ordinary_blocks () =
  R.with_runtime (fun session runtime _ ->
    ignore (start session "");
    let response = type_at session ">Batched quote" 14 in
    check_eq ~msg:"debounced typing into a blank block still consumes the quote shortcut"
      (member "title" (draft response)) (`String "Batched quote");
    check_eq (value runtime Q.alpha "logseq.property.node/display-type") (Some (Ds.Keyword "quote")));
  R.with_runtime (fun session runtime _ ->
    let response = start session ">" in
    check_eq ~msg:"typing > consumes the quote shortcut" (member "title" (draft response)) (`String "");
    check_eq (member "caretUTF16Offset" (draft response)) (`Int 0);
    check_eq ~msg:"quote conversion is persisted immediately"
      (value runtime Q.alpha "logseq.property.node/display-type") (Some (Ds.Keyword "quote"));
    let db = Graph_runtime.db runtime in
    let id = Option.get (Ds.entid db "block/uuid" (Ds.Uuid Q.alpha)) in
    check ~msg:"the shortcut creates a real Quote instance"
      (Graph_read.entity_is_instance_of db id "logseq.class/Quote-block");
    ignore (type_at session "Quoted text" 11); save session;
    check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "Quoted text")));
  List.iter (fun title -> R.with_runtime (fun session runtime _ ->
    ignore (start session title); save session;
    check_eq ~msg:"an embedded or pasted quote marker stays text"
      (value runtime Q.alpha "logseq.property.node/display-type") None)) ["before >"; "> text"];
  List.iter (fun label -> R.with_runtime (fun session runtime _ ->
    ignore (run session label); ignore (type_at session ">" 1); save session;
    check_eq ~msg:"code and math do not interpret quote shortcuts"
      (value runtime Q.alpha "block/title") (Some (Ds.String ">"));
    check_eq (value runtime Q.alpha "logseq.property.node/display-type")
      (Some (Ds.Keyword (if label = "Math block" then "math" else "code")))))
    ["Code block"; "Calculator"; "Math block"]

let composing_quote_marker_converts_only_on_commit () =
  R.with_runtime (fun session runtime _ ->
    ignore (start session "");
    let title = ">Batched quote" in
    let encoded = Native_bridge.encode_effect (Model.ComposeOutlinerTextEffect (1, Q.alpha, title, 14)) in
    let provisional = result (Rpc_test.dispatch_json session "executeEffect" encoded) in
    check_eq ~msg:"composition keeps the provisional quote marker in the draft"
      (member "title" (draft provisional)) (`String title);
    check_eq ~msg:"composition does not set the block display type"
      (value runtime Q.alpha "logseq.property.node/display-type") None;
    let committed = type_at session title 14 in
    check_eq (member "title" (draft committed)) (`String "Batched quote");
    check_eq (value runtime Q.alpha "logseq.property.node/display-type") (Some (Ds.Keyword "quote")))

let code_toolbar_creates_a_block_without_a_hardware_keyboard () =
  List.iter (fun backend -> List.iter (fun label -> R.with_runtime (fun session runtime _ ->
    ignore (run session label); ignore (type_at session "6*7\nlast*3" 10);
    let before = List.length (Graph_runtime.blocks_for_page runtime Q.page) in
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let button = App_test.descendant_with_identifier host (Lui_app.root_node app) "button.outliner.editor.newBlock" in
      check ~msg:"the software keyboard exposes New block for Code and Calculator" (button <> -1);
      check_eq ~msg:"Code and Calculator keep Return for line breaks"
        (App_test.descendant_with_identifier host (Lui_app.root_node app) "button.outliner.editor.lineBreak") (-1);
      let neighbor = App_test.descendant_with_identifier host (Lui_app.root_node app) "button.outliner.editor.moveDown" in
      List.iter (fun key -> check_eq ~msg:"New block matches neighboring toolbar controls"
        (App_test.property host button key) (App_test.property host neighbor key))
        [Lui_protocol.WidthValue; Lui_protocol.HeightValue; Lui_protocol.SizeValue; Lui_protocol.VariantValue];
      App_test.dispatch app (Lui_protocol.Press button); App_test.flush app;
      check ~msg:"the native toolbar forwards the shared structural action"
        (List.exists (function Model.OutlinerToolbarEffect (_, "newBlock") -> true | _ -> false)
          (App.model app).pending_effects));
    let response = event session "toolbar" ["action", `String "newBlock"] in
    check_eq (List.length (Graph_runtime.blocks_for_page runtime Q.page)) (before + 1);
    check ~msg:"the new block receives editor focus" (member "uuid" (draft response) <> `String Q.alpha);
    check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "6*7\nlast*3"))))
    ["Code block"; "Calculator"]) [App_test.ios_backend; App_test.kotlin_backend]

let toolbar_inserts_line_break_without_a_hardware_keyboard () =
  List.iter (fun backend -> R.with_runtime (fun session runtime _ ->
    ignore (start session "AlphaBeta"); ignore (type_at session "AlphaBeta" 5);
    let before = List.length (Graph_runtime.blocks_for_page runtime Q.page) in
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let root = Lui_app.root_node app in
      let button = App_test.descendant_with_identifier host root "button.outliner.editor.lineBreak" in
      check ~msg:"the software keyboard exposes Line break for ordinary blocks" (button <> -1);
      check_eq ~msg:"ordinary blocks keep Return for New block"
        (App_test.descendant_with_identifier host root "button.outliner.editor.newBlock") (-1);
      App_test.dispatch app (Lui_protocol.Press button); App_test.flush app;
      check ~msg:"the native toolbar forwards the shared line break action"
        (List.exists (function Model.OutlinerToolbarEffect (_, "lineBreak") -> true | _ -> false)
          (App.model app).pending_effects));
    let response = event session "toolbar" ["action", `String "lineBreak"] in
    check_eq ~msg:"the line break stays in the edited block" (member "uuid" (draft response)) (`String Q.alpha);
    check_eq (member "title" (draft response)) (`String "Alpha\nBeta");
    check_eq (member "caretUTF16Offset" (draft response)) (`Int 6);
    save session;
    check_eq (List.length (Graph_runtime.blocks_for_page runtime Q.page)) before;
    check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "Alpha\nBeta"))))
    [App_test.ios_backend; App_test.kotlin_backend]

let temporal_command_inputs_open_empty () =
  List.iter (fun backend -> List.iter (fun label -> R.with_runtime (fun session _ _ ->
    ignore (run session label);
    let before = Natural_date.initialization_count () in
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let input = App_test.descendant_with_identifier host (Lui_app.root_node app) "view.edit.date.input.editor-command" in
      check_eq ~msg:(label ^ " opens with an empty NLP input")
        (App_test.property_string host input Lui_protocol.TextValue) "";
      let calendar = App_test.extension_node app "native-property-date" in
      check ~msg:"the calendar retains its initial selection"
        (App_test.extension_property app calendar "value" <> Some (Lui_protocol.StringValue ""));
      check_eq ~msg:"opening the picker does not initialize NLP"
        (Natural_date.initialization_count ()) before))) ["Date picker"])
    [App_test.ios_backend; App_test.kotlin_backend]

let temporal_command_previews_follow_valid_input () =
  List.iter (fun backend -> List.iter (fun (label, expressions) -> R.with_runtime (fun session _ _ ->
    ignore (run session label);
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let input = App_test.descendant_with_identifier host (Lui_app.root_node app) "view.edit.date.input.editor-command" in
      let calendar = App_test.extension_node app "native-property-date" in
      let preview () = App_test.extension_property app calendar "value" in
      let type_ value = App_test.dispatch app (Lui_protocol.TextChanged (input, value)); App_test.flush app in
      List.iter (fun (expression, expected) ->
        type_ expression;
        check_eq ~msg:(label ^ " previews " ^ expression) (preview ()) (Some (Lui_protocol.StringValue expected));
        check_eq ~msg:"the NLP draft stays intact" (App_test.property_string host input Lui_protocol.TextValue) expression;
        App_test.dispatch app (Lui_protocol.ExtensionEvent (calendar, "native-property-date", "change",
          Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue expected)));
        App_test.flush app;
        check_eq ~msg:"programmatic picker echoes do not replace the NLP draft"
          (App_test.property_string host input Lui_protocol.TextValue) expression) expressions;
      let last = preview () in
      List.iter (fun expression -> type_ expression;
        check_eq ~msg:("invalid or unrepresentable input preserves the selection: " ^ expression) (preview ()) last)
        ["not a date"; "2026-02-30"; "in 10000 years"; "1000000000000000"; "9999999999999999999999"; "NaN"; "";
         String.make 4097 'x'];
      type_ (fst (List.hd (List.rev expressions)));
      App_test.dispatch app (Lui_protocol.ExtensionEvent (calendar, "native-property-date", "change",
        Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue (snd (List.hd expressions)))));
      App_test.flush app;
      check_eq ~msg:"manual calendar selection does not populate the NLP input"
        (App_test.property_string host input Lui_protocol.TextValue) "")))
    ["Date picker", ["January 1, 2000", "2000-01-01"; "0044-03-15", "0044-03-15"]])
    [App_test.ios_backend; App_test.kotlin_backend]

let temporal_commands_submit_the_previewed_selection () =
  List.iter (fun backend -> List.iter (fun (label, expression) -> R.with_runtime (fun session _ _ ->
    ignore (run session label);
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      App_test.dispatch app (Lui_protocol.TextChanged (find "view.edit.date.input.editor-command", expression));
      App_test.flush app;
      let calendar = App_test.extension_node app "native-property-date" in
      let expected = match App_test.extension_property app calendar "value" with
        | Some (Lui_protocol.StringValue value) -> `String value | _ -> fail "Missing date selection" in
      List.iter (fun draft ->
        App_test.dispatch app (Lui_protocol.TextChanged (find "view.edit.date.input.editor-command", draft));
        App_test.flush app) ["not a date"; "in 10000 years"; ""];
      App_test.dispatch app (Lui_protocol.Press (find "button.outliner.autocomplete.submit")); App_test.flush app;
      check ~msg:"invalid or cleared drafts preserve the previewed selection when submitting"
        (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
          member "value" (J.from_string payload) = expected | _ -> false) (App.model app).pending_effects))))
    ["Date picker", "January 1, 2000"])
    [App_test.ios_backend; App_test.kotlin_backend]

let natural_date_input_forwards_submit () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    ignore (run session "Date picker");
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let input = App_test.descendant_with_identifier host (Lui_app.root_node app) "view.edit.date.input.editor-command" in
      App_test.dispatch app (Lui_protocol.TextChanged (input, "next Friday")); App_test.flush app;
      let selected = match App_test.extension_property app (App_test.extension_node app "native-property-date") "value" with
        | Some (Lui_protocol.StringValue value) -> value | _ -> fail "Missing date selection" in
      App_test.dispatch app (Lui_protocol.Submit input); App_test.flush app;
      check ~msg:"Submit events forward the selected date"
        (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
          member "type" (J.from_string payload) = `String "submitAutocomplete"
          && member "value" (J.from_string payload) = `String selected | _ -> false)
          (App.model app).pending_effects))))
    [App_test.ios_backend; App_test.kotlin_backend]

let date_command_accepts_natural_language () =
  List.iter (fun backend -> R.with_runtime (fun session runtime _ ->
    ignore (run session "Date picker");
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      App_test.dispatch app (Lui_protocol.TextChanged (find "view.edit.date.input.editor-command", "January 1, 2000"));
      App_test.flush app;
      App_test.dispatch app (Lui_protocol.Press (find "button.outliner.autocomplete.submit"));
      App_test.flush app;
      check ~msg:"natural-language input resolves the shared date selection"
        (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
          member "value" (J.from_string payload) = `String "2000-01-01" | _ -> false)
          (App.model app).pending_effects));
    ignore (submit session "January 1, 2000"); save session;
    check ~msg:"a natural-language date creates its Journal"
      (Graph_read.journal_page_uuid (Graph_runtime.db runtime) 20000101 <> None)))
    [App_test.ios_backend; App_test.kotlin_backend]

let task_date_commands_use_the_native_sheet () =
  List.iter (fun backend -> List.iter (fun (label, field) -> R.with_runtime (fun session runtime _ ->
    ignore (start session "Edited task /");
    ignore (command session label);
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let send action = App_test.send app action; App_test.flush app in
      let apply response = match Response_snapshot.decode_response response with
        | Ok projection -> send (Model.ApplyCoreSnapshot projection)
        | Error message -> fail message in
      let effects () = (App.model app).pending_effects in
      let identifier = "native-task-date-sheet" in
      let sheet = App_test.extension_node app identifier in
      check ~msg:"slash command opens the native task date sheet" (sheet <> -1);
      let key, load_id, load = List.find_map (function
        | Model.LoadPropertyValuesEffect (id, key, payload) -> Some (key, id, payload)
        | _ -> None) (effects ()) |> Option.get in
      let dismiss_id, dismiss = match List.find_map (function
        | Model.EditorOutlinerEventEffect (id, payload)
          when member "type" (J.from_string payload) = `String "dismissAutocomplete" -> Some (id, payload)
        | _ -> None) (effects ()) with
        | Some dismissal -> dismissal
        | None -> fail "Expected a queued autocomplete dismissal" in
      check ~msg:"the picker is active before the dismissal and load" (dismiss_id < load_id
        && member "kind" (member "autocomplete" (state (snapshot session))) = `String field);
      send (Model.DequeueEffect dismiss_id);
      let response = Rpc_test.dispatch_json session "executeEffect" (J.to_string (`Assoc [
        "id", `Int dismiss_id; "kind", `String "editor-outliner-event"; "text", `String dismiss])) in
      let dismissed = result response in
      check_eq ~msg:"the dismissal clears the core picker" (member "autocomplete" (state dismissed)) `Null;
      check_eq ~msg:"the dismissal preserves the active draft" (member "title" (draft dismissed))
        (`String "Edited task ");
      apply (J.to_string response);
      send (Model.ResolveEffect (dismiss_id, true, ""));
      check_eq ~msg:"the native sheet remains open after autocomplete dismissal"
        (App_test.extension_node app identifier) sheet;
      ignore (event session "caretMoved" ["caretUTF16Offset", `Int 12]);
      apply (Rpc_session.snapshot_visible session);
      check_eq ~msg:"a late caret event does not close the native task date sheet"
        (App_test.extension_node app identifier) sheet;
      send (Model.DequeueEffect load_id);
      let dates = Rpc_test.dispatch_json session "propertyValues" load |> result in
      let column = member "column" (member "propertyValues" dates) in
      send (Model.ReceivePropertyValues (key, J.to_string column));
      send (Model.ResolveEffect (load_id, true, ""));
      App_test.dispatch app (Lui_protocol.ExtensionEvent (sheet, identifier, "submit",
        Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue "January 1, 2000 at 3pm")));
      App_test.flush app;
      let save = List.find_map (function
        | Model.NodePropertyEffect (_, name, payload) when name = key -> Some payload
        | _ -> None) (effects ()) |> Option.get in
      ignore (Rpc_test.dispatch_json session "nodeProperty" save |> result);
      let expected = Natural_date_test.reference 2000 1 1 15 0 |> Int64.of_float in
      check_eq (value runtime Q.alpha ("logseq.property/" ^ field)) (Some (Ds.Int64 expected));
      check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "Edited task ")))))
    ["Deadline", "deadline"; "Scheduled", "scheduled"])
    [App_test.ios_backend; App_test.kotlin_backend]

let date_command_accepts_typed_historical_dates () =
  List.iter (fun backend -> R.with_runtime (fun session runtime _ ->
    ignore (run session "Date picker");
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      let input = find "view.edit.date.input.editor-command" in
      check ~msg:"date commands provide a direct date input" (input <> -1);
      App_test.dispatch app (Lui_protocol.TextChanged (input, "0044-03-15")); App_test.flush app;
      App_test.dispatch app (Lui_protocol.Press (find "button.outliner.autocomplete.submit")); App_test.flush app;
      check ~msg:"historical dates can be submitted without scrolling a calendar"
        (List.exists (function Model.EditorOutlinerEventEffect (_, payload) ->
          let json = J.from_string payload in
          member "type" json = `String "submitAutocomplete" && member "value" json = `String "0044-03-15"
          | _ -> false)
          (App.model app).pending_effects));
    ignore (submit session "0044-03-15"); save session;
    check ~msg:"typed historical dates create a real journal through the date command"
      (Graph_read.journal_page_uuid (Graph_runtime.db runtime) 440315 <> None)))
    [App_test.ios_backend; App_test.kotlin_backend]

let code_commands_update_the_active_editor_style () =
  List.iter (fun backend -> List.iter (fun label -> R.with_runtime (fun session _ _ ->
    ignore (run session label);
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let editor = App_test.extension_node app "outliner-editor" in
      check ~msg:"code conversion keeps the editor mounted" (editor <> -1);
      let policy = match App_test.extension_property app editor "input-policy" with
        | Some (Lui_protocol.StringValue value) -> J.from_string value | _ -> `Null in
      check_eq ~msg:"Code, Calculator and Math commands immediately select their editor presentation"
        (member "code" policy) (`Bool (label <> "Math block"));
      check_eq ~msg:"Enter inserts a line break in Code and Calculator while Math creates a block"
        (member "multiline" policy) (`Bool (label <> "Math block")))))
    ["Code block"; "Calculator"; "Math block"]) [App_test.ios_backend; App_test.kotlin_backend]

let calculator_last_tracks_successful_lines () = R.with_runtime (fun session _ _ ->
  ignore (run session "Calculator");
  List.iter (fun (source, expected) ->
    ignore (type_at session source (Outliner_state.utf16_length source)); save session;
    let response = snapshot session in
    let block = List.find (fun block -> member "uuid" block = `String Q.alpha) (items "blocks" response) in
    let rendered = J.to_string (member "markup" block) in
    check ~msg:("calculator last follows the previous successful expression: " ^ source)
      (String_kit.includes ~sub:expected rendered);
    ignore (event session "tapBlock" ["uuid", `String Q.alpha])) [
    "6*7\nlast*3", "last*3  = 126";
    "3^2+4^2\nsqrt(last)", "sqrt(last)  = 5";
    "2*3\n# a comment\n\n   \nlast*2", "last*2  = 12";
    "2*3\ninvalid(2)\nlast*2", "last*2  = Error";
    "last+1", "last+1  = Error"])

let command_output_has_native_presentation () = R.with_runtime (fun session runtime _ ->
  let block () = List.find (fun block -> member "uuid" block = `String Q.alpha) (items "blocks" (snapshot session)) in
  ignore (start session "## Title"); save session;
  let heading level = Markup.to_yojson [Markup.Markup_emphasis (level, [Markup.Markup_text "Title"])] in
  check_eq (member "markup" (block ())) (heading "heading-2");
  check_eq (member "title" (block ())) (`String "## Title");
  ignore (start session "## Title /"); ignore (command session "Heading 3"); save session;
  check_eq (member "markup" (block ())) (heading "heading-3");
  ignore (run session "Heading 2"); save session;
  check ~msg:"heading formatting reaches the renderer"
    (String_kit.includes ~sub:"heading-2" (J.to_string (member "markup" (block ()))));
  ignore (run session "Number list"); save session;
  check_eq ~msg:"ordered list numbers reach the native bullet slot" (member "listNumber" (block ())) (`Int 1);
  ignore (run session "Calculator");
  ignore (type_at session "2 + 3 * 4" 9); save session;
  let markup = J.to_string (member "markup" (block ())) in
  check ~msg:"calculator blocks show their evaluated result" (String_kit.includes ~sub:"14" markup);
  check ~msg:"calculator blocks retain their language" (String_kit.includes ~sub:"calc" markup);
  ignore (run session "Node embed");
  ignore (choose session Q.beta);
  let markup = J.to_string (member "markup" (block ())) in
  check ~msg:"embedded nodes render their source content" (String_kit.includes ~sub:"Beta result" markup);
  check_eq ~msg:"rendered embed identity stays the wrapper UUID" (member "uuid" (block ())) (`String Q.alpha))

let embedded_outliner_bullets_open_source () = R.with_runtime (fun session runtime conn ->
  let child = "30000000-0000-4000-8000-000000000003" in
  let grandchild = "30000000-0000-4000-8000-000000000004" in
  rebase runtime conn (R.entity 102 child "Source child" @ [
    put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
    put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.beta));
    put child "block/order" (Ds.String "a0")]
    @ R.entity 103 grandchild "Grandchild" @ [
    put grandchild "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
    put grandchild "block/parent" (Ds.Ref_to (Q.ref_uuid child));
    put grandchild "block/order" (Ds.String "a0")]);
  ignore (run session "Number list"); save session;
  ignore (run session "Node embed"); ignore (choose session Q.beta);
  let response = snapshot session in
  let embedded = List.find (fun block -> member "uuid" block = `String Q.alpha) (items "blocks" response) in
  check_eq ~msg:"only linked wrapper rows carry the embed marker" (member "isEmbed" embedded) (`Bool true);
  let ordinary = List.find (fun block -> member "uuid" block = `String Q.beta) (items "blocks" response) in
  check ~msg:"source blocks retain their ordinary bullet" (member "isEmbed" ordinary <> `Bool true);
  check ~msg:"the child title is separate from the embedded source title"
    (not (String_kit.includes ~sub:"Source child" (J.to_string (member "markup" embedded))));
  List.iter (fun (backend, _ios) -> Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
    let host = Lui_app.runtime app in
    let row = App_test.descendant_with_identifier host (Lui_app.root_node app) ("outliner.block." ^ Q.alpha) in
    check ~msg:"embedded wrapper is present in the outliner" (row <> -1);
    let payload = App_test.native_row_payload app row in
    check_eq ~msg:"embed arrows take precedence over numbered bullets" (member "listNumber" payload) `Null;
    let descriptor = member "nodeIcon" payload in
    check_eq ~msg:"both platforms render the embed arrow" (member "id" descriptor) (`String "arrow-narrow-right");
    let open Lui_protocol in
    let entry = App_test.descendant_with_identifier host (Lui_app.root_node app) ("outliner.entry." ^ Q.alpha) in
    let find_child uuid = App_test.descendant_with_identifier host entry ("outliner.block." ^ uuid) in
    let child_row = find_child child in
    check ~msg:"the embedded child has its own row" (child_row <> -1);
    let grandchild_row = find_child grandchild in
    check ~msg:"the embedded outline renders the grandchild too" (grandchild_row <> -1);
    check_eq (member "depth" (App_test.native_row_payload app child_row)) (`Int 1);
    check_eq (member "depth" (App_test.native_row_payload app grandchild_row)) (`Int 2);
    let collapse =
      ExtensionEvent (App_test.native_row app row, "outliner-block-row", "collapse",
        String_map.singleton "uuid" (StringValue Q.alpha)) in
    App_test.dispatch app collapse;
    App_test.flush app;
    check_eq ~msg:"collapsing the embed hides its outline" (find_child child) (-1);
    App_test.dispatch app collapse;
    App_test.flush app;
    check ~msg:"expanding restores the embedded outline" (find_child grandchild <> -1);
    let target = member "embedSourceUuid" (App_test.native_row_payload app row) in
    check_eq ~msg:"the native bullet receives the source UUID" target (`String Q.beta);
    let event =
      ExtensionEvent (App_test.native_row app row, "outliner-block-row", "open-node",
        String_map.singleton "uuid" (StringValue (text target))) in
    App_test.dispatch app event;
    App_test.flush app;
    check_eq (App.model app).app_navigation_path [Model.NodeRoute Q.beta]))
    [App_test.ios_backend, true; App_test.kotlin_backend, false];
  ignore (event session "tapBlock" ["uuid", `String child]);
  ignore (type_at session "Updated child" 13);
  let changed = event session "saveEditing" [] in
  let embed = List.find (fun block -> member "uuid" block = `String Q.alpha) (items "blocks" changed) in
  check_eq ~msg:"saving a child refreshes the embedded outline"
    (List.map (member "title") (items "embedChildren" embed)) [`String "Updated child"];
  let response = Q.dispatch session "openNode" (J.to_string (`Assoc ["uuid", `String Q.beta])) in
  let route = Rpc_test.first_node_route response in
  let visible = List.map (fun row -> member "uuid" (member "block" row)) (items "outlinerRows" route) in
  check_eq ~msg:"the source opens with its children" visible [`String Q.beta; `String child; `String grandchild];
  let response = event session "tapBlock" ["uuid", `String Q.beta] in
  let editing = draft (Rpc_test.first_node_route response) in
  check_eq (member "uuid" editing) (`String Q.beta);
  check_eq (member "title" editing) (`String "Beta result");
  ignore (type_at session "Edited source" 13);
  save session;
  check_eq (value runtime Q.beta "block/title") (Some (Ds.String "Edited source"));
  check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "")))

let embedding_in_text_preserves_the_original_block () = R.with_runtime (fun session runtime _ ->
  ignore (start session "Keep this /");
  ignore (command session "Node embed");
  ignore (choose session Q.beta);
  let db = Graph_runtime.db runtime in
  check_eq (value runtime Q.alpha "block/title") (Some (Ds.String "Keep this "));
  check_eq (value runtime Q.alpha "block/link") None;
  check ~msg:"a nonempty target gets a separate embedded sibling" (Seq.exists (fun (d : Ds.datom) ->
    Graph_read.ref_eids db d.e "block/link" <> []) (Ds.Db.datoms db Ds.Aevt ~a:"block/link" ())))

let html_images_and_underline_render_as_content () =
  let parsed source = Markup.parse [] [] source |> Markup.to_yojson |> J.to_string in
  List.iter (fun (source, expected) -> check ~msg:(source ^ " renders its content")
    (String_kit.includes ~sub:expected (parsed source))) [
    "@@html: <strong>Hello</strong>@@", "\"type\":\"html\"";
    "![Picture](https://example.com/a.png)", "\"type\":\"image\"";
    "Before <ins>underlined</ins> after", "\"style\":\"underline\"" ]

let numbered_lists_toggle_without_changing_source_text () = R.with_runtime (fun session runtime conn ->
  let child = "30000000-0000-4000-8000-000000000003" in
  rebase runtime conn (R.entity 102 child "Numbered child" @ [
    put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
    put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.alpha)); put child "block/order" (Ds.String "a0")]);
  List.iter (fun (label, uuid) ->
    ignore (run session label); save session;
    check ~msg:label (value runtime uuid "logseq.property/order-list-type" <> None);
    ignore (run session label); save session;
    check_eq ~msg:(label ^ " toggles off") (value runtime uuid "logseq.property/order-list-type") None)
    ["Number list", Q.alpha; "Number children", child])

let numbered_list_shortcut_and_live_renumbering () = R.with_runtime (fun session runtime conn ->
  let editing response = text (member "uuid" (draft response)) in
  let find uuid response = List.find_opt (fun block -> member "uuid" block = `String uuid) (items "blocks" response) in
  let assert_marker response uuid expected =
    check_eq ~msg:("marker for " ^ uuid) (Option.map (member "listMarker") (find uuid response)) (Some expected) in
  let press uuid title caret = event session "returnPressed" ["uuid", `String uuid;
    "title", `String title; "caretUTF16Offset", `Int caret] in
  let tap uuid = ignore (event session "tapBlock" ["uuid", `String uuid]) in
  tap Q.alpha;
  let first = event session "startNumberedList" ["uuid", `String Q.alpha;
    "title", `String "1. First"; "caretUTF16Offset", `Int 8] in
  check_eq (member "title" (draft first)) (`String "First");
  check_eq (member "caretUTF16Offset" (draft first)) (`Int 5);
  assert_marker first Q.alpha (`String "1.");
  let second = press Q.alpha "First" 5 in
  let second_id = editing second in
  assert_marker second second_id (`String "2.");
  let third = press second_id "Second" 6 in
  let third_id = editing third in
  assert_marker third third_id (`String "3.");

  let bullet = press third_id "" 0 in
  check_eq ~msg:"Return on an empty top-level item exits the list in place" (editing bullet) third_id;
  assert_marker bullet third_id `Null;

  tap Q.alpha;
  let before = press Q.alpha "First" 0 in
  let inserted = editing before in
  assert_marker before inserted (`String "1.");
  assert_marker before Q.alpha (`String "2.");
  assert_marker before second_id (`String "3.");
  let backspace = event session "backspacePressed" ["uuid", `String inserted;
    "selectionLength", `Int 0; "title", `String ""] in
  assert_marker backspace inserted `Null;
  assert_marker backspace Q.alpha (`String "1.");
  assert_marker backspace second_id (`String "2.");

  tap second_id;
  let indent = event session "toolbar" ["action", `String "indent"] in
  assert_marker indent second_id (`String "a.");
  let nested = press second_id "Second" 6 in
  let empty = editing nested in
  assert_marker nested empty (`String "b.");
  let outdent = press empty "" 0 in
  check_eq ~msg:"Return on an empty nested item outdents it" (editing outdent) empty;
  assert_marker outdent empty (`String "2.");

  tap third_id;
  let buffered = press third_id "1. Buffered🙂suffix" 13 in
  let suffix = editing buffered in
  check_eq ~msg:"Return can receive a buffered shortcut and split at a UTF-16 caret"
    (member "title" (draft buffered)) (`String "suffix");
  assert_marker buffered third_id (`String "3.");
  assert_marker buffered suffix (`String "4.");
  check_eq (value runtime third_id "block/title") (Some (Ds.String "Buffered🙂"));
  let restored = Graph_runtime.create runtime.path 42 conn
    {Graph_runtime.default_options with auto_create_today = false} in
  let marker runtime uuid =
    let db = Graph_runtime.db runtime in
    Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (Graph_read.numbered_list_markers db) in
  check_eq ~msg:"pending operation replay keeps nested and sibling numbering"
    (List.map (marker restored) [Q.alpha; second_id; empty; third_id; suffix])
    (List.map (marker runtime) [Q.alpha; second_id; empty; third_id; suffix]);
  check_ok (Graph_runtime.prepare_sync runtime (List.hd (Graph_runtime.pending_operations runtime)));
  check_eq (marker runtime suffix) (Some (4, "4."));
  tap second_id;
  let grandchild_split = press second_id "Second" 6 in
  let grandchild = editing grandchild_split in
  tap grandchild;
  let grandchild_indent = event session "toolbar" ["action", `String "indent"] in
  assert_marker grandchild_indent grandchild (`String "I.");
  let second_roman = press grandchild "First roman" 11 in
  assert_marker second_roman (editing second_roman) (`String "II."))

let numbered_split_normalizes_new_hashtags () =
  R.with_runtime ~normalize_titles:true (fun session runtime _ ->
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    ignore (event session "startNumberedList" ["uuid", `String Q.alpha;
      "title", `String "1. First"; "caretUTF16Offset", `Int 8]);
    let response = event session "returnPressed" ["uuid", `String Q.alpha;
      "title", `String "First #[[Numbered topic]]"; "caretUTF16Offset", `Int 6] in
    let next = text (member "uuid" (draft response)) in
    let db = Graph_runtime.db runtime in
    let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid next)) in
    check_eq ~msg:"the numbered split creates and attaches the tag on the new block"
      (Graph_read.ref_eids db eid "block/tags"
       |> List.filter_map (fun tag -> Graph_read.string_value (Graph_read.value db tag "block/title")))
      ["Numbered topic"])

let empty_numbered_child_with_a_following_sibling_exits_in_place () =
  R.with_runtime (fun session runtime _ ->
    let tap uuid = ignore (event session "tapBlock" ["uuid", `String uuid]) in
    let press uuid title = event session "returnPressed" ["uuid", `String uuid;
      "title", `String title; "caretUTF16Offset", `Int (Outliner_state.utf16_length title)] in
    let editing result = text (member "uuid" (draft result)) in
    tap Q.alpha;
    let child = editing (press Q.alpha "1. Parent") in
    ignore (event session "toolbar" ["action", `String "indent"]);
    let following = editing (press child "Child") in
    tap child;
    let result = press child "" in
    check_eq (editing result) child;
    check_eq (value runtime child Graph_read.list_type_attr) None;
    let db = Graph_runtime.db runtime in
    let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid following)) in
    check_eq (Graph_read.numbered_list_markers db eid) (Some (1, "a.")))

let copied_urls_include_the_graph_identity () = R.with_runtime (fun session _ _ ->
  ignore (event session "longPressBlock" ["uuid", `String Q.alpha]);
  let response = event session "toolbar" ["action", `String "copyURL"] in
  let commands = items "outlinerCommands" response in
  check ~msg:"copied links identify the graph and block"
    (List.exists (fun command -> member "type" command = `String "setClipboardText"
      && member "text" command = `String ("logseq://graph/plain-1?block-id=" ^ Q.alpha)) commands))

let return_selects_completion_and_special_blocks_create_siblings () =
  R.with_runtime (fun session runtime _ ->
    ignore (start session "/h1");
    ignore (event session "returnPressed" []);
    check_eq ~msg:"Return selects the highlighted first command" (value runtime Q.alpha "logseq.property/heading") (Some (Ds.Int64 1L)));
  List.iter (fun label -> List.iter (fun (title, caret, before, after) ->
    R.with_runtime (fun session runtime _ ->
      ignore (run session label);
      let previous_ids = Graph_runtime.blocks_for_page runtime Q.page |> List.map (fun (b : Cache_model.block) -> b.uuid) in
      ignore (type_at session title caret);
      let response = event session "returnPressed" ["title", `String title; "caretUTF16Offset", `Int caret] in
      let next = text (member "uuid" (draft response)) in
      check ~msg:(label ^ " Enter focuses a new block") (next <> "" && next <> Q.alpha);
      check_eq ~msg:"Enter retains the expected content in the original block" (value runtime Q.alpha "block/title") (Some (Ds.String before));
      check_eq ~msg:"The new block receives the expected content" (value runtime next "block/title") (Some (Ds.String after));
      check_eq ~msg:"The new block starts as ordinary text" (value runtime next "logseq.property.node/display-type") None;
      check_eq ~msg:"Enter adds exactly one block"
        (List.length (Graph_runtime.blocks_for_page runtime Q.page)) (List.length previous_ids + 1)))
    ["", 0, "", ""; "x^2", 0, "x^2", ""; "x^2", 3, "x^2", "";
     "🙂A\nB", 3, "🙂A", "\nB"])
    ["Code block"; "Calculator"; "Math block"]

let special_commands_match_master_for_click_and_enter () =
  List.iter (fun (label, query, typ, language) ->
    List.iter (fun (prefix, suffix, existing_type) ->
      List.iter (fun via_enter -> R.with_runtime (fun session runtime conn ->
        Option.iter (fun typ -> rebase runtime conn [put Q.alpha "logseq.property.node/display-type" (Ds.Keyword typ)]) existing_type;
        let before = List.length (Graph_runtime.blocks_for_page runtime Q.page) in
        ignore (start session (prefix ^ query ^ suffix));
        ignore (type_at session (prefix ^ query ^ suffix) (Outliner_state.utf16_length (prefix ^ query)));
        let response = if via_enter then event session "returnPressed" [] else command session label in
        let uuid = text (member "uuid" (draft response)) in
        let remaining = prefix ^ suffix in
        let inserts = typ = "code" && (String.trim remaining <> "" || existing_type <> None) in
        check_eq ~msg:(label ^ " uses master conversion rules through both selection methods") (uuid <> Q.alpha) inserts;
        check_eq ~msg:"The slash command and query text are removed" (member "title" (draft response))
          (`String (if inserts then "" else remaining));
        check_eq (value runtime uuid "logseq.property.node/display-type") (Some (Ds.Keyword typ));
        check_eq (value runtime uuid "logseq.property.code/lang") (Option.map (fun lang -> Ds.String lang) language);
        check_eq ~msg:"Commands insert exactly one block only when master does"
          (List.length (Graph_runtime.blocks_for_page runtime Q.page)) (before + if inserts then 1 else 0);
        if inserts then check_eq ~msg:"Inserting code preserves the original prose"
          (value runtime Q.alpha "block/title") (Some (Ds.String (String.trim remaining))))) [false; true])
      ["", "", None; "Keep this ", "", None; "", " suffix", None;
       "🙂 前文 ", " 后文", None; "", "", Some "quote"])
    ["Code block", "/code", "code", None; "Calculator", "/calculator", "code", Some "calc";
     "Math block", "/math", "math", None]

let every_slash_command_removes_its_typed_query () =
  let entries = R.with_runtime (fun _ runtime _ -> Editor_command.catalog (Some (Graph_runtime.db runtime))) in
  List.iter (fun (entry : Editor_command.entry) ->
    List.iter (fun via_enter -> R.with_runtime (fun session runtime _ ->
      let prefix = "🙂 前文 " and suffix = " 后文" in
      let query = "/" ^ entry.label in
      let title = prefix ^ query ^ suffix in
      ignore (start session title);
      ignore (type_at session title (Outliner_state.utf16_length (prefix ^ query)));
      let response = if via_enter then event session "returnPressed" [] else command session entry.label in
      let active = text (member "title" (draft response)) in
      let original = match value runtime Q.alpha "block/title" with Some (Ds.String title) -> title | _ -> "" in
      check ~msg:(entry.label ^ " clears the slash and typed query")
        (not (String_kit.includes ~sub:query active) && not (String_kit.includes ~sub:query original));
      let content = match entry.action with Editor_command.Code _ -> original | _ -> active in
      check ~msg:(entry.label ^ " preserves surrounding text")
        (String.starts_with ~prefix content && String.ends_with ~suffix content))) [false; true]) entries

let code_in_text_creates_a_separate_block () = R.with_runtime (fun session runtime _ ->
  ignore (start session "Keep this /");
  ignore (command session "Code block");
  check_eq ~msg:"a code command preserves prose and trims its edges on leaving editing" (value runtime Q.alpha "block/title") (Some (Ds.String "Keep this"));
  check_eq (value runtime Q.alpha "logseq.property.node/display-type") None;
  check ~msg:"the code editor gets its own sibling" (List.exists (fun (b : Cache_model.block) ->
    b.uuid <> Q.alpha && b.display_type = Some "code") (Graph_runtime.blocks_for_page runtime Q.page)))

let shared_panel_for_commands_pages_and_tags () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    List.iter (fun title -> ignore (start session title);
      Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
        let host = Lui_app.runtime app in
        let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
        check ~msg:title (find "toolbar.outliner.autocomplete" <> -1);
        check ~msg:"every completion offers explicit dismissal" (find "button.outliner.autocomplete.dismiss" <> -1);
        App_test.dispatch app (Lui_protocol.Press (find "button.outliner.autocomplete.dismiss"));
        App_test.flush app;
        check ~msg:"dismissal preserves editing" ((App.model app).Model.outliner_editing <> None)))
      ["/"; "[[Al"; "#Pro"])) [App_test.ios_backend; App_test.kotlin_backend]

let page_placeholders_are_lazy_and_editable () =
  List.iter (fun backend ->
    List.iter (fun (title, children, expected) ->
      let block = `Assoc ["uuid", `String "last"; "title", `String title;
        "pageId", `String Q.page; "parentId", `String Q.page] in
      let response = J.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
        "selectedGraphId", `String "graph";
        "selectedPage", `Assoc ["uuid", `String Q.page; "title", `String "A page"];
        "outlinerRows", `List (if title = "<empty-page>" then [] else
          [`Assoc ["block", block; "depth", `Int 0; "hasChildren", `Bool children]])]]) in
      Q.with_ui backend response (fun app ->
        let host = Lui_app.runtime app in
        let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
        let placeholder = find ("button.outliner.placeholder." ^ Q.page) in
        check_eq ~msg:("placeholder for " ^ title) (placeholder <> -1) expected;
        check_eq ~msg:"reading never creates a block" (App.model app).pending_effects [];
        if expected then begin
          App_test.dispatch app (Lui_protocol.Press placeholder); App_test.flush app;
          check ~msg:"one tap starts block creation and editing"
            (List.exists (function Model.AddRootBlockEffect (_, uuid) -> uuid = Q.page | _ -> false)
              (App.model app).pending_effects)
        end)) ["<empty-page>", false, true; "Last text", false, true;
          "", false, false; "", true, true]
  ) [App_test.ios_backend; App_test.kotlin_backend];
  R.with_runtime (fun session runtime _ ->
    let before = Graph_runtime.blocks_for_page runtime Q.page in
    let response = event session "addRootBlock" ["uuid", `String Q.page] in
    let uuid = text (member "uuid" (draft response)) in
    check ~msg:"the newly inserted block is immediately focused" (uuid <> "");
    let after = Graph_runtime.blocks_for_page runtime Q.page in
    check_eq (List.length after) (List.length before + 1);
    check_eq (List.find (fun (b : Cache_model.block) -> b.uuid = uuid) after).title "")

let empty_journal_pages_keep_their_heading () =
  List.iter (fun backend ->
    let response = J.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
      "selectedGraphId", `String "graph"; "outlinerRows", `List [];
      "emptyJournals", `List [`Assoc ["uuid", `String Q.page; "title", `String "Today";
        "journalDay", `Int 20261022]]]]) in
    Q.with_ui backend response (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      check ~msg:"an existing day remains visible even with no blocks"
        (find ("button.journal." ^ Q.page) <> -1);
      let placeholder = find ("button.outliner.placeholder." ^ Q.page) in
      check ~msg:"an empty day offers the same editable placeholder" (placeholder <> -1);
      check_eq ~msg:"empty journals keep the same title spacing"
        (App_test.property_int host (find "spacer.page-title") Lui_protocol.HeightValue) 20;
      check_eq ~msg:"rendering an empty journal has no writes" (App.model app).pending_effects [];
      App_test.dispatch app (Lui_protocol.Press placeholder); App_test.flush app;
      check ~msg:"the empty day is the insertion destination"
        (List.exists (function Model.AddRootBlockEffect (_, uuid) -> uuid = Q.page | _ -> false)
          (App.model app).pending_effects))) [App_test.ios_backend; App_test.kotlin_backend]

let zoom_placeholder_creates_a_child_in_the_same_page () = R.with_runtime (fun session runtime _ ->
  let response = event session "addRootBlock" ["uuid", `String Q.alpha] in
  let uuid = text (member "uuid" (draft response)) in
  check ~msg:"zoom insertion focuses the new child" (uuid <> "");
  let child = List.find (fun (block : Cache_model.block) -> block.uuid = uuid)
    (Graph_runtime.blocks_for_page runtime Q.page) in
  check_eq child.parent_id (Some Q.alpha);
  check_eq child.page_id Q.page)

let editing_hides_only_its_own_page_placeholder () =
  List.iter (fun backend ->
    let response = J.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
      "selectedGraphId", `String "graph";
      "outlinerState", `Assoc ["editing", `Assoc ["uuid", `String "editing"; "title", `String "Hello"; "caretUTF16Offset", `Int 5]];
      "outlinerRows", `List [`Assoc ["depth", `Int 0; "block", `Assoc [
        "uuid", `String "editing"; "title", `String "Hello"; "pageId", `String Q.page;
        "journalTitle", `String "Today"; "journalDay", `Int 20261023]]];
      "emptyJournals", `List [`Assoc ["uuid", `String "empty-day"; "title", `String "Yesterday"; "journalDay", `Int 20261022]]]]) in
    Q.with_ui backend response (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      check ~msg:"the fixture is actually editing" ((App.model app).outliner_editing <> None);
      check_eq ~msg:"editing hides the current page placeholder" (find ("button.outliner.placeholder." ^ Q.page)) (-1);
      check ~msg:"editing leaves placeholders for other empty days visible"
        (find "button.outliner.placeholder.empty-day" <> -1);
      check ~msg:"empty journal headings remain visible while editing" (find "button.journal.empty-day" <> -1)))
    [App_test.ios_backend; App_test.kotlin_backend]

let repeated_placeholder_taps_create_one_editor () =
  let model = Model.update (Model.initial ()) (Model.AddRootBlock "page") in
  let repeated = Model.update model (Model.AddRootBlock "page") in
  check_eq ~msg:"rapid taps cannot insert multiple empty blocks" repeated.pending_effects model.pending_effects

let empty_journals_are_projected_without_writes () = R.with_runtime (fun _ runtime conn ->
  let uuid = "50000000-0000-4000-8000-000000000001" in
  let day = Cache_model.journal_day_for_ms (Session_types.now_ms ()) in
  rebase runtime conn (R.entity 200 uuid "Today" @ [put uuid "block/name" (Ds.String "today");
    put uuid "block/journal-day" (Ds.Int64 (Int64.of_int day))]);
  let pending = Graph_runtime.pending_operations runtime in
  let session = Rpc_session.create_session {Rpc_session.default_options with
    graph_db = Some (fun () -> Some (Graph_runtime.db runtime));
    graph_blocks = Some (fun () -> Some (Graph_runtime.blocks runtime));
    graph_node_destination = Some (Graph_runtime.node_destination runtime);
    empty_journals = Some (fun () -> Graph_runtime.empty_journals runtime)} in
  let response = snapshot session in
  check ~msg:"the current empty journal is projected independently of its blocks"
    (List.exists (fun page -> member "uuid" page = `String uuid) (items "emptyJournals" response));
  let opened = Q.dispatch session "openNode" (J.to_string (`Assoc ["uuid", `String uuid])) in
  check_eq ~msg:"the empty journal screen has a day to format"
    (List.map (member "journalDay") (items "nodeRoutes" opened)) [`Int day];
  check_eq (Graph_runtime.pending_operations runtime) pending)

let empty_journals_keep_the_graph_format_outside_history () = R.with_runtime ~search:true (fun _ runtime conn ->
  let old = "50000000-0000-4000-8000-000000000002" and recent = "50000000-0000-4000-8000-000000000003" in
  let now = Session_types.now_ms () in
  let day = 20001021 in
  let journal eid uuid day = R.entity eid uuid (Journal.day_title day) @ [
    put uuid "block/name" (Ds.String (Journal.day_title day));
    put uuid "block/journal-day" (Ds.Int64 (Int64.of_int day))] in
  rebase runtime conn (journal 201 old day @ journal 202 recent 20001022);
  (match Graph_runtime.set_page_favorite runtime old true "old-journal-favorite" now with
   | Ok () -> () | Error message -> fail message);
  let session = Rpc_session.create_session {Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some Rpc_test.plain_graph_catalog);
    graph_db = Some (fun () -> Some (Graph_runtime.db runtime));
    graph_blocks = Some (fun () -> Some (Graph_runtime.blocks runtime));
    graph_page_blocks = Some (fun uuid -> Some (Graph_runtime.blocks_for_page runtime uuid));
    graph_sidebar_pages = Some (fun () -> Some (Graph_runtime.sidebar_pages runtime));
    graph_search = Some (Graph_runtime.search runtime);
    graph_node_destination = Some (Graph_runtime.node_destination runtime);
    empty_journals = Some (fun () -> Graph_runtime.empty_journals runtime)} in
  ignore (Rpc_test.configure_plain_session session);
  let initial = snapshot session in
  let ids field = List.map (member "uuid") (items field initial) in
  check (List.mem (`String old) (ids "favorites"));
  check (not (List.mem (`String old) (ids "emptyJournals")));
  let search_query = "Oc" in
  let search_response = Rpc_test.dispatch_json session "searchNodes" search_query in
  let search = Result.get_ok (Response_snapshot.decode_response (J.to_string search_response)) in
  check ~msg:"search projects the journal day alongside the title"
    (List.exists (fun (hit : Model.search_hit) -> hit.hit_uuid = old && hit.hit_journal_day = Some day) search.search_results);
  let opened = Rpc_test.dispatch_json session "selectPage" old in
  let data = result opened in
  check_eq (items "outlinerRows" data) [];
  check_eq (member "selectedPageJournalDay" data) (`Int day);
  List.iter (fun backend -> Q.with_ui backend (J.to_string opened) (fun app ->
    App_test.send app (Model.ChooseSettingsLanguage "fr");
    App_test.flush app;
    let host = Lui_app.runtime app in
    let root = Lui_app.root_node app in
    let find id = App_test.descendant_with_identifier host root id in
    let sidebar_title uuid = App_test.property_string host (find ("link.sidebar.page." ^ uuid)) Lui_protocol.AccessibilityLabel in
    check_eq (sidebar_title old) "Oct 21st, 2000";
    check_eq (sidebar_title recent) "Oct 22nd, 2000";
    let detail = find "layout.selected-page.title" in
    let heading = App_test.descendant_with_identifier host detail "title.selected-page" in
    check_eq (App_test.property_string host heading Lui_protocol.TextValue) "Oct 21st, 2000";
    App_test.send app Model.OpenSearch;
    App_test.send app (Model.ChangeSearchQuery search_query);
    App_test.send app (Model.ApplySearchResults (search_query, search.search_results));
    App_test.flush app;
    check_eq (App_test.property_string host (find ("search.result.title." ^ old)) Lui_protocol.TextValue) "Oct 21st, 2000";
    App_test.send app (Model.ChooseSettingsLanguage "zh-CN");
    App_test.flush app;
    check_eq (App_test.property_string host (find ("search.result.title." ^ old)) Lui_protocol.TextValue) "Oct 21st, 2000"))
    [App_test.ios_backend; App_test.kotlin_backend])

let display_titles_resolve_references_without_changing_source () = R.with_runtime (fun session runtime conn ->
  let nested = "60000000-0000-4000-8000-000000000001" in
  let cycle = "60000000-0000-4000-8000-000000000002" in
  let favorite = "60000000-0000-4000-8000-000000000004" in
  let source = "Read [[" ^ nested ^ "]]" in
  rebase runtime conn (R.entity 201 nested ("[[" ^ Q.beta ^ "]] notes") @
    R.entity 202 cycle ("[[" ^ cycle ^ "]]") @
    R.entity 204 favorite "" @ [
    put favorite "block/page" (Ds.Ref (Option.get (Graph_read.favorite_page_eid (Graph_runtime.db runtime))));
    put favorite "block/link" (Ds.Ref_to (Q.ref_uuid Q.page));
    put Q.page "block/title" (Ds.String source);
    put Q.alpha "block/title" (Ds.String source);
    put Q.alpha "block/refs" (Ds.Ref_to (Q.ref_uuid nested))]);
  let db = Graph_runtime.db runtime in
  let page = fst (Option.get (Graph_read.node_destination (fun x -> Ok x) db Q.page)) in
  check_eq ~msg:"scene titles resolve nested UUID references" page.title "Read Beta result notes";
  let sidebar = Graph_read.sidebar_pages (fun x -> Ok x) db in
  check_eq ~msg:"favorites use the same display title" (List.hd sidebar.favorites).title page.title;
  let table = R.find_view R.table_view (R.read session) in
  let row = List.find (fun row -> member "uuid" (member "block" row) = `String Q.alpha) (items "rows" table) in
  let name = List.find (fun p -> member "attr" p = `String "block/title") (items "properties" row) in
  check_eq ~msg:"table names resolve UUID references" (member "text" name) (`String page.title);
  check_eq ~msg:"gallery names use a resolved display title"
    (member "displayTitle" (member "block" row)) (`String page.title);
  check_eq ~msg:"editing and syncing retain the original reference syntax"
    (member "title" (member "block" row)) (`String source);
  let cycle_id = Option.get (Ds.entid db "block/uuid" (Ds.Uuid cycle)) in
  let cycle_summary = Option.get (Graph_read.entity_summary (fun x -> Ok x) db cycle_id) in
  check ~msg:"cyclic title references remain bounded" (String.length cycle_summary.title < 100))

let saved_views_use_an_intrinsic_native_select () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    let views = R.read ~owner:Q.project ~feature:"class-objects" session in
    let response = J.to_string (`Assoc ["ok", `Bool true; "result", `Assoc [
      "selectedGraphId", `String "graph";
      "selectedPage", `Assoc ["uuid", `String Q.project; "title", `String "Project"];
      "selectedPageIsTag", `Bool true; "resultViews", views; "outlinerRows", `List []]]) in
    Q.with_ui backend response (fun app ->
      let host = Lui_app.runtime app in
      let root = Lui_app.root_node app in
      let find id = App_test.descendant_with_identifier host root id in
      check_eq ~msg:"view selection no longer mounts a tab bar" (find ("view.tabs." ^ Q.project)) (-1);
      let select = find ("view.select." ^ Q.project) in
      check ~msg:"view names use one native selection menu" (select <> -1);
      check ~msg:"the selection trigger keeps its intrinsic width"
        (App_test.property_float host select Lui_protocol.GrowValue <= 0.0))))
    [App_test.ios_backend; App_test.kotlin_backend]

let command_groups_follow_master_order () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    let response = start session "/" in
    let commands = choices response in
    let groups = List.filter_map (fun candidate -> match member "group" candidate with
      | `String title -> Some title | _ -> None) commands in
    check_eq ~msg:"master group order survives command exclusions" groups
      ["BASIC"; "FORMAT"; "Heading"; "TASK STATUS"; "TASK DATE"; "PRIORITY"; "TIME & DATE"; "LIST TYPE"; "ADVANCED"];
    let labels = List.map (fun candidate -> text (member "label" candidate)) commands in
    let before a b =
      check ~msg:(a ^ " precedes " ^ b) (Option.get (List.find_index ((=) a) labels) < Option.get (List.find_index ((=) b) labels)) in
    before "Link" "Image link"; before "Image link" "Underline"; before "Heading 6" "Clear heading";
    before "Low" "No priority"; before "Calculator" "Template"; before "Embed Twitter tweet" "Cloze";
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      List.iter (fun group -> check ~msg:("native group header " ^ group)
        (App_test.descendant_with_identifier host (Lui_app.root_node app) ("outliner.autocomplete.group." ^ group) <> -1)) groups);
    let response = start session "/head" in
    check ~msg:"master search uses relevance without group headers"
      (List.for_all (fun candidate -> member "group" candidate = `Null) (choices response))))
    [App_test.ios_backend; App_test.kotlin_backend]

let enter_on_a_parent_matches_master_placement () =
  List.iter (fun (collapsed, caret, expected_parent, expected_title) -> R.with_runtime (fun session runtime conn ->
    let child = "70000000-0000-4000-8000-000000000001" in
    rebase runtime conn (R.entity 220 child "Existing child" @ [
      put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
      put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.alpha)); put child "block/order" (Ds.String "a0")]);
    if collapsed then ignore (event session "toggleCollapsed" ["uuid", `String Q.alpha]);
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    ignore (type_at session "Hello" caret);
    let response = event session "returnPressed" [] in
    let uuid = text (member "uuid" (draft response)) in
    let blocks = Graph_runtime.blocks_for_page runtime Q.page in
    let created = List.find (fun (b : Cache_model.block) -> b.uuid = uuid) blocks in
    check_eq ~msg:"Enter chooses the same parent as master" created.parent_id (Some expected_parent);
    check_eq created.title expected_title;
    let existing = List.find (fun (b : Cache_model.block) -> b.uuid = child) blocks in
    check_eq ~msg:"existing children keep their identity and parent" existing.parent_id (Some Q.alpha);
    if expected_parent = Q.alpha then check ~msg:"the new child comes before existing children" (created.order < existing.order);
    if caret = 0 then begin
      let parent = List.find (fun (b : Cache_model.block) -> b.uuid = Q.alpha) blocks in
      check_eq ~msg:"Enter at the start preserves the original block" parent.title "Hello";
      check ~msg:"Enter at the start inserts above the parent" (created.order < parent.order)
    end;
    List.iter (fun operation -> match Graph_runtime.prepare_sync runtime operation with
      | Ok _ -> () | Error message -> fail message) (Graph_runtime.pending_operations runtime)))
    [false, 5, Q.alpha, ""; false, 2, Q.alpha, "llo"; true, 5, Q.page, ""; false, 0, Q.page, ""]

let enter_keeps_the_editor_inside_the_zoom_root () =
  List.iter (fun (title, caret, nested, collapsed, has_child) -> R.with_runtime (fun session runtime conn ->
    let child = "70000000-0000-4000-8000-000000000003" in
    rebase runtime conn ([put Q.alpha "block/title" (Ds.String title)]
      @ (if nested then [put Q.alpha "block/parent" (Ds.Ref_to (Q.ref_uuid Q.beta))] else [])
      @ (if has_child then R.entity 222 child "Existing child" @ [
        put child "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
        put child "block/parent" (Ds.Ref_to (Q.ref_uuid Q.alpha)); put child "block/order" (Ds.String "a0")] else []));
    ignore (result (Rpc_test.dispatch_json session "openNode"
      (J.to_string (`Assoc ["uuid", `String Q.alpha]))));
    if collapsed then ignore (event session "toggleCollapsed" ["uuid", `String Q.alpha]);
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    let response = event session "returnPressed" ["uuid", `String Q.alpha;
      "title", `String title; "caretUTF16Offset", `Int caret] in
    let route = Rpc_test.first_node_route response in
    let uuid = text (member "uuid" (draft route)) in
    check ~msg:"Enter focuses a new block within the zoomed outline" (uuid <> "" && uuid <> Q.alpha);
    let blocks = Graph_runtime.blocks_for_page runtime Q.page in
    let created = List.find (fun (b : Cache_model.block) -> b.uuid = uuid) blocks in
    check_eq ~msg:"Enter on the zoom root creates a child, not a hidden sibling" created.parent_id (Some Q.alpha);
    let index = Outliner_state.byte_index_of_utf16 title caret in
    check_eq (value runtime Q.alpha "block/title") (Some (Ds.String (String.sub title 0 index)));
    check_eq created.title (String.sub title index (String.length title - index));
    check ~msg:"the newly focused child is visible without leaving the zoom"
      (List.exists (fun row -> member "uuid" (member "block" row) = `String uuid) (items "outlinerRows" route));
    if has_child then begin
      let existing = List.find (fun (b : Cache_model.block) -> b.uuid = child) blocks in
      check ~msg:"insertion precedes existing children" (created.order < existing.order)
    end;
    ignore (type_at session "" 0);
    let continued = event session "returnPressed" ["uuid", `String uuid; "title", `String ""; "caretUTF16Offset", `Int 0] in
    let route = Rpc_test.first_node_route continued in
    let focused = text (member "uuid" (draft route)) in
    let blocks = Graph_runtime.blocks_for_page runtime Q.page in
    List.iter (fun id ->
      let block = List.find (fun (b : Cache_model.block) -> b.uuid = id) blocks in
      check_eq ~msg:"empty Return cannot outdent across the zoom boundary" block.parent_id (Some Q.alpha)) [uuid; focused];
    check ~msg:"continuing from an empty child keeps the editor visible"
      (List.exists (fun row -> member "uuid" (member "block" row) = `String focused) (items "outlinerRows" route))))
    ["Hello", 5, false, false, false; "Hello", 2, false, false, false;
     "Hello", 0, false, false, false; "Hello", 5, false, true, true;
     "", 0, true, false, false]

let backspace_at_start_keeps_the_caret_at_the_merge_boundary () =
  List.iter (fun (previous_title, nested, collapsed, has_children) -> R.with_runtime (fun session runtime conn ->
    let descendant = "70000000-0000-4000-8000-000000000002" in
    rebase runtime conn ([put Q.alpha "block/title" (Ds.String previous_title);
      put Q.beta "block/title" (Ds.String "Hello")]
      @ (if nested then [put Q.beta "block/parent" (Ds.Ref_to (Q.ref_uuid Q.alpha))] else [])
      @ (if has_children then R.entity 221 descendant "Preserved child" @ [
        put descendant "block/page" (Ds.Ref_to (Q.ref_uuid Q.page));
        put descendant "block/parent" (Ds.Ref_to (Q.ref_uuid Q.beta));
        put descendant "block/order" (Ds.String "a0")] else []));
    if collapsed then ignore (event session "toggleCollapsed" ["uuid", `String Q.beta]);
    ignore (event session "tapBlock" ["uuid", `String Q.beta]);
    ignore (type_at session "Hello" 0);
    let response = event session "backspacePressed" ["title", `String "Hello"; "selectionLength", `Int 0] in
    let blocks = Graph_runtime.blocks_for_page runtime Q.page in
    if has_children then begin
      check_eq ~msg:"A parent remains in edit mode" (member "uuid" (draft response)) (`String Q.beta);
      check_eq (member "title" (draft response)) (`String "Hello");
      check_eq (member "caretUTF16Offset" (draft response)) (`Int 0);
      check_eq ~msg:"Backspace stages no destructive operation" (Graph_runtime.pending_operations runtime) [];
      check (List.exists (fun (b : Cache_model.block) -> b.uuid = Q.beta) blocks);
      check_eq ~msg:"The child keeps its original parent"
        (List.find (fun (b : Cache_model.block) -> b.uuid = descendant) blocks).parent_id (Some Q.beta)
    end else begin
      check_eq ~msg:"A leaf still merges into the previous block" (member "uuid" (draft response)) (`String Q.alpha);
      check_eq (member "title" (draft response)) (`String (previous_title ^ "Hello"));
      check_eq ~msg:"Caret remains at the native UTF-16 merge boundary"
        (member "caretUTF16Offset" (draft response)) (`Int (Outliner_state.utf16_length previous_title));
      check (not (List.exists (fun (b : Cache_model.block) -> b.uuid = Q.beta) blocks))
    end))
    ["World", false, false, false; "中文🙂", false, true, false; "Parent", true, false, false;
     "World", false, false, true; "中文🙂", false, true, true; "Parent", true, false, true]

let unrelated_edit_does_not_create_issue_number_tags () = R.with_runtime (fun session runtime conn ->
  let source = {|Design question (reporter asks A vs B), not auto-fixed: A = text export writes the deprecated macro as text ("- Groceries {{embed [[Shopping]]}}") so export→paste round-trips (3 export-test assertions change); B = keep expanding as now. Reporter offers the PR for A. Related umbrella db-test#1442 (reporter withdrew symptom patches incl. #13730/#[[13732)]]. Needs Tienson decision before a code PR.|} in
  rebase runtime conn [put Q.alpha "block/title" (Ds.String source)];
  let session = Rpc_session.create_session { (Rpc_session.host session) with
    graph_normalize_titles = Some (Graph_runtime.normalize_titles runtime) } in
  ignore (Rpc_test.configure_plain_session session);
  Q.open_results session;
  let before = Graph_runtime.db runtime in
  let tags () = List.of_seq (Ds.Db.datoms (Graph_runtime.db runtime) Ds.Aevt ~a:"block/tags" ()) in
  let original_tags = tags () in
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  let updated = source ^ " 1" in
  ignore (type_at session updated (Outliner_state.utf16_length updated));
  save session;
  check_eq ~msg:"appending 1 cannot rewrite existing issue references"
    (value runtime Q.alpha "block/title") (Some (Ds.String updated));
  check_eq ~msg:"the edit cannot create or assign accidental tag entities" (tags ()) original_tags;
  List.iter (fun name ->
    check_eq ~msg:("no accidental tag: " ^ name)
      (Ds.entid (Graph_runtime.db runtime) "block/name" (Ds.String name))
      (Ds.entid before "block/name" (Ds.String name))) ["1442"; "13730/"; "13732)"])

let task_dates_are_visible_and_editable_in_the_outline () =
  List.iter (fun backend -> R.with_runtime (fun session runtime _ ->
    List.iter (fun label -> ignore (run session label); ignore (submit session "1792719000000"); save session)
      ["Scheduled"; "Deadline"];
    let response = snapshot session in
    let block = List.find (fun block -> member "uuid" block = `String Q.alpha) (items "blocks" response) in
    let dates = items "properties" (member "taskDates" block) in
    check_eq ~msg:"ordinary outline rows include populated task dates" (List.length dates) 2;
    List.iter (fun date -> let value = text (member "text" date) in
      check ~msg:"dates are local labels rather than numeric timestamps" (value <> "" && not (String_kit.includes ~sub:"1792719000000" value))) dates;
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app) id in
      List.iter (fun attr ->
        let value = find ("property.value." ^ Q.alpha ^ "." ^ attr) in
        check ~msg:"task date is visible before zooming in" (value <> -1);
        let label = find ("property.label." ^ Q.alpha ^ "." ^ attr) in
        check_eq ~msg:"task date keys use compact icons" (App_test.property_string host label Lui_protocol.IconName)
          ("app:" ^ if attr = "logseq.property/scheduled" then "calendar" else "deadline");
        check ~msg:"date text uses a readable month rather than a numeric date"
          (not (String_kit.includes ~sub:"2026-10-" (App_test.property_string host value Lui_protocol.TextValue)));
        App_test.dispatch app (Lui_protocol.Press value); App_test.flush app;
        let identifier = "native-task-date-sheet" in
        let node = App_test.extension_node app identifier in
        check ~msg:"compact task dates open the same half-sheet as the editor toolbar" (node <> -1);
        App_test.dispatch app (Lui_protocol.ExtensionEvent (node, identifier, "dismiss", Lui_protocol.String_map.empty));
        App_test.flush app)
        ["logseq.property/scheduled"; "logseq.property/deadline"]);
    ignore (Q.dispatch session "openNode" (Yojson.Basic.to_string (`Assoc ["uuid", `String Q.alpha])));
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      App_test.send app (Model.RequestAppNode Q.alpha);
      let snapshot = match Response_snapshot.decode_response (Rpc_session.snapshot_visible session) with
        | Ok value -> value | Error message -> fail message in
      App_test.send app (Model.ApplyCoreSnapshot snapshot); App_test.flush app;
      let host = Lui_app.runtime app in
      let screen = App_test.descendant_with_identifier host (Lui_app.root_node app) "screen.node" in
      let find id = App_test.descendant_with_identifier host screen id in
      let expand = find ("properties.expand." ^ Q.alpha) in
      if expand <> -1 then (App_test.dispatch app (Lui_protocol.Press expand); App_test.flush app);
      List.iter (fun (attr, title) ->
        let label = find ("property.label." ^ Q.alpha ^ "." ^ attr) in
        check ~msg:"zoomed task dates use ordinary property labels" (label <> -1);
        check_eq ~msg:"zoomed task date key is text rather than an icon" (App_test.node host label) (Some Lui_protocol.Text);
        check_eq (App_test.property_string host label Lui_protocol.TextValue) title)
        ["logseq.property/scheduled", "Scheduled"; "logseq.property/deadline", "Deadline"]);
    check ~msg:"displaying task dates does not add extra semantic writes" (List.length (Graph_runtime.pending_operations runtime) < 10)))
    [App_test.ios_backend; App_test.kotlin_backend]

let editor_task_date_buttons_follow_task_membership () =
  List.iter (fun backend -> R.with_runtime (fun session runtime conn ->
    ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let host = Lui_app.runtime app in
      let find id = App_test.descendant_with_identifier host (Lui_app.root_node app)
        ("button.outliner.editor." ^ id) in
      let expect_dates visible =
        check ~msg:"the Task action remains available" (find "task" <> -1);
        List.iter (fun field ->
          check_eq ~msg:("visibility of " ^ field) (find field <> -1) visible)
          ["scheduled"; "deadline"] in
      let refresh () =
        match Response_snapshot.decode_response (Rpc_session.snapshot_visible session) with
        | Ok projection ->
          App_test.send app (Model.ApplyCoreSnapshot projection);
          App_test.flush app
        | Error message -> fail message in
      expect_dates false;
      let subclass = "10000000-0000-4000-8000-000000000099" in
      let tag = Ds.Ref_to (Q.ref_uuid subclass) in
      rebase runtime conn [
        Ds.Add (Ds.Entity_id 900099, "block/uuid", Ds.Uuid subclass);
        put subclass "block/title" (Ds.String "Follow-up");
        put subclass "logseq.property.class/extends" (Ds.Ref_to (Ds.Ident "logseq.class/Task"));
        put Q.alpha "block/tags" tag];
      refresh ();
      expect_dates true;
      rebase runtime conn [
        Ds.Retract (Q.ref_uuid Q.alpha, "block/tags", Some tag);
        put Q.alpha "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.todo"))];
      refresh ();
      expect_dates false)))
    [App_test.ios_backend; App_test.kotlin_backend]

let journal_task_dates_partition_and_recover () = R.with_runtime (fun _ runtime conn ->
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let date uuid attr time = put uuid attr (Ds.Int64 time) in
  let now = Int64.to_int (local 20261123) in
  let scheduled = Journal_task_dates.scheduled and deadline = Journal_task_dates.deadline in
  rebase runtime conn [
    date Q.alpha scheduled (local 20261122); date Q.alpha deadline (local 20261124);
    date Q.beta deadline (Int64.add (local 20261130) 36000000L)];
  let db = Graph_runtime.db runtime in
  let cache = Journal_task_dates.create_cache () in
  let project ?read_rows ?(graph = "tasks") ?(force = false) () =
    Journal_task_dates.project ?read_rows cache ~graph ~now ~force db in
  let successful = project () in
  let uuids section response = List.map (member "uuid") (items section response) in
  List.iter (fun section -> check_eq (member section successful) `Null)
    ["overdue"; "doing"; "planned"];
  check_eq (uuids "today" successful) [`String Q.alpha];
  check_eq (List.sort compare (uuids "upcoming" successful))
    (List.sort compare [`String Q.alpha; `String Q.beta]);
  let display = member "block" (List.hd (items "today" successful)) in
  check_eq (member "uuid" display) (`String Q.alpha);
  check ~msg:"agenda retains rich block markup"
    (List.exists (fun part -> member "type" part = `String "emphasis") (items "markup" display));
  check ~msg:"dated blocks without status still render the graph's default status"
    (member "status" display <> `Null);
  let other_graph = project ~graph:"other"
    ~read_rows:(fun _ _ _ -> `List [], `List [], `Null) () in
  check_eq (uuids "today" other_graph) [];
  check_eq ~msg:"revisiting an unchanged resident graph reuses its task projection"
    (project ~read_rows:(fun _ _ _ -> failwith "cache miss") ()) successful;
  let broken = project ~read_rows:(fun _ _ _ -> failwith "injected task query failure") ~force:true () in
  check_eq (member "error" broken) (`Bool true);
  check_eq (member "retained" broken) (`Bool true);
  check_eq (member "today" broken) (member "today" successful);
  check_eq (member "upcoming" broken) (member "upcoming" successful);
  let other = project ~graph:"unvisited" ~read_rows:(fun _ _ _ -> failwith "injected initial failure") () in
  check_eq (member "retained" other) (`Bool false);
  check_eq (uuids "today" other) [];
  check_eq (member "error" (project ~force:true ())) (`Bool false))

let block_selection_toggles_with_haptic_feedback () = R.with_runtime (fun session _ _ ->
  let block_event kind uuid = event session kind ["uuid", `String uuid] in
  let check_selection response uuids =
    let selected = items "selectedBlockIds" (state response) |> List.map text |> List.sort String.compare in
    check_eq selected (List.sort String.compare uuids);
    let haptics = List.filter (fun value -> member "type" value = `String "haptic")
        (items "outlinerCommands" response) in
    check_eq (List.map (member "style") haptics) [`String "selection"] in
  let swipe = block_event "toggleBlockSelection" and tap = block_event "tapBlock" in
  check_selection (swipe Q.alpha) [Q.alpha];
  check_selection (tap Q.beta) [Q.alpha; Q.beta];
  check_selection (swipe Q.alpha) [Q.beta];
  check_selection (tap Q.beta) [];
  check_selection (swipe Q.beta) [Q.beta];
  check_selection (swipe Q.beta) [];
  let ordinary_tap = tap Q.alpha in
  check_eq (items "outlinerCommands" ordinary_tap) [];
  check_eq (member "uuid" (draft ordinary_tap)) (`String Q.alpha))

let block_menu_targets_the_pressed_selection () = R.with_runtime (fun session _ _ ->
  let select uuid = ignore (event session "toggleBlockSelection" ["uuid", `String uuid]) in
  let copy uuid =
    let response = event session "blockToolbar" ["uuid", `String uuid; "action", `String "copyReference"] in
    match List.find_opt (fun command -> member "type" command = `String "setClipboardReferences")
        (items "outlinerCommands" response) with
    | Some command -> items "uuids" command |> List.map text |> List.sort String.compare
    | None -> fail "Expected the copy reference command" in
  select Q.alpha;
  check_eq ~msg:"a menu on another block targets that block" (copy Q.beta) [Q.beta];
  select Q.beta;
  check_eq ~msg:"a menu on a selected block applies to the selection"
    (copy Q.beta) (List.sort String.compare [Q.alpha; Q.beta]))

let selected_task_ids_exclude_ordinary_blocks () = R.with_runtime (fun session runtime conn ->
  let task uuid = put uuid "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Task")) in
  rebase runtime conn [task Q.alpha;
    put Q.beta "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.doing"))];
  let tasks response = member "selectedTaskBlockIds" (state response) in
  let long_press uuid = event session "longPressBlock" ["uuid", `String uuid] in
  check_eq ~msg:"a plain block with a status is excluded"
    (tasks (long_press Q.beta)) (`List []);
  check_eq ~msg:"a Task is included before either date exists"
    (tasks (long_press Q.alpha)) (`List [`String Q.alpha]);
  let mixed = event session "tapBlock" ["uuid", `String Q.beta] in
  check_eq ~msg:"a mixed selection projects only its Tasks" (tasks mixed) (`List [`String Q.alpha]);
  rebase runtime conn [task Q.beta];
  check_eq ~msg:"the same selection includes both blocks once both are Tasks"
    (tasks (snapshot session)) (`List (List.map (fun uuid -> `String uuid)
      (List.sort String.compare [Q.alpha; Q.beta]))))

let task_tabs_follow_status_and_due_dates () = R.with_runtime (fun _ runtime conn ->
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let status uuid choice = put uuid "logseq.property/status"
    (Ds.Ref_to (Ds.Ident ("logseq.property/status." ^ choice))) in
  let date uuid day = put uuid Journal_task_dates.deadline (Ds.Int64 (local day)) in
  rebase runtime conn [
    status Q.alpha "doing"; status Q.beta "doing"; status Q.owner "doing";
    status Q.definition "canceled"; date Q.beta 20261124; date Q.owner 20261122;
    date Q.definition 20261122;
    put Q.beta "block/updated-at" (Ds.Int64 (local 20261123));
    put Q.alpha "block/updated-at" (Ds.Int64 (local 20261122))];
  let cache = Journal_task_dates.create_cache () in
  let project ?read_rows force =
    Journal_task_dates.project ?read_rows cache ~graph:"tasks" ~now:(Int64.to_int (local 20261123))
      ~force (Graph_runtime.db runtime) in
  let uuids section response = List.map (member "uuid") (items section response) in
  let initial = project false in
  check_eq (uuids "today" initial) (List.sort compare [`String Q.alpha; `String Q.owner]);
  check_eq (uuids "upcoming" initial) [`String Q.beta];
  let failed = project ~read_rows:(fun _ _ _ -> failwith "query failed") true in
  check_eq (uuids "today" failed) (uuids "today" initial);
  rebase runtime conn [status Q.alpha "canceled"; status Q.beta "done"];
  let changed = project false in
  check_eq (uuids "today" changed) [`String Q.owner];
  check_eq (uuids "upcoming" changed) [])

let all_tasks_include_undated_and_out_of_range_blocks () = R.with_runtime (fun _ runtime conn ->
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let status uuid choice = put uuid "logseq.property/status"
    (Ds.Ref_to (Ds.Ident ("logseq.property/status." ^ choice))) in
  rebase runtime conn [
    put Q.page "block/journal-day" (Ds.Int64 20261123L);
    put Q.alpha "block/tags" (Ds.Ref_to (Ds.Ident "logseq.class/Task"));
    put Q.beta Journal_task_dates.scheduled (Ds.Int64 (local 20270101));
    put Q.beta Journal_task_dates.deadline (Ds.Int64 (local 20240101));
    status Q.owner "done";
    put Q.definition Journal_task_dates.scheduled (Ds.Int64 (local 20261124))];
  let cache = Journal_task_dates.create_cache () in
  let project ?read_rows ?(force = false) ~include_all () =
    Journal_task_dates.project ?read_rows ~include_all cache ~graph:"tasks"
      ~now:(Int64.to_int (local 20261123)) ~force (Graph_runtime.db runtime) in
  let ids section snapshot = List.map (member "uuid") (items section snapshot) in
  let agenda = project ~include_all:false () in
  check_eq (member "all" agenda) `Null;
  check (List.mem (`String Q.alpha) (ids "today" agenda));
  check_eq (ids "upcoming" agenda) [`String Q.definition];
  let all = project ~include_all:true () in
  check_eq (ids "all" all)
    (List.sort compare [`String Q.alpha; `String Q.beta; `String Q.definition; `String Q.owner]);
  List.iter (fun section -> check_eq (ids section all) (ids section agenda)) ["today"; "upcoming"];
  let payload known = Journal_task_dates.projection_payload (Journal_task_dates.All_visible known)
    (Journal_task_dates.read_projection ~include_all:true cache ~graph:"tasks"
      ~now:(Int64.to_int (local 20261123)) ~force:false (Graph_runtime.db runtime)) in
  let full = payload None in
  let revision = Journal_task_dates.projection_revision full in
  check_eq (payload revision) `Null;
  let before = Graph_runtime.db runtime in
  rebase runtime conn [
    Ds.Retract (Q.ref_uuid Q.beta, Journal_task_dates.scheduled, None);
    Ds.Retract (Q.ref_uuid Q.beta, Journal_task_dates.deadline, None);
    status R.gamma "canceled"];
  let after = Graph_runtime.db runtime in
  let eids = List.filter_map (fun uuid -> Ds.entid after "block/uuid" (Ds.Uuid uuid)) [Q.beta; R.gamma] in
  Journal_task_dates.refresh_blocks cache ~before ~after eids;
  let refreshed = project ~include_all:true ~read_rows:(fun _ _ _ -> fail "expected incremental reuse") () in
  check_eq (member "error" refreshed) (`Bool false);
  check_eq (ids "all" refreshed)
    (List.sort compare [`String Q.alpha; `String Q.definition; `String Q.owner; `String R.gamma]);
  let delta = payload revision in
  check_eq (Journal_task_dates.delta_base delta) revision;
  check_eq (member "all" delta) `Null;
  let merged = Journal_task_dates.apply_delta full delta in
  List.iter (fun section -> check_eq (member section merged) (member section refreshed))
    ["today"; "upcoming"; "all"];
  check_eq (Journal_task_dates.apply_delta merged delta) merged;
  check_eq (Journal_task_dates.apply_delta merged full) merged;
  check_eq (member "all" (payload (Some 0))) (member "all" merged);
  let failed = project ~include_all:true ~force:true ~read_rows:(fun _ _ _ -> failwith "query failed") () in
  check_eq (ids "all" failed) (ids "all" refreshed);
  check_eq (member "all" (project ~include_all:false ())) `Null)

let journal_tasks_use_a_bounded_date_window () = R.with_runtime (fun _ runtime conn ->
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let deadline uuid day = put uuid Journal_task_dates.deadline (Ds.Int64 (local day)) in
  let doing uuid = put uuid "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.doing")) in
  rebase runtime conn [
    deadline Q.alpha 20251124;
    deadline Q.beta 20261130;
    deadline Q.owner 20251123;
    deadline Q.definition 20261201; doing Q.definition];
  let cache = Journal_task_dates.create_cache () in
  let project ?lookback () = Journal_task_dates.project ?lookback cache ~graph:"tasks" ~now:(Int64.to_int (local 20261123))
    ~force:false (Graph_runtime.db runtime) in
  let uuids section response = List.map (member "uuid") (items section response) in
  let initial = project () in
  check_eq ~msg:"Today includes six prior days plus today" (uuids "today" initial) [];
  check_eq ~msg:"Upcoming includes dates beyond one week"
    (List.sort compare (uuids "upcoming" initial)) (List.sort compare [`String Q.beta; `String Q.definition]);
  let yearly = project ~lookback:(Journal_task_dates.lookback_of_string "year") () in
  check_eq ~msg:"One year includes the day after last year's anniversary on the same graph snapshot"
    (uuids "today" yearly) [`String Q.alpha];
  check_eq ~msg:"The Today lookback leaves Upcoming unchanged"
    (uuids "upcoming" yearly) (uuids "upcoming" initial);
  rebase runtime conn [
    put Q.alpha Journal_task_dates.scheduled (Ds.Int64 (local 20261117));
    put Q.owner Journal_task_dates.scheduled (Ds.Int64 (local 20261123));
    Ds.Retract (Q.ref_uuid Q.definition, Journal_task_dates.deadline, None);
    put Q.definition "block/updated-at" (Ds.Int64 (local 20261115))];
  let changed = project () in
  check_eq (uuids "upcoming" changed) [`String Q.beta];
  check_eq (List.sort compare (uuids "today" changed))
    (List.sort compare [`String Q.alpha; `String Q.owner]);
  let db = Graph_runtime.db runtime in
  let schema = List.map (fun (attr, spec) ->
    if List.mem attr [Journal_task_dates.scheduled; Journal_task_dates.deadline]
      then attr, {spec with Ds.indexed = false}
    else attr, spec) (Ds.schema db) in
  let unindexed = Ds.with_schema db schema in
  let fallback = Journal_task_dates.project cache ~graph:"tasks" ~now:(Int64.to_int (local 20261123))
    ~force:false unindexed in
  check_eq ~msg:"graphs without date indexes produce the same agenda" fallback changed)

let tasks_tab_includes_tasks_from_journal_pages () = R.with_runtime (fun _ runtime conn ->
  let today = 20261123 in
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let deadline uuid day = put uuid Journal_task_dates.deadline (Ds.Int64 (local day)) in
  rebase runtime conn [
    put Q.page "block/journal-day" (Ds.Int64 (Int64.of_int today));
    put Q.project "block/journal-day" (Ds.Int64 20261122L);
    put Q.alpha "logseq.property/status" (Ds.Ref_to (Ds.Ident "logseq.property/status.doing"));
    put Q.alpha "block/updated-at" (Ds.Int64 (local today));
    deadline Q.beta 20261124; deadline Q.definition 20261122;
    put Q.owner "block/page" (Ds.Ref_to (Q.ref_uuid Q.project));
    put Q.owner "block/parent" (Ds.Ref_to (Q.ref_uuid Q.project));
    put Q.owner "block/title" (Ds.String "Alpha **result**");
    deadline Q.owner 20261122];
  let projected = Journal_task_dates.project (Journal_task_dates.create_cache ()) ~graph:"tasks"
    ~now:(Int64.to_int (local today)) ~force:false (Graph_runtime.db runtime) in
  let task uuid = List.find (fun row -> member "uuid" row = `String uuid) (items "today" projected) in
  check_eq (member "pageJournalDay" (task Q.alpha)) (`Int today);
  check_eq (member "pageJournalDay" (task Q.owner)) (`Int 20261122);
  check_eq (List.map (member "uuid") (items "upcoming" projected)) [`String Q.beta])

let journal_task_projection_survives_page_navigation () = R.with_runtime (fun session runtime conn ->
  let now = Session_types.now_ms () in
  rebase runtime conn [put Q.alpha Journal_task_dates.scheduled (Ds.Int64 (Int64.of_int now))];
  let journal_tasks () = member "journalTasks" (snapshot session) in
  let expected = journal_tasks () in
  check_eq (List.map (member "uuid") (items "today" expected)) [`String Q.alpha];
  ignore (Q.dispatch session "openNode" (J.to_string (`Assoc ["uuid", `String Q.beta])));
  check_eq ~msg:"an unrelated page keeps the graph's task projection in its snapshot"
    (journal_tasks ()) expected)

let journal_task_dates_batch_is_atomic_and_guarded () = R.with_runtime (fun session runtime conn ->
  let local = Dev_query.Date_time_util.journal_day_to_local_ms in
  let timestamp = Int64.to_int (local 20261123) in
  let deadline = Journal_task_dates.deadline and scheduled = Journal_task_dates.scheduled in
  rebase runtime conn [put Q.alpha deadline (Ds.Int64 (local 20261124))];
  let db = Graph_runtime.db runtime in
  let targets = Journal_task_dates.values db
    (Journal_task_dates.targets db [`String Q.alpha; `String Q.beta]) |> member "targets" in
  let request changes = Rpc_test.dispatch_json session "nodeProperty" (J.to_string (`Assoc [
    "action", `String "saveTaskDates"; "targets", targets; "changes", `Assoc changes])) in
  ignore (result (request ["scheduled", `Int timestamp]));
  check_eq (value runtime Q.alpha scheduled) (Some (Ds.Int64 (Int64.of_int timestamp)));
  check_eq (value runtime Q.beta scheduled) (Some (Ds.Int64 (Int64.of_int timestamp)));
  check_eq (value runtime Q.alpha deadline) (Some (Ds.Int64 (local 20261124)));
  check_eq (List.length (Graph_runtime.pending_operations runtime)) 1;
  check_eq (member "ok" (request ["scheduled", `Null; "deadline", `Null])) (`Bool false);
  check_eq (value runtime Q.alpha deadline) (Some (Ds.Int64 (local 20261124)));
  check_eq (value runtime Q.beta scheduled) (Some (Ds.Int64 (Int64.of_int timestamp)));
  ignore (result (request ["deadline", `Null]));
  let db = Graph_runtime.db runtime in
  let reloaded = Journal_task_dates.values db
    (Journal_task_dates.targets db [`String Q.alpha; `String Q.beta]) in
  check_eq (List.map (member "deadline") (items "targets" reloaded)) [`Null; `Null])

let journal_task_dates_calendar_preserves_each_task_time () =
  let module Date = Dev_query.Date_time_util in
  let at day hour minute = Date.date_at_local_ms (Date.journal_day_to_local_ms day) hour minute 0 0 in
  let deadline = Journal_task_dates.deadline in
  let request session runtime uuids day =
    let db = Graph_runtime.db runtime in
    let targets = Journal_task_dates.values db (Journal_task_dates.targets db uuids) |> member "targets" in
    Rpc_test.dispatch_json session "nodeProperty" (J.to_string (`Assoc [
      "action", `String "saveTaskDates"; "targets", targets;
      "changes", `Assoc ["deadline", `Assoc ["day", `Int day]]])) |> result |> ignore in
  R.with_runtime (fun session runtime conn ->
    rebase runtime conn [
      put Q.alpha deadline (Ds.Int64 (at 20261123 9 30));
      put Q.beta deadline (Ds.Int64 (at 20261124 15 45))];
    request session runtime [`String Q.alpha; `String Q.beta] 20261127;
    check_eq (value runtime Q.alpha deadline) (Some (Ds.Int64 (at 20261127 9 30)));
    check_eq (value runtime Q.beta deadline) (Some (Ds.Int64 (at 20261127 15 45))));
  (* Both 01:30 instants on November 1 in America/New_York. *)
  List.iter (fun stamp -> R.with_runtime (fun session runtime conn ->
    rebase runtime conn [put Q.alpha deadline (Ds.Int64 stamp)];
    let day = Cache_model.journal_day_for_ms (Int64.to_int stamp) in
    request session runtime [`String Q.alpha] day;
    check_eq (value runtime Q.alpha deadline) (Some (Ds.Int64 stamp));
    check_eq (Graph_runtime.pending_operations runtime) []))
    [1793511000000L; 1793514600000L]

let recurring_tasks_advance_when_completed () = R.with_runtime (fun session runtime conn ->
  let module Date = Dev_query.Date_time_util in
  let now = Int64.of_int (Session_types.now_ms ()) in
  let scheduled = Date.minus Days 2 now and deadline = Date.minus Days 1 now in
  let status ident = Ds.Ref_to (Ds.Ident ("logseq.property/status." ^ ident)) in
  rebase runtime conn [
    put Q.alpha Journal_task_dates.scheduled (Ds.Int64 scheduled);
    put Q.alpha Journal_task_dates.deadline (Ds.Int64 deadline);
    put Q.alpha "logseq.property/status" (status "doing")];
  let db = Graph_runtime.db runtime in
  let targets = Journal_task_dates.values db
    (Journal_task_dates.targets db [`String Q.alpha]) |> member "targets" in
  let request = `Assoc ["action", `String "saveTaskDates"; "targets", targets;
    "changes", `Assoc []; "repeat", `String "week"] in
  ignore (result (Rpc_test.dispatch_json session "nodeProperty" (J.to_string request)));
  ignore (event session "setTaskStatus"
    ["uuid", `String Q.alpha; "statusIdent", `String "logseq.property/status.done"]);
  check_eq (value runtime Q.alpha Journal_task_dates.scheduled)
    (Some (Ds.Int64 (Date.plus Weeks 1 scheduled)));
  check_eq (value runtime Q.alpha Journal_task_dates.deadline)
    (Some (Ds.Int64 (Date.plus Weeks 1 deadline)));
  let db = Graph_runtime.db runtime in
  let eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid Q.alpha)) in
  check_eq (Task_recurrence.recurrence_json db eid |> member "unit") (`String "week");
  check_eq (Option.bind (Graph_read.status_for_eid Result.ok db eid) (fun value -> value.Cache_model.ident))
    (Some "logseq.property/status.todo");
  let upcoming = items "upcoming" (member "journalTasks" (snapshot session)) in
  check (List.exists (fun row -> member "uuid" row = `String Q.alpha) upcoming))

let recurring_task_modes_keep_calendar_cadence () =
  let module Date = Dev_query.Date_time_util in
  let midnight day = Int64.to_int (Date.journal_day_to_local_ms day) in
  let current = midnight 20260131 and now = midnight 20260301 in
  let next mode = Task_recurrence.next_repetition ~current ~now {unit_name = "month"; frequency = 1; mode} in
  check_eq (next From_scheduled) (Some (midnight 20260228));
  check_eq (next Skip_to_future) (Some (midnight 20260331));
  check_eq (next From_completion) (Some (midnight 20260401))

let recurring_task_dates_advance_as_one_occurrence () =
  let module Date = Dev_query.Date_time_util in
  let start = Int64.to_int (Date.journal_day_to_local_ms 20260307) + 9 * 3_600_000 in
  let deadline = start + 8 * 3_600_000 in
  let now = Int64.to_int (Date.plus Days 1 (Int64.of_int start)) + 3 * 3_600_000 in
  let rule = {Task_recurrence.unit_name = "day"; frequency = 1; mode = Skip_to_future} in
  let dates = [Task_recurrence.scheduled, start; Task_recurrence.deadline, deadline] in
  let next = Task_recurrence.next_dates ~now rule dates in
  check_eq (List.map (fun (c : Pending_ops.property_change) -> c.value) next)
    (List.map (fun (_, date) -> Some (Pending_ops.Int_value (Int64.to_int (Date.plus Days 2 (Int64.of_int date))))) dates)

let task_date_sheet_rejects_invalid_text () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let send action = App_test.send app action; App_test.flush app in
      let dispatch event = App_test.dispatch app event; App_test.flush app in
      send (Model.OpenBlockTaskDate (Q.alpha, "deadline"));
      let key = match (App.model app).task_date_editor with
        | Some editor -> editor.task_date_key | None -> fail "Expected task date editor" in
      let load_id = List.find_map (function
        | Model.LoadPropertyValuesEffect (id, name, _) when name = key -> Some id
        | _ -> None) (App.model app).pending_effects |> Option.get in
      send (Model.DequeueEffect load_id);
      send (Model.ReceivePropertyValues (key, J.to_string (`Assoc ["targets", `List [
        `Assoc ["uuid", `String Q.alpha; "deadline", `Null]]])));
      send (Model.ResolveEffect (load_id, true, ""));
      let submitted () = List.find_map (function
        | Model.NodePropertyEffect (_, name, payload) when name = key -> Some (J.from_string payload)
        | _ -> None) (App.model app).pending_effects in
      let identifier = "native-task-date-sheet" in
      let node = App_test.extension_node app identifier in
      check (node <> -1);
      let submit value = dispatch (Lui_protocol.ExtensionEvent (node, identifier, "submit",
        Lui_protocol.String_map.singleton "value" (Lui_protocol.StringValue value))) in
      submit "invalid date";
      check_eq ~msg:"invalid text cannot save the midnight default" (submitted ()) None;
      (match App_test.extension_property app node "payload" with
       | Some (Lui_protocol.StringValue payload) ->
         check_eq (member "error" (J.from_string payload)) (`String "Choose a valid date and time")
       | _ -> fail "Expected task date sheet state");
      submit "October 15, 2030 at 3:00pm";
      match submitted () with
      | Some request ->
        check_eq (member "deadline" (member "changes" request))
          (`Int (int_of_float (Natural_date_test.reference 2030 10 15 15 0)))
      | None -> fail "Expected the corrected date to be submitted")))
    [App_test.ios_backend; App_test.kotlin_backend]

let agenda_date_save_releases_hidden_editor () = R.with_runtime (fun session runtime conn ->
  let now = Session_types.now_ms () in
  let date = Journal_task_dates.scheduled in
  let future = now + (30 * 86400000) in
  rebase runtime conn [put Q.alpha date (Ds.Int64 (Int64.of_int now))];
  ignore (start session "Edited agenda task");
  let db = Graph_runtime.db runtime in
  let targets = Journal_task_dates.values db
    (Journal_task_dates.targets db [`String Q.alpha]) |> member "targets" in
  let save targets collapsed time = Rpc_test.dispatch_json session "nodeProperty" (J.to_string (`Assoc [
    "action", `String "saveTaskDates"; "targets", targets; "editingUuid", `String Q.alpha;
    "agendaCollapsedSections", `List collapsed;
    "tasksView", `Assoc ["section", `String "today"; "groupByPage", `Bool true;
      "showCompleted", `Bool true; "showPast", `Bool true];
    "changes", `Assoc ["scheduled", `Int time]])) in
  let stale = `List [`Assoc ["uuid", `String Q.alpha; "scheduled", `Null]] in
  check_eq (member "ok" (save stale [] future)) (`Bool false);
  check_eq (member "uuid" (draft (snapshot session))) (`String Q.alpha);
  let visible = result (save targets [] (now + 1)) in
  check_eq (member "uuid" (draft visible)) (`String Q.alpha);
  let targets time = `List [`Assoc ["uuid", `String Q.alpha; "scheduled", `Int time]] in
  let collapsed = result (save (targets (now + 1)) [`String (Journal_task_dates.task_group_key "today" Q.page)] (now + 2)) in
  check_eq ~msg:"a date in a collapsed section releases the scoped editor" (draft collapsed) `Null;
  ignore (event session "tapBlock" ["uuid", `String Q.alpha]);
  let hidden = result (save (targets (now + 2)) [] future) in
  check_eq ~msg:"a date outside the agenda releases the scoped editor" (draft hidden) `Null;
  check_eq ~msg:"the title draft is saved before closing" (value runtime Q.alpha "block/title")
    (Some (Ds.String "Edited agenda task")))

let today_date_save_keeps_visible_journal_task_editing () = R.with_runtime (fun session runtime conn ->
  let now = Session_types.now_ms () in
  let day = Cache_model.journal_day_for_ms now in
  rebase runtime conn [put Q.page "block/journal-day" (Ds.Int64 (Int64.of_int day));
    put Q.alpha Task_recurrence.scheduled (Ds.Int64 (Int64.of_int now))];
  ignore (start session "Draft in Today");
  let save collapsed original next =
    let input = `Assoc [
      "action", `String "saveTaskDates"; "editingUuid", `String Q.alpha;
      "targets", `List [`Assoc ["uuid", `String Q.alpha; "scheduled", `Int original]];
      "agendaCollapsedSections", `List collapsed;
      "tasksView", `Assoc ["section", `String "today"; "groupByPage", `Bool true;
        "showCompleted", `Bool true; "showPast", `Bool true];
      "changes", `Assoc ["scheduled", `Int next]] in
    result (Rpc_test.dispatch_json session "nodeProperty" (J.to_string input)) in
  check_eq (member "uuid" (draft (save [] now (now + 1)))) (`String Q.alpha);
  let group = Journal_task_dates.task_group_key "today" Q.page in
  check_eq (draft (save [`String group] (now + 1) (now + 2))) `Null)

let starting_old_task_makes_it_recent () = R.with_runtime (fun session runtime conn ->
  let before = Session_types.now_ms () in
  let old = Int64.of_int (before - (30 * 86400000)) in
  rebase runtime conn [put Q.alpha "block/created-at" (Ds.Int64 old);
    put Q.alpha "block/updated-at" (Ds.Int64 old)];
  let today response = List.map (member "uuid") (items "today" (member "journalTasks" response)) in
  check (not (List.mem (`String Q.alpha) (today (snapshot session))));
  let started = event session "setTaskStatus" ["uuid", `String Q.alpha;
    "statusIdent", `String "logseq.property/status.doing"] in
  check_eq ~msg:"edit responses no longer carry the agenda" (member "journalTasks" started) `Null;
  let operations = Graph_runtime.pending_operations runtime in
  (match operations with
   | [{Pending_ops.intent = Pending_ops.Set_properties {updated_at = Some time; _} as intent; _}] ->
     check (time >= before);
     check_eq (Pending_ops.intent_of_json (Pending_ops.intent_json intent)) intent
   | _ -> fail "Expected a single durable status and activity write");
  rebase runtime conn [];
  check (List.mem (`String Q.alpha) (today (snapshot session))))

let splitting_query_result_focuses_new_outline_row () =
  List.iter (fun backend -> R.with_runtime (fun session _ _ ->
    Q.with_ui backend (Rpc_session.snapshot_visible session) (fun app ->
      let runtime = Lui_app.runtime app in
      let root = Lui_app.root_node app in
      let find = App_test.descendant_with_identifier runtime root in
      let editor parent = App_test.descendant_with_extension runtime app parent "outliner-editor" in
      let result_row = find ("query.result." ^ Q.owner ^ ".0") in
      check (result_row <> -1);
      let source = App_test.descendant_with_identifier runtime result_row ("outliner.block." ^ Q.alpha) in
      check (source <> -1);
      let native = App_test.descendant_with_extension runtime app source "outliner-block-row" in
      let node, extension = if native <> -1 then native, "outliner-block-row"
        else App_test.descendant_with_extension runtime app source "outliner-block-content", "outliner-block-content" in
      check (node <> -1);
      App_test.dispatch app (Lui_protocol.ExtensionEvent (node, extension, "edit",
        Lui_protocol.String_map.singleton "uuid" (Lui_protocol.StringValue Q.alpha)));
      App_test.flush app;
      let apply kind fields =
        let response = Rpc_test.dispatch_json session "outlinerEvent"
          (J.to_string (`Assoc (("type", `String kind) :: fields))) in
        let projection = match Response_snapshot.decode_response (J.to_string response) with
          | Ok projection -> projection | Error message -> fail message in
        App_test.send app (Model.ApplyCoreSnapshot projection);
        App_test.flush app;
        member "result" response in
      let active = apply "tapBlock" ["uuid", `String Q.alpha] in
      check ~msg:"the query result receives the first editor" (editor result_row <> -1);
      let title = text (member "title" (draft active)) in
      let split = apply "returnPressed" ["title", `String title;
        "caretUTF16Offset", `Int (Outliner_state.utf16_length title)] in
      let uuid = text (member "uuid" (draft split)) in
      check (uuid <> "" && uuid <> Q.alpha);
      let row = find ("outliner.entry." ^ uuid) in
      check ~msg:"the new outline row receives the editor" (row <> -1 && editor row <> -1);
      check_eq (App.model app).outliner_edit_scope None))) [App_test.ios_backend; App_test.kotlin_backend]

(* deltos#5: echoing the reported text made Android redraw once more per key. *)
let reported_editor_text_is_not_echoed () =
  let batches = ref [] in
  let recording () =
    let backend = App_test.kotlin_backend () in
    { backend with Lui_protocol.apply_batch = (fun batch ->
        batches := batch :: !batches; backend.apply_batch batch) } in
  R.with_runtime (fun session _ _ ->
    Q.with_ui recording (Rpc_session.snapshot_visible session) (fun app ->
      let runtime = Lui_app.runtime app in
      let active =
        let response = Rpc_test.dispatch_json session "outlinerEvent"
          (J.to_string (`Assoc ["type", `String "tapBlock"; "uuid", `String Q.alpha])) in
        let projection = match Response_snapshot.decode_response (J.to_string response) with
          | Ok projection -> projection | Error message -> fail message in
        App_test.send app (Model.ApplyCoreSnapshot projection);
        App_test.flush app;
        member "result" response in
      let title = text (member "title" (draft active)) in
      let editor = App_test.descendant_with_extension runtime app (Lui_app.root_node app) "outliner-editor" in
      check ~msg:"editing mounts the editor" (editor <> -1);
      let editor_props () =
        List.concat_map (fun (batch : Lui_protocol.patch_batch) -> batch.ops) !batches
        |> List.filter_map (function
          | Lui_protocol.SetExtensionProp (node, property, value) when node = editor -> Some (property, value)
          | _ -> None) in
      let report kind typed =
        batches := [];
        App_test.dispatch app (Lui_protocol.ExtensionEvent (editor, "outliner-editor", kind,
          Lui_protocol.String_map.of_list [
            "title", Lui_protocol.StringValue typed;
            "caret-utf16-offset", Lui_protocol.IntValue (Outliner_state.utf16_length typed)]));
        App_test.flush app;
        editor_props () in
      List.iter (fun (kind, typed) ->
        let props = report kind typed in
        check_eq ~msg:"the model holds the reported draft"
          (Option.map (fun (editing : Model.outliner_editing) -> editing.editing_title)
             (App.model app).outliner_editing) (Some typed);
        check ~msg:(kind ^ " sends no title or caret echo")
          (not (List.mem_assoc "title" props || List.mem_assoc "caret-utf16-offset" props)))
        ["text-change", title ^ "x"; "text-change", title ^ "xy"; "composing-text-change", title ^ "xyz"];
      (* A core value that differs from the reported text, including a return
         to an earlier title, still reaches the editor. *)
      batches := [];
      App_test.send app (Model.ChangeOutlinerText (Q.alpha, title, Outliner_state.utf16_length title));
      App_test.flush app;
      check_eq ~msg:"a core revert is sent" (List.assoc_opt "title" (editor_props ()))
        (Some (Lui_protocol.StringValue title))))

let cases = [
  case "reported editor text is not echoed back" reported_editor_text_is_not_echoed;
  case "numbered splits normalize and attach new hashtags" numbered_split_normalizes_new_hashtags;
  case "Return on an empty numbered child with a following sibling clears its marker" empty_numbered_child_with_a_following_sibling_exits_in_place;
  case "numbered list shortcut renumbers live patches and survives replay" numbered_list_shortcut_and_live_renumbering;
  case "task date sheet rejects invalid text" task_date_sheet_rejects_invalid_text;
  case "agenda date save releases the hidden editor" agenda_date_save_releases_hidden_editor;
  case "saving a date preserves a visible Today task editor" today_date_save_keeps_visible_journal_task_editing;
  case "starting an old undated task makes it recent" starting_old_task_makes_it_recent;
  case "splitting a query result focuses the new outline row" splitting_query_result_focuses_new_outline_row;
  case "editor date buttons follow Task membership" editor_task_date_buttons_follow_task_membership;
  case "journal task buckets recover from query failure" journal_task_dates_partition_and_recover;
  case "selected Task IDs exclude ordinary blocks" selected_task_ids_exclude_ordinary_blocks;
  case "block selection toggles with haptic feedback" block_selection_toggles_with_haptic_feedback;
  case "block menu targets the pressed selection" block_menu_targets_the_pressed_selection;
  case "journal Doing tasks follow status and due dates" task_tabs_follow_status_and_due_dates;
  case "All tasks include undated and out-of-range blocks" all_tasks_include_undated_and_out_of_range_blocks;
  case "journal tasks use a bounded date window" journal_tasks_use_a_bounded_date_window;
  case "Tasks includes tasks from journal pages" tasks_tab_includes_tasks_from_journal_pages;
  case "journal task projection survives page navigation" journal_task_projection_survives_page_navigation;
  case "journal task dates batch uses atomic guarded properties" journal_task_dates_batch_is_atomic_and_guarded;
  case "recurring tasks advance when completed" recurring_tasks_advance_when_completed;
  case "recurring task modes keep their calendar cadence" recurring_task_modes_keep_calendar_cadence;
  case "recurring task dates advance as one occurrence" recurring_task_dates_advance_as_one_occurrence;
  case "calendar task dates preserve individual times" journal_task_dates_calendar_preserves_each_task_time;
  case "date command NLP inputs open empty without initializing the engine" temporal_command_inputs_open_empty;
  case "date command calendars preview valid NLP input on both hosts" temporal_command_previews_follow_valid_input;
  case "date commands submit the previewed selection" temporal_commands_submit_the_previewed_selection;
  case "natural date input forwards Submit events" natural_date_input_forwards_submit;
  case "task date commands use the native sheet" task_date_commands_use_the_native_sheet;
  case "date commands accept natural language on both hosts" date_command_accepts_natural_language;
  case "typed quote markers match master without changing literal blocks" typed_quote_marker_converts_only_ordinary_blocks;
  case "composing quote markers convert only on commit" composing_quote_marker_converts_only_on_commit;
  case "Code and Calculator toolbars create blocks with software keyboards" code_toolbar_creates_a_block_without_a_hardware_keyboard;
  case "toolbar inserts a line break with software keyboards" toolbar_inserts_line_break_without_a_hardware_keyboard;
  case "date commands accept directly typed historical dates" date_command_accepts_typed_historical_dates;
  case "code commands immediately update the active editor presentation" code_commands_update_the_active_editor_style;
  case "calculator last remembers successful expressions across blank and comment lines" calculator_last_tracks_successful_lines;
  case "embedded outliner bullets open the source" embedded_outliner_bullets_open_source;
  case "editing hides only its own page placeholder" editing_hides_only_its_own_page_placeholder;
  case "Backspace keeps the caret at the merge boundary" backspace_at_start_keeps_the_caret_at_the_merge_boundary;
  case "unrelated edits do not create issue number tags" unrelated_edit_does_not_create_issue_number_tags;
  case "Enter on a parent matches master placement" enter_on_a_parent_matches_master_placement;
  case "Enter keeps the editor inside the zoom root" enter_keeps_the_editor_inside_the_zoom_root;
  case "task dates are visible and editable in the outline" task_dates_are_visible_and_editable_in_the_outline;
  case "command groups follow master order" command_groups_follow_master_order;
  case "display titles resolve UUID references" display_titles_resolve_references_without_changing_source;
  case "views use an intrinsic native select" saved_views_use_an_intrinsic_native_select;
  case "zoom placeholder creates a child in its page" zoom_placeholder_creates_a_child_in_the_same_page;
  case "rapid placeholder taps create one editor" repeated_placeholder_taps_create_one_editor;
  case "empty journals project without writes" empty_journals_are_projected_without_writes;
  case "older empty journals use the graph title format" empty_journals_keep_the_graph_format_outside_history;
  case "page placeholders are lazy and editable" page_placeholders_are_lazy_and_editable;
  case "empty journal headings stay visible" empty_journal_pages_keep_their_heading;
  case "Return selects completion and special blocks create siblings" return_selects_completion_and_special_blocks_create_siblings;
  case "special command selection matches master" special_commands_match_master_for_click_and_enter;
  case "every slash command removes its typed query" every_slash_command_removes_its_typed_query;
  case "code in prose creates a separate block" code_in_text_creates_a_separate_block;
  case "HTML images and underline render as content" html_images_and_underline_render_as_content;
  case "command output has native presentation" command_output_has_native_presentation;
  case "embedding in text preserves the original block" embedding_in_text_preserves_the_original_block;
  case "copied URLs include graph identity" copied_urls_include_the_graph_identity;
  case "pasted markers stay literal" pasted_markers_do_not_open_completion;
  case "catalog search and literal boundaries" catalog_search_and_literal_boundaries;
  case "inline commands preserve caret and suffix" inline_commands_preserve_caret_and_suffix;
  case "graph choices headings and block types" graph_choices_headings_and_block_types;
  case "links and dates use shared prompts" links_and_dates_use_shared_prompts;
  case "date commands survive late native caret events" date_commands_survive_late_native_caret_events;
  case "embeds delete only the wrapper" embeds_delete_only_the_wrapper;
  case "linked blocks edit source contents" linked_blocks_edit_source_contents;
  case "linked pages edit the unrendered source" linked_pages_edit_the_unrendered_source;
  case "linked pages validate saved names" linked_pages_validate_saved_names;
  case "linked pages keep name protections" linked_pages_keep_name_protections;
  case "linked editing tracks the captured source" linked_editing_tracks_the_captured_source;
  case "cyclic links do not open an empty editor" cyclic_links_do_not_open_an_empty_editor;
  case "switching linked rows preserves unsaved content" switching_linked_rows_preserves_unsaved_content;
  case "linked content changes refresh visible wrappers" linked_content_changes_refresh_visible_wrappers;
  case "node completion renders resolved references" node_completion_renders_resolved_references;
  case "linked blocks preserve source formatting" linked_blocks_preserve_source_formatting;
  case "linked content keeps outline boundaries" linked_content_keeps_outline_boundaries;
  case "templates clone without mutating the source" templates_clone_without_mutating_the_source;
  case "templates apply once to new tags and created journals" templates_apply_to_new_tags_and_resolve_missing_dates;
  case "numbered lists toggle" numbered_lists_toggle_without_changing_source_text;
  case "shared panel for commands pages and tags" shared_panel_for_commands_pages_and_tags;
]
