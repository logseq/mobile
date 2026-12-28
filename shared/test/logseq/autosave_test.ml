open Test_util
module J = Yojson.Basic
module U = Yojson.Basic.Util

let member = U.member
let kind dispatch = match dispatch with
  | "" -> ""
  | body -> (try member "effect" (J.from_string body) |> member "kind" |> U.to_string with _ -> "wait")
let effect_id dispatch = member "effect" (J.from_string dispatch) |> member "id" |> U.to_int
let pending_kinds () = List.map (fun eff ->
  member "kind" (J.from_string (Native_bridge.encode_effect eff)) |> U.to_string)
  (App.model (Native_bridge.app ())).Model.pending_effects
let send action = ignore (Native_bridge.flush_action action)

let save_ids () =
  List.filter_map (function Model.SaveOutlinerEditingEffect (id, _) -> Some id | _ -> None)
    (App.model (Native_bridge.app ())).Model.pending_effects

let autocomplete_open () =
  (App.model (Native_bridge.app ())).Model.outliner_autocomplete <> None


let call session event = Rpc_session.call session
  (J.to_string (`Assoc ["apiVersion", `Int 1; "method", `String "dispatch";
    "params", `Assoc ["action", `String "outlinerEvent"; "payload", `String (J.to_string (`Assoc event))]]))

let with_editor run =
  let original = { (Cache_model.local_block "editing" "Before" "page" (Some "page") 1) with
    Cache_model.order = Some "a0"; sync_status = "synced" } in
  let saved = ref original in
  let session = Rpc_session.create_session
    { Rpc_session.default_options with
      graph_blocks = Some (fun () -> Some [!saved]);
      authoritative_graph_blocks = Some (fun _uuids -> Some [!saved]);
      sync_cursor = Some (fun () -> Some 41);
      stage_operation = Some (fun operation ->
        (match operation.Pending_ops.intent with
         | Pending_ops.Save_title value -> saved := { !saved with Cache_model.title = value.title }
         | _ -> ()); Ok ());
      prepare_operation = Some (fun operation -> Ok (Pending_ops.outliner_op operation.Pending_ops.intent, "[]")) } in
  ignore (Rpc_session.call session
    {|{"apiVersion":1,"method":"dispatch","params":{"action":"configure","payload":"{\"baseUrl\":\"http://localhost\",\"graphId\":\"plain-1\",\"token\":\"access\"}"}}|});
  ignore (Native_bridge.initialize 2 2 3);
  ignore (Native_bridge.apply_response (call session ["type", `String "tapBlock"; "uuid", `String "editing"]));
  Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () -> run session saved)


let with_two_blocks run =
  let editing = { (Cache_model.local_block "editing" "Before" "page" (Some "page") 1) with
    Cache_model.order = Some "a0"; sync_status = "synced" } in
  let another = { (Cache_model.local_block "another" "Other" "page" (Some "page") 2) with
    Cache_model.order = Some "a1"; sync_status = "synced" } in
  let blocks = ref [editing; another] in
  let saves = ref [] in
  let session = Rpc_session.create_session
    { Rpc_session.default_options with
      graph_blocks = Some (fun () -> Some !blocks);
      authoritative_graph_blocks = Some (fun _uuids -> Some !blocks);
      sync_cursor = Some (fun () -> Some 41);
      stage_operation = Some (fun operation ->
        (match operation.Pending_ops.intent with
         | Pending_ops.Save_title value ->
           saves := (value.uuid, value.title) :: !saves;
           blocks := List.map (fun (block : Cache_model.block) ->
             if block.uuid = value.uuid then { block with title = value.title } else block) !blocks
         | _ -> ()); Ok ());
      prepare_operation = Some (fun operation -> Ok (Pending_ops.outliner_op operation.Pending_ops.intent, "[]")) } in
  ignore (Rpc_session.call session
    {|{"apiVersion":1,"method":"dispatch","params":{"action":"configure","payload":"{\"baseUrl\":\"http://localhost\",\"graphId\":\"plain-1\",\"token\":\"access\"}"}}|});
  ignore (Native_bridge.initialize 2 2 3);
  ignore (Native_bridge.apply_response (call session ["type", `String "tapBlock"; "uuid", `String "editing"]));
  Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ())) (fun () -> run session saves blocks)

let take_ready () =
  let deadline = Unix.gettimeofday () +. 2. in
  let rec loop () =
    let dispatch = Native_bridge.take_effect () in
    if kind dispatch <> "wait" then dispatch
    else begin
      check ~msg:"core deadlines eventually dispatch" (Unix.gettimeofday () < deadline);
      let wait = U.member "waitMs" (J.from_string dispatch) |> U.to_int in
      Unix.sleepf (float_of_int wait /. 1000.);
      loop ()
    end in
  loop ()

let apply_effect session dispatch event =
  let response = call session event in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id dispatch) true response)

let type_text session title =
  send (Model.ChangeOutlinerText ("editing", title, String.length title));
  let dispatch = take_ready () in
  check_eq (kind dispatch) "change-outliner-text";
  apply_effect session dispatch ["type", `String "textChanged"; "title", `String title;
    "caretUTF16Offset", `Int (String.length title)]

let dispatch_caret session caret =
  send (Model.MoveOutlinerCaret ("editing", caret));
  let move = take_ready () in
  check_eq (kind move) "move-outliner-caret";
  move

let respond_caret session move caret =
  apply_effect session move ["type", `String "caretMoved"; "caretUTF16Offset", `Int caret]

let move_caret session caret = respond_caret session (dispatch_caret session caret) caret

let tap_another session =
  send (Model.BeginOutlinerEdit "another");
  let tap = take_ready () in
  check_eq (kind tap) "tap-outliner-block";
  tap

let resolve_tap_another session tap =
  let response = call session ["type", `String "tapBlock"; "uuid", `String "another"] in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id tap) true response)

let editing_uuid () =
  Option.map (fun (editing : Model.outliner_editing) -> editing.editing_uuid)
    (App.model (Native_bridge.app ())).Model.outliner_editing

let editing_title () =
  Option.map (fun (editing : Model.outliner_editing) -> editing.editing_title)
    (App.model (Native_bridge.app ())).Model.outliner_editing

let save_and_sync session saved expected =
  let save = take_ready () in
  check_eq (kind save) "save-outliner-editing";
  apply_effect session save ["type", `String "saveEditing"];
  check_eq ~msg:"save stages the expected draft" !saved.Cache_model.title expected;
  let sync = take_ready () in
  check_eq (kind sync) "sync-pending";
  ignore (Native_bridge.resolve_effect (effect_id sync) true "")

let drain_without_save msg =
  let rec loop remaining =
    if remaining = 0 then fail (msg ^ ": drain did not settle");
    let dispatch = take_ready () in
    match kind dispatch with
    | "" -> ()
    | "save-outliner-editing" -> fail (msg ^ ": stale save dispatched")
    | _ ->
      ignore (Native_bridge.resolve_effect (effect_id dispatch) true "");
      loop (remaining - 1)
  in
  loop 8

let check_switch_saves msg saves =
  check_eq ~msg:(msg ^ ": outgoing draft saved exactly once")
    (List.rev saves) [("editing", "Draft #tag")];
  check ~msg:(msg ^ ": target block not written")
    (not (List.exists (fun (uuid, _) -> uuid = "another") saves))

let idle_save_commits_once_then_wakes_sync () = with_editor (fun session saved ->
  type_text session "After";
  check_eq (!saved).Cache_model.title "Before";
  check_eq ~msg:"the core emits an explicit deadline before autosave" (kind (Native_bridge.take_effect ())) "wait";
  let save = take_ready () in
  check_eq (kind save) "save-outliner-editing";
  apply_effect session save ["type", `String "saveEditing"];
  check_eq (!saved).Cache_model.title "After";
  let sync = take_ready () in
  check_eq ~msg:"shared save policy wakes pending sync" (kind sync) "sync-pending";
  ignore (Native_bridge.resolve_effect (effect_id sync) true "");
  check_eq (Native_bridge.take_effect ()) "")

let autocomplete_suppresses_idle_save () = with_editor (fun session saved ->
  type_text session "#";
  check_eq (pending_kinds ()) [];
  check_eq (Native_bridge.take_effect ()) "";
  check_eq (!saved).Cache_model.title "Before")

let composing_text_waits_for_commit_before_autosaving () = with_editor (fun session saved ->
  let title = "Composing" in
  send (Model.ComposeOutlinerText ("editing", title, 9));
  send (Model.MoveOutlinerCaret ("editing", 3));
  let dispatch = take_ready () in
  check_eq (kind dispatch) "compose-outliner-text";
  let encoded = member "effect" (J.from_string dispatch) in
  check_eq (member "value" encoded) (`Int 3);
  let response = Rpc_test.dispatch_json session "executeEffect" (J.to_string encoded) |> J.to_string in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id dispatch) true response);
  check_eq (pending_kinds ()) [];
  check_eq (!saved).Cache_model.title "Before";
  type_text session title;
  check_eq (pending_kinds ()) ["save-outliner-editing"])

let completion_resumes_the_save_deadline () = with_editor (fun session _ ->
  type_text session "[[";
  check_eq (pending_kinds ()) [];
  send (Model.ChooseOutlinerAutocomplete "Another");
  let choice = take_ready () in
  check_eq (kind choice) "choose-outliner-autocomplete";
  apply_effect session choice ["type", `String "chooseAutocomplete"; "value", `String "Another"];
  check ~msg:"completed input gets a shared save deadline"
    (List.mem "save-outliner-editing" (pending_kinds ())))


let closing_autocomplete_by_caret_arms_debounced_save () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  check ~msg:"open tag suggestions suppress autosave" (autocomplete_open ());
  check_eq (pending_kinds ()) [];
  check_eq (Native_bridge.take_effect ()) "";
  move_caret session 7;
  check ~msg:"moving inside an open tag keeps suggestions" (autocomplete_open ());
  check_eq ~msg:"moving inside an open tag schedules nothing" (pending_kinds ()) [];
  check_eq (Native_bridge.take_effect ()) "";
  type_text session "Draft #tagx";
  check ~msg:"typing while suggestions stay open keeps them open" (autocomplete_open ());
  check_eq (pending_kinds ()) [];
  check_eq (Native_bridge.take_effect ()) "";
  send (Model.MoveOutlinerCaret ("editing", 0));
  check_eq ~msg:"caret dispatch does not arm a speculative save"
    (pending_kinds ()) ["move-outliner-caret"];
  check_eq (save_ids ()) [];
  let move = take_ready () in
  check_eq (kind move) "move-outliner-caret";
  respond_caret session move 0;
  check ~msg:"closing autocomplete clears the suggestion" (not (autocomplete_open ()));
  check_eq ~msg:"closing autocomplete arms one save deadline"
    (pending_kinds ()) ["save-outliner-editing"];
  check_eq (!saved).Cache_model.title "Before";
  check_eq ~msg:"the caret-closed draft waits for the save debounce"
    (kind (Native_bridge.take_effect ())) "wait";
  save_and_sync session saved "Draft #tagx";
  check_eq ~msg:"the caret-closed draft stages once" (pending_kinds ()) [])

let caret_closed_autocomplete_save_tracks_newer_draft () = with_editor (fun session saved ->
  type_text session "Draft #";
  move_caret session 0;
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  let armed_id = List.hd (save_ids ()) in
  send (Model.ChangeOutlinerText ("editing", "Newer draft", 11));
  check ~msg:"newer typing cancels the caret-armed save before it dispatches"
    (not (List.mem "save-outliner-editing" (pending_kinds ())));
  let input = take_ready () in
  check_eq (kind input) "change-outliner-text";
  apply_effect session input ["type", `String "textChanged"; "title", `String "Newer draft";
    "caretUTF16Offset", `Int 11];
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  let newer_id = List.hd (save_ids ()) in
  check ~msg:"the newer draft gets a fresh save token" (newer_id <> armed_id);
  save_and_sync session saved "Newer draft";
  check_eq ~msg:"only the newer draft stages" (pending_kinds ()) [])

let ordinary_caret_motion_preserves_autosave_without_extra_writes () = with_editor (fun session saved ->
  type_text session "Draft";
  let armed = List.hd (save_ids ()) in
  send (Model.MoveOutlinerCaret ("editing", 2));
  check_eq ~msg:"ordinary caret movement keeps the existing save token" (save_ids ()) [armed];
  let move = take_ready () in
  check_eq (kind move) "move-outliner-caret";
  respond_caret session move 2;
  check_eq ~msg:"ordinary caret movement does not add or replace a save"
    (pending_kinds ()) ["save-outliner-editing"];
  check_eq ~msg:"ordinary caret movement did not reset the armed deadline"
    (save_ids ()) [armed];
  save_and_sync session saved "Draft";
  move_caret session 1;
  check_eq ~msg:"ordinary caret motion after a completed save schedules no new write"
    (List.filter ((<>) "sync-pending") (pending_kinds ())) [];
  check_eq (save_ids ()) [];
  check_eq (!saved).Cache_model.title "Draft")

let delayed_caret_response_then_newer_typing_does_not_arm_stale_save () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  let move = dispatch_caret session 0 in
  let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  send (Model.ChangeOutlinerText ("editing", "Newer draft", 11));
  check_eq ~msg:"newer typing clears the unfinalized caret closure"
    (pending_kinds ()) ["change-outliner-text"];
  ignore (Native_bridge.apply_response held);
  ignore (Native_bridge.resolve_effect (effect_id move) true held);
  check_eq ~msg:"late move response cannot arm a stale save"
    (pending_kinds ()) ["change-outliner-text"];
  let input = take_ready () in
  check_eq (kind input) "change-outliner-text";
  apply_effect session input ["type", `String "textChanged"; "title", `String "Newer draft";
    "caretUTF16Offset", `Int 11];
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  check_eq (!saved).Cache_model.title "Before";
  save_and_sync session saved "Newer draft";
  check_eq (pending_kinds ()) [])

let failed_caret_move_clears_closure_and_arms_nothing () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  let move = dispatch_caret session 0 in
  let response = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id move) false "move rejected");
  check ~msg:"the response clears suggestions" (not (autocomplete_open ()));
  check ~msg:"a failed move arms no save" (save_ids () = []);
  drain_without_save "failed caret move";
  check_eq ~msg:"a failed move schedules no save retry" (save_ids ()) [];
  check_eq !saved.Cache_model.title "Before";
  move_caret session 2;
  check_eq ~msg:"ordinary motion after a failed move arms no save" (save_ids ()) [];
  check_eq ~msg:"ordinary motion after a failed move schedules nothing" (pending_kinds ()) [];
  check_eq !saved.Cache_model.title "Before")

let dispatched_tap_then_caret_move_before_tap_response_does_not_save () =
  with_two_blocks (fun session saves _blocks ->
    type_text session "Draft #tag";
    check (autocomplete_open ());
    let tap = tap_another session in
    send (Model.MoveOutlinerCaret ("editing", 0));
    check_eq ~msg:"caret dispatch while the tap is in flight arms no save"
      (save_ids ()) [];
    check_eq (pending_kinds ()) ["move-outliner-caret"];
    let move = take_ready () in
    check_eq (kind move) "move-outliner-caret";
    resolve_tap_another session tap;
    check_eq ~msg:"the dispatched tap switched to the other block"
      (editing_uuid ()) (Some "another");
    check_eq ~msg:"the switch leaves no save armed" (save_ids ()) [];
    check_switch_saves "tap response first" !saves;
    let staged_at_switch = !saves in
    respond_caret session move 0;
    check_eq ~msg:"the late caret response for the old block arms no save"
      (save_ids ()) [];
    check_eq ~msg:"the late caret response stages nothing" !saves staged_at_switch;
    drain_without_save "late caret response";
    check_eq ~msg:"no stale save is staged after the switch" !saves staged_at_switch)

let caret_response_before_dispatched_tap_response_does_not_arm_stale_save () =
  with_two_blocks (fun session saves _blocks ->
    type_text session "Draft #tag";
    check (autocomplete_open ());
    let tap = tap_another session in
    send (Model.MoveOutlinerCaret ("editing", 0));
    check_eq ~msg:"caret dispatch arms no speculative save" (save_ids ()) [];
    let move = take_ready () in
    check_eq (kind move) "move-outliner-caret";
    respond_caret session move 0;
    check ~msg:"the response closes suggestions for the old block" (not (autocomplete_open ()));
    check_eq ~msg:"a closing move cannot arm a save while the tap switch is in flight"
      (save_ids ()) [];
    resolve_tap_another session tap;
    check_eq ~msg:"the tap still switches to the other block"
      (editing_uuid ()) (Some "another");
    check_eq ~msg:"the switch leaves no save armed" (save_ids ()) [];
    check_switch_saves "caret response first" !saves;
    let staged_at_switch = !saves in
    drain_without_save "late tap response";
    check_eq ~msg:"no stale save is staged after the late tap response"
      !saves staged_at_switch)

let rapid_caret_moves_arm_one_save_after_the_final_response () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  check (autocomplete_open ());
  send (Model.MoveOutlinerCaret ("editing", 0));
  send (Model.MoveOutlinerCaret ("editing", 10));
  send (Model.MoveOutlinerCaret ("editing", 0));
  check_eq ~msg:"rapid caret movement coalesces before dispatch"
    (pending_kinds ()) ["move-outliner-caret"];
  check_eq ~msg:"rapid caret movement arms no speculative save" (save_ids ()) [];
  let move = take_ready () in
  check_eq (kind move) "move-outliner-caret";
  respond_caret session move 0;
  check ~msg:"the final caret transition closes suggestions" (not (autocomplete_open ()));
  check_eq ~msg:"the final caret transition arms one save" (List.length (save_ids ())) 1;
  check_eq ~msg:"the rapid-move draft waits for the debounce"
    (kind (Native_bridge.take_effect ())) "wait";
  save_and_sync session saved "Draft #tag";
  check_eq (pending_kinds ()) [])

let multiple_dispatched_caret_moves_arm_one_save_after_responses () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  check (autocomplete_open ());
  let first = dispatch_caret session 0 in
  let second = dispatch_caret session 10 in
  let third = dispatch_caret session 0 in
  check_eq ~msg:"dispatched caret movement arms no speculative save" (save_ids ()) [];
  respond_caret session first 0;
  check_eq ~msg:"an early response does not consume the latest caret transition"
    (save_ids ()) [];
  respond_caret session second 10;
  check_eq ~msg:"an intermediate response does not arm a save" (save_ids ()) [];
  respond_caret session third 0;
  check_eq ~msg:"the latest caret response arms exactly one save"
    (List.length (save_ids ())) 1;
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  save_and_sync session saved "Draft #tag";
  check_eq (pending_kinds ()) [])

let newer_text_replaces_deadline_and_stale_resolution () = with_editor (fun session _ ->
  type_text session "First";
  let old_save = List.find (fun eff ->
    member "kind" (J.from_string (Native_bridge.encode_effect eff)) = `String "save-outliner-editing")
    (App.model (Native_bridge.app ())).Model.pending_effects in
  send (Model.ChangeOutlinerText ("editing", "Second", 6));
  check ~msg:"new input removes the old save" (not (List.mem "save-outliner-editing" (pending_kinds ())));
  ignore (Native_bridge.resolve_effect (Model.effect_id old_save) true "stale");
  let input = take_ready () in
  apply_effect session input ["type", `String "textChanged"; "title", `String "Second"; "caretUTF16Offset", `Int 6];
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  check ~msg:"the new deadline has its own token"
    (Model.effect_id (List.hd (App.model (Native_bridge.app ())).Model.pending_effects) <> Model.effect_id old_save))

let structural_input_cancels_save_without_waiting () =
  List.iter (fun action -> with_editor (fun session _ ->
    type_text session "Draft";
    send action;
    check ~msg:"structure operations cancel the old save" (not (List.mem "save-outliner-editing" (pending_kinds ())));
    check ~msg:"structure operations are immediately dispatchable" (kind (Native_bridge.take_effect ()) <> "wait")))
    [Model.ReturnOutlinerEditor ("editing", "Draft", 5);
     Model.BackspaceOutlinerEditor ("editing", "Draft", 0);
     Model.BeginOutlinerEdit "another";
     Model.SelectSidebarPage "another"]

let caret_and_hydration_keep_the_save_deadline () = with_editor (fun session _ ->
  type_text session "Draft";
  let save_id = Model.effect_id (List.hd (App.model (Native_bridge.app ())).Model.pending_effects) in
  send (Model.MoveOutlinerCaret ("editing", 2));
  send (Model.EnsureOutlinerRows ["editing"]);
  check ~msg:"transient native caret and viewport updates retain the save token"
    (List.exists (fun eff -> Model.effect_id eff = save_id)
      (App.model (Native_bridge.app ())).Model.pending_effects);
  check_eq (kind (Native_bridge.take_effect ())) "hydrate-outliner-rows";
  let caret = take_ready () in
  check_eq ~msg:"caret input is not blocked behind a later autosave" (kind caret) "move-outliner-caret";
  check_eq (kind (Native_bridge.take_effect ())) "wait")

let late_text_resolution_after_navigation_does_not_arm_save () = with_editor (fun session _ ->
  send (Model.ChangeOutlinerText ("editing", "Draft", 5));
  let input = take_ready () in
  send (Model.SelectSidebarPage "another");
  apply_effect session input ["type", `String "textChanged"; "title", `String "Draft"; "caretUTF16Offset", `Int 5];
  check ~msg:"a late response cannot schedule a save on another route"
    (not (List.mem "save-outliner-editing" (pending_kinds ()))))

let platform_delete_confirmation_uses_shared_effects () = with_editor (fun session _ ->
  ignore (Native_bridge.apply_response (call session ["type", `String "cancelEditing"]));
  ignore (Native_bridge.apply_response (call session ["type", `String "longPressBlock"; "uuid", `String "editing"]));
  ignore (Native_bridge.apply_response (call session ["type", `String "toolbar"; "action", `String "delete"]));
  ignore (Native_bridge.apply_host_update "confirm-outliner-delete" "null");
  let dispatch = take_ready () in
  check_eq (kind dispatch) "confirm-outliner-delete";
  apply_effect session dispatch ["type", `String "confirmDelete"];
  check ~msg:"platform confirmations use the core mutation sync policy"
    (List.mem "sync-pending" (pending_kinds ())))

let externally_restored_pending_work_wakes_sync_once () = with_editor (fun session _ ->
  ignore (call session ["type", `String "textChanged"; "title", `String "Restored"; "caretUTF16Offset", `Int 8]);
  let response = call session ["type", `String "saveEditing"] in
  ignore (Native_bridge.apply_response response);
  check_eq ~msg:"external core responses share the mutation wake policy" (pending_kinds ()) ["sync-pending"];
  ignore (Native_bridge.apply_response response);
  check_eq (pending_kinds ()) ["sync-pending"];
  let sync = take_ready () in
  ignore (Native_bridge.apply_response response);
  check_eq ~msg:"an active sync pump owns its remaining operations" (pending_kinds ()) [];
  ignore (Native_bridge.resolve_effect (effect_id sync) true response))

let full_pending_responses_do_not_restart_a_completed_pump () = with_editor (fun session _ ->
  ignore (call session ["type", `String "textChanged"; "title", `String "Draft"; "caretUTF16Offset", `Int 5]);
  ignore (Native_bridge.apply_response (call session ["type", `String "saveEditing"]));
  let sync = take_ready () in
  check_eq (kind sync) "sync-pending";
  ignore (Native_bridge.resolve_effect (effect_id sync) true "");
  let dispatch action payload = Rpc_session.call session (J.to_string (`Assoc [
    "apiVersion", `Int 1; "method", `String "dispatch";
    "params", `Assoc ["action", `String action; "payload", `String payload;
      "projection", `String "snapshot"]])) in
  let started = dispatch "beginPendingSync" "" in
  ignore (Native_bridge.apply_response started);
  check_eq ~msg:"the pump's own full snapshots cannot request another pump" (pending_kinds ()) [];
  let id = member "result" (J.from_string started) |> member "pendingSyncRequest" |> member "id" in
  let failed = dispatch "completePendingSync" (J.to_string (`Assoc [
    "id", id; "status", `Int 403; "body", `String "denied"; "error", `Null])) in
  ignore (Native_bridge.apply_response failed);
  check_eq ~msg:"a permanent failure cannot bypass the retry budget through snapshot wakeups"
    (List.filter ((<>) "report-error") (pending_kinds ())) [];
  let report = take_ready () in
  check_eq (kind report) "report-error";
  ignore (Native_bridge.resolve_effect (effect_id report) true "");
  check_eq ~msg:"reporting a failure cannot restart the upload pump" (pending_kinds ()) [])

let toolbar_actions_that_keep_editing_preserve_autosave () =
  List.iter (fun action -> with_editor (fun session saved ->
    type_text session "Draft";
    let before = List.find (function Model.SaveOutlinerEditingEffect _ -> true | _ -> false)
      (App.model (Native_bridge.app ())).Model.pending_effects in
    send (Model.PerformOutlinerToolbarAction action);
    check ~msg:(action ^ " retains the current save deadline")
      (List.exists (fun pending -> Model.effect_id pending = Model.effect_id before)
        (App.model (Native_bridge.app ())).Model.pending_effects);
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    apply_effect session toolbar ["type", `String "toolbar"; "action", `String action];
    let rec next_save () =
      let pending = take_ready () in
      if kind pending = "sync-pending" then next_save () else pending in
    let save = next_save () in
    check_eq (kind save) "save-outliner-editing";
    apply_effect session save ["type", `String "saveEditing"];
    check_eq ~msg:(action ^ " cannot strand the draft") (!saved).Cache_model.title "Draft"))
    ["indent"; "outdent"; "moveUp"; "moveDown"; "task"; "camera"; "audio"; "attachment"]

let toolbar_line_break_saves_the_draft () = with_editor (fun session saved ->
  type_text session "Draft";
  let rec next_ready () =
    let pending = take_ready () in
    if kind pending = "sync-pending" then next_ready () else pending in
  apply_effect session (next_ready ()) ["type", `String "saveEditing"];
  send (Model.PerformOutlinerToolbarAction "lineBreak");
  let toolbar = next_ready () in
  check_eq (kind toolbar) "outliner-toolbar";
  apply_effect session toolbar ["type", `String "toolbar"; "action", `String "lineBreak"];
  let save = next_ready () in
  check_eq (kind save) "save-outliner-editing";
  apply_effect session save ["type", `String "saveEditing"];
  check_eq ~msg:"a line break without further typing is saved" (!saved).Cache_model.title "Draft\n")

let an_old_noop_save_cannot_mark_newer_typing_synced () = with_editor (fun session _ ->
  ignore (Native_bridge.apply_response (Rpc_session.call session
    {|{"apiVersion":1,"method":"dispatch","params":{"action":"startWebSocket"}}|}));
  type_text session "Before";
  let save = take_ready () in
  check_eq (kind save) "save-outliner-editing";
  send (Model.ChangeOutlinerText ("editing", "New draft", 9));
  apply_effect session save ["type", `String "saveEditing"];
  check_eq ~msg:"a save acknowledgement cannot hide newer native input"
    (App.model (Native_bridge.app ())).Model.sync_state Model.SyncingState;
  check ~msg:"new input remains dispatchable" (kind (take_ready ()) = "change-outliner-text"))

let backspace_without_a_merge_target_still_saves_the_draft () = with_editor (fun session saved ->
  type_text session "Draft";
  let revision = (App.model (Native_bridge.app ())).Model.outliner_selection_revision in
  send (Model.BackspaceOutlinerEditor ("editing", "Draft", 0));
  let backspace = take_ready () in
  check_eq (kind backspace) "backspace-outliner-editor";
  apply_effect session backspace ["type", `String "backspacePressed"; "uuid", `String "editing";
    "title", `String "Draft"; "selectionLength", `Int 0];
  check_eq ~msg:"a no-op backspace acknowledges the native editor handoff"
    (App.model (Native_bridge.app ())).Model.outliner_selection_revision (revision + 1);
  check ~msg:"a structural no-op cannot cancel the final save" (List.mem "save-outliner-editing" (pending_kinds ()));
  let save = take_ready () in
  check_eq (kind save) "save-outliner-editing";
  apply_effect session save ["type", `String "saveEditing"];
  check_eq (!saved).Cache_model.title "Draft")

let failed_structural_input_releases_the_native_handoff () =
  List.iter (fun action -> with_editor (fun _ _ ->
    let revision = (App.model (Native_bridge.app ())).Model.outliner_selection_revision in
    send action;
    let dispatch = take_ready () in
    ignore (Native_bridge.resolve_effect (effect_id dispatch) false "Operation rejected");
    check_eq ~msg:"a failed structural request cannot leave native typing buffered forever"
      (App.model (Native_bridge.app ())).Model.outliner_selection_revision (revision + 1)))
    [Model.BackspaceOutlinerEditor ("editing", "Before", 0);
     Model.ReturnOutlinerEditor ("editing", "Before", 0)]

let deleting_text_replaces_the_save_with_the_latest_content () =
  List.iter (fun title -> with_editor (fun session saved ->
    type_text session "Text to delete 中文 😀";
    type_text session title;
    let save = take_ready () in
    check_eq (kind save) "save-outliner-editing";
    apply_effect session save ["type", `String "saveEditing"];
    check_eq ~msg:"backspace and selected text deletion save the remaining content" (!saved).Cache_model.title title))
    ["Text to delete 中文 "; "Text 中文 😀"; ""]

let rapid_editing_and_reparenting_settles_after_the_last_save () =
  let module G = Graph_runtime_test in
  let module R = Graph_runtime in
  let module Ds = Datascript in
  let page = "00000000-0000-4000-8000-000000000001" in
  let editing = "00000000-0000-4000-8000-000000000010" in
  let previous = "00000000-0000-4000-8000-000000000011" in
  G.with_runtime (fun path conn runtime ->
    Fun.protect ~finally:(fun () -> ignore (Native_bridge.dispose ()); G.cleanup_store path) (fun () ->
      ignore (Ds.reset_conn conn (Ds.db_with [
        G.add 1 "block/uuid" (Ds.Uuid page);
        G.add 10 "block/uuid" (Ds.Uuid editing);
        G.add 10 "block/order" (Ds.String "a1");
        G.add 11 "block/uuid" (Ds.Uuid previous);
        G.add 11 "block/title" (Ds.String "Previous");
        G.add 11 "block/page" (Ds.Ref 1);
        G.add 11 "block/parent" (Ds.Ref 1);
        G.add 11 "block/order" (Ds.String "a0")
      ] (Ds.conn_db conn)));
      R.rebase runtime 42 [] [];
      let apply_journal body =
        let ( let* ) = Result.bind in
        let* journal = Journal_sync.decode body in
        let* applied = Journal_sync.apply (fun value -> Ok value) conn (R.state runtime).server_t journal in
        R.rebase ~changed_attributes:applied.changed_attributes runtime journal.t
          applied.operation_ids applied.changed_uuids;
        Ok () in
      let session = Rpc_session.create_session { Rpc_session.default_options with
        graph_blocks = Some (fun () -> Some (R.blocks_for_page runtime page));
        graph_page_blocks = Some (fun uuid -> Some (R.blocks_for_page runtime uuid));
        graph_sidebar_pages = Some (fun () -> Some (R.sidebar_pages runtime));
        authoritative_graph_blocks = Some (fun _uuids -> Some (Graph_read.blocks_for_page (fun value -> Ok value) (Ds.conn_db conn) page));
        sync_cursor = Some (fun () -> Some (R.state runtime).server_t);
        stage_operation = Some (R.stage runtime);
        prepare_operation = Some (R.prepare_sync runtime);
        prepare_operations = Some (R.prepare_sync_batch runtime);
        pending_operations = Some (fun () -> R.pending_operations runtime);
        apply_sync_event = Some apply_journal } in
      let dispatch action payload = Rpc_session.call session (J.to_string (`Assoc [
        "apiVersion", `Int 1; "method", `String "dispatch";
        "params", `Assoc ["action", `String action; "payload", `String payload]])) in
      ignore (dispatch "configure" {|{"baseUrl":"http://localhost","graphId":"plain-1","token":"access"}|});
      ignore (dispatch "selectPage" page);
      ignore (dispatch "startWebSocket" "");
      ignore (Native_bridge.initialize 2 2 3);
      ignore (Native_bridge.apply_response (call session ["type", `String "tapBlock"; "uuid", `String editing]));
      let held_sync = ref None in
      let perform action expected event =
        send action;
        let rec next () =
          let pending = take_ready () in
          match kind pending with
          | "sync-pending" -> held_sync := Some (effect_id pending); next ()
          | "save-outliner-editing" when expected <> "save-outliner-editing" ->
            apply_effect session pending ["type", `String "saveEditing"]; next ()
          | actual -> check_eq actual expected; apply_effect session pending event in
        next () in
      for index = 1 to 60 do
        let title = Printf.sprintf "Draft %d" index in
        perform (Model.ChangeOutlinerText (editing, title, String.length title)) "change-outliner-text"
          ["type", `String "textChanged"; "title", `String title; "caretUTF16Offset", `Int (String.length title)];
        let action = if index mod 2 = 1 then "indent" else "outdent" in
        perform (Model.PerformOutlinerToolbarAction action) "outliner-toolbar"
          ["type", `String "toolbar"; "action", `String action]
      done;
      let rec save () =
        let pending = take_ready () in
        if kind pending = "sync-pending" then (held_sync := Some (effect_id pending); save ())
        else (check_eq (kind pending) "save-outliner-editing";
          apply_effect session pending ["type", `String "saveEditing"]) in
      save ();
      let rec pump response count =
        check ~msg:"the pending pump makes bounded progress" (count <= 122);
        check_eq ~msg:response (member "ok" (J.from_string response)) (`Bool true);
        ignore (Native_bridge.apply_response response);
        match member "pendingSyncRequest" (member "result" (J.from_string response)) with
        | `Null -> count
        | request ->
          let txs = member "bodyObject" request |> member "txs" |> U.to_list in
          let before = (R.state runtime).server_t in
          let body = J.to_string (`Assoc ["type", `String "tx/batch/ok";
            "t-before", `Int before; "t", `Int (before + List.length txs);
            "txs", `List (List.mapi (fun index tx -> `Assoc [
              "t", `Int (before + index + 1); "tx-id", member "tx-id" tx; "tx", member "tx" tx]) txs)]) in
          pump (dispatch "completePendingSync" (J.to_string (`Assoc ["id", member "id" request;
            "status", `Int 200; "body", `String body; "error", `Null]))) (count + List.length txs) in
      let requests = pump (dispatch "beginPendingSync" "") 0 in
      check ~msg:"rapid structural changes actually reached the server" (requests >= 60);
      Option.iter (fun id -> ignore (Native_bridge.resolve_effect id true "")) !held_sync;
      (* The last keystrokes may undo a draft after the network has caught up. *)
      List.iter (fun title ->
        perform (Model.ChangeOutlinerText (editing, title, String.length title)) "change-outliner-text"
          ["type", `String "textChanged"; "title", `String title; "caretUTF16Offset", `Int (String.length title)])
        ["Draft 60x"; "Draft 60"];
      save ();
      check_eq ~msg:"all semantic operations have been acknowledged" (R.pending_operations runtime) [];
      check_eq ~msg:"a final no-op autosave settles the visible sync status"
        (App.model (Native_bridge.app ())).Model.sync_state Model.SyncedState;
      check_eq (G.title (Ds.conn_db conn) editing) "Draft 60";
      check_eq (List.find (fun (block : Cache_model.block) -> block.uuid = editing)
        (R.blocks_for_page runtime page)).parent_id (Some page)))

let closing_autocomplete_survives_followup_move_before_resolution () = with_editor (fun session saved ->
  type_text session "Draft #tag";
  check (autocomplete_open ());
  send (Model.MoveOutlinerCaret ("editing", 0));
  let first = take_ready () in
  check_eq (kind first) "move-outliner-caret";
  let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  ignore (Native_bridge.apply_response held);
  check ~msg:"the applied snapshot closes suggestions before resolution" (not (autocomplete_open ()));
  send (Model.MoveOutlinerCaret ("editing", 1));
  check_eq ~msg:"the follow-up move coalesces without arming a speculative save"
    (pending_kinds ()) ["move-outliner-caret"];
  check_eq (save_ids ()) [];
  ignore (Native_bridge.resolve_effect (effect_id first) true held);
  check_eq ~msg:"the superseded move does not arm before the follow-up resolves"
    (save_ids ()) [];
  check_eq (pending_kinds ()) ["move-outliner-caret"];
  let second = take_ready () in
  check_eq (kind second) "move-outliner-caret";
  respond_caret session second 1;
  check_eq ~msg:"the final follow-up move arms exactly one save"
    (List.length (save_ids ())) 1;
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  check_eq ~msg:"the caret-closed draft waits for the save debounce"
    (kind (Native_bridge.take_effect ())) "wait";
  save_and_sync session saved "Draft #tag";
  check_eq (pending_kinds ()) [];
  check_eq !saved.Cache_model.title "Draft #tag";
  move_caret session 0;
  check_eq ~msg:"ordinary caret motion after the completed save schedules no new write"
    (List.filter ((<>) "sync-pending") (pending_kinds ())) [];
  check_eq (save_ids ()) [])

let closing_autocomplete_survives_coalesced_pending_move_after_snapshot () = with_editor (fun session saved ->
  type_text session "Draft #";
  check (autocomplete_open ());
  let first = dispatch_caret session 0 in
  send (Model.MoveOutlinerCaret ("editing", 1));
  check_eq (pending_kinds ()) ["move-outliner-caret"];
  let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  ignore (Native_bridge.apply_response held);
  check ~msg:"the applied response closes suggestions" (not (autocomplete_open ()));
  ignore (Native_bridge.resolve_effect (effect_id first) true held);
  check_eq ~msg:"the in-flight move does not arm while a marked move is pending"
    (save_ids ()) [];
  check_eq (pending_kinds ()) ["move-outliner-caret"];
  send (Model.MoveOutlinerCaret ("editing", 2));
  check_eq ~msg:"the superseding move remains coalesced in pending"
    (pending_kinds ()) ["move-outliner-caret"];
  check_eq (save_ids ()) [];
  send (Model.MoveOutlinerCaret ("editing", 3));
  check_eq ~msg:"repeated coalescing keeps one pending caret move"
    (pending_kinds ()) ["move-outliner-caret"];
  check_eq (save_ids ()) [];
  let last = take_ready () in
  check_eq (kind last) "move-outliner-caret";
  respond_caret session last 3;
  check_eq ~msg:"the last coalesced move arms exactly one save"
    (List.length (save_ids ())) 1;
  check_eq (pending_kinds ()) ["save-outliner-editing"];
  save_and_sync session saved "Draft #";
  check_eq (pending_kinds ()) [])

let transferred_caret_closure_is_cancelled_by_newer_typing () = with_editor (fun session saved ->
  type_text session "Draft #";
  let first = dispatch_caret session 0 in
  let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  ignore (Native_bridge.apply_response held);
  send (Model.MoveOutlinerCaret ("editing", 1));
  check_eq (pending_kinds ()) ["move-outliner-caret"];
  send (Model.ChangeOutlinerText ("editing", "Newer draft", 11));
  check_eq ~msg:"newer typing cancels the transferred caret closure"
    (pending_kinds ()) ["change-outliner-text"];
  ignore (Native_bridge.resolve_effect (effect_id first) true held);
  check_eq ~msg:"the late older move cannot arm a stale save" (save_ids ()) [];
  let input = take_ready () in
  check_eq (kind input) "change-outliner-text";
  apply_effect session input ["type", `String "textChanged"; "title", `String "Newer draft";
    "caretUTF16Offset", `Int 11];
  check_eq ~msg:"newer typing arms only its own save" (List.length (save_ids ())) 1;
  save_and_sync session saved "Newer draft";
  check_eq (pending_kinds ()) [])

let failed_followup_move_arms_no_transferred_save () = with_editor (fun session saved ->
  type_text session "Draft #";
  let first = dispatch_caret session 0 in
  let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
  ignore (Native_bridge.apply_response held);
  send (Model.MoveOutlinerCaret ("editing", 1));
  let second = take_ready () in
  ignore (Native_bridge.resolve_effect (effect_id first) true held);
  let response = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 1] in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id second) false "move rejected");
  check_eq ~msg:"a failed follow-up move arms no save" (save_ids ()) [];
  drain_without_save "failed follow-up caret move";
  check_eq ~msg:"the failed follow-up leaves no pending save" (save_ids ()) [];
  check_eq !saved.Cache_model.title "Before";
  move_caret session 2;
  check_eq ~msg:"ordinary motion after a failed follow-up arms no save" (save_ids ()) [];
  check_eq (pending_kinds ()) [])

let transferred_caret_closure_does_not_save_across_block_switch () =
  with_two_blocks (fun session saves _blocks ->
    type_text session "Draft #tag";
    let first = dispatch_caret session 0 in
    let held = call session ["type", `String "caretMoved"; "caretUTF16Offset", `Int 0] in
    ignore (Native_bridge.apply_response held);
    send (Model.MoveOutlinerCaret ("editing", 1));
    send (Model.BeginOutlinerEdit "another");
    ignore (Native_bridge.resolve_effect (effect_id first) true held);
    let move = take_ready () in
    check_eq (kind move) "move-outliner-caret";
    respond_caret session move 1;
    check_eq ~msg:"the cancelled same-block closure arms no save" (save_ids ()) [];
    let tap = take_ready () in
    check_eq (kind tap) "tap-outliner-block";
    resolve_tap_another session tap;
    check_eq ~msg:"the block switch still changes editing" (editing_uuid ()) (Some "another");
    check_switch_saves "follow-up caret close across block switch" !saves;
    let staged_at_switch = !saves in
    drain_without_save "follow-up caret close after block switch";
    check_eq !saves staged_at_switch)

let toolbar_literal_insertions_save_once_after_debounce () =
  List.iter (fun (action, expected) -> with_editor (fun session saved ->
    type_text session "Use `code";
    check ~msg:(action ^ " keeps suggestions closed inside an unclosed code span")
      (not (autocomplete_open ()));
    check_eq ~msg:(action ^ " typing alone arms a save deadline")
      (pending_kinds ()) ["save-outliner-editing"];
    send (Model.PerformOutlinerToolbarAction action);
    check_eq ~msg:(action ^ " insertion replaces the pending draft deadline")
      (pending_kinds ()) ["outliner-toolbar"];
    check_eq ~msg:(action ^ " insertion saves nothing before its response")
      (save_ids ()) [];
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    apply_effect session toolbar ["type", `String "toolbar"; "action", `String action];
    check_eq ~msg:(action ^ " inserts the literal marker")
      (editing_title ()) (Some expected);
    check ~msg:(action ^ " keeps suggestions closed after insertion")
      (not (autocomplete_open ()));
    check_eq ~msg:(action ^ " re-arms one save after a successful insertion")
      (pending_kinds ()) ["save-outliner-editing"];
    check_eq ~msg:(action ^ " arms exactly one save token") (List.length (save_ids ())) 1;
    check_eq ~msg:(action ^ " waits for the save debounce")
      (kind (Native_bridge.take_effect ())) "wait";
    save_and_sync session saved expected;
    check_eq ~msg:(action ^ " leaves no duplicate save pending") (pending_kinds ()) [];
    check_eq ~msg:(action ^ " schedules no stale follow-up effect")
      (Native_bridge.take_effect ()) ""))
    ["tag", "Use `code #"; "pageReference", "Use `code [[]]"]

let toolbar_open_suggestions_pause_until_dismissed () =
  List.iter (fun (action, expected) -> with_editor (fun session saved ->
    type_text session "Draft";
    send (Model.PerformOutlinerToolbarAction action);
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    apply_effect session toolbar ["type", `String "toolbar"; "action", `String action];
    check ~msg:(action ^ " opens ordinary suggestions") (autocomplete_open ());
    check_eq ~msg:(action ^ " keeps suggestions open without arming a save")
      (pending_kinds ()) [];
    check_eq ~msg:(action ^ " dispatches nothing while suggestions stay open")
      (Native_bridge.take_effect ()) "";
    check_eq ~msg:(action ^ " does not save while suggestions stay open")
      (!saved).Cache_model.title "Before";
    move_caret session 0;
    check ~msg:(action ^ " dismissal closes suggestions") (not (autocomplete_open ()));
    check_eq ~msg:(action ^ " arms one save after dismissal")
      (pending_kinds ()) ["save-outliner-editing"];
    check_eq (List.length (save_ids ())) 1;
    save_and_sync session saved expected;
    check_eq ~msg:(action ^ " leaves no extra save after dismissal") (pending_kinds ()) []))
    ["tag", "Draft #"; "pageReference", "Draft [[]]"]

let toolbar_back_to_back_literal_actions_save_final_title_once () =
  List.iter (fun (first_action, second_action, expected) -> with_editor (fun session saved ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction first_action);
    let first = take_ready () in
    check_eq (kind first) "outliner-toolbar";
    apply_effect session first ["type", `String "toolbar"; "action", `String first_action];
    check_eq ~msg:(first_action ^ " arms its own save first")
      (pending_kinds ()) ["save-outliner-editing"];
    send (Model.PerformOutlinerToolbarAction second_action);
    check_eq ~msg:(second_action ^ " replaces the intermediate deadline")
      (pending_kinds ()) ["outliner-toolbar"];
    check_eq ~msg:(second_action ^ " cancels the intermediate save")
      (save_ids ()) [];
    let second = take_ready () in
    check_eq (kind second) "outliner-toolbar";
    apply_effect session second ["type", `String "toolbar"; "action", `String second_action];
    check_eq ~msg:"the final literal insertion arms one save"
      (pending_kinds ()) ["save-outliner-editing"];
    check_eq (List.length (save_ids ())) 1;
    save_and_sync session saved expected;
    check_eq ~msg:"back-to-back literal insertions leave no duplicate"
      (pending_kinds ()) [];
    check_eq (Native_bridge.take_effect ()) ""))
    ["tag", "pageReference", "Use `code # [[]]";
     "pageReference", "tag", "Use `code [[ #]]"];
  with_editor (fun session saved ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let first = take_ready () in
    check_eq (kind first) "outliner-toolbar";
    send (Model.PerformOutlinerToolbarAction "pageReference");
    check_eq ~msg:"a second toolbar action stays pending behind the first"
      (pending_kinds ()) ["outliner-toolbar"];
    apply_effect session first ["type", `String "toolbar"; "action", `String "tag"];
    check_eq ~msg:"the first response arms no intermediate save while another action is pending"
      (save_ids ()) [];
    check_eq (pending_kinds ()) ["outliner-toolbar"];
    let second = take_ready () in
    check_eq (kind second) "outliner-toolbar";
    apply_effect session second ["type", `String "toolbar"; "action", `String "pageReference"];
    check_eq ~msg:"only the final overlapping action arms one save of the combined title"
      (pending_kinds ()) ["save-outliner-editing"];
    check_eq (List.length (save_ids ())) 1;
    save_and_sync session saved "Use `code # [[]]";
    check_eq (pending_kinds ()) [];
    check_eq (Native_bridge.take_effect ()) "")

let toolbar_literal_response_does_not_arm_stale_save_over_newer_typing () =
  with_editor (fun session saved ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    send (Model.ChangeOutlinerText ("editing", "Use `code!", 10));
    check_eq ~msg:"newer typing replaces the toolbar deadline"
      (pending_kinds ()) ["change-outliner-text"];
    let held = call session ["type", `String "toolbar"; "action", `String "tag"] in
    ignore (Native_bridge.apply_response held);
    check_eq ~msg:"the older toolbar snapshot cannot overwrite newer local text"
      (editing_title ()) (Some "Use `code!");
    ignore (Native_bridge.resolve_effect (effect_id toolbar) true held);
    check_eq ~msg:"the older toolbar response arms no stale save" (save_ids ()) [];
    check_eq (pending_kinds ()) ["change-outliner-text"];
    let input = take_ready () in
    check_eq (kind input) "change-outliner-text";
    apply_effect session input ["type", `String "textChanged"; "title", `String "Use `code!";
      "caretUTF16Offset", `Int 10];
    check_eq ~msg:"newer typing arms only its own save" (List.length (save_ids ())) 1;
    save_and_sync session saved "Use `code!";
    check_eq (pending_kinds ()) [];
    check_eq (Native_bridge.take_effect ()) "");
  with_editor (fun session saved ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    let held = call session ["type", `String "toolbar"; "action", `String "tag"] in
    ignore (Native_bridge.apply_response held);
    send (Model.ChangeOutlinerText ("editing", "Use `code #!", 11));
    check_eq ~msg:"newer typing queues after the applied toolbar snapshot"
      (pending_kinds ()) ["change-outliner-text"];
    ignore (Native_bridge.resolve_effect (effect_id toolbar) true held);
    check_eq ~msg:"a resolved toolbar response cannot arm a stale save over pending typing"
      (save_ids ()) [];
    let input = take_ready () in
    check_eq (kind input) "change-outliner-text";
    apply_effect session input ["type", `String "textChanged"; "title", `String "Use `code #!";
      "caretUTF16Offset", `Int 11];
    save_and_sync session saved "Use `code #!";
    check_eq (pending_kinds ()) [];
    check_eq (Native_bridge.take_effect ()) "");
  with_editor (fun session saved ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    send (Model.ChangeOutlinerText ("editing", "Use `code!", 10));
    let input = take_ready () in
    check_eq (kind input) "change-outliner-text";
    let held = call session ["type", `String "toolbar"; "action", `String "tag"] in
    ignore (Native_bridge.apply_response held);
    ignore (Native_bridge.resolve_effect (effect_id toolbar) true held);
    check_eq ~msg:"an in-flight newer edit blocks a stale toolbar save" (save_ids ()) [];
    apply_effect session input ["type", `String "textChanged"; "title", `String "Use `code!";
      "caretUTF16Offset", `Int 10];
    save_and_sync session saved "Use `code!";
    check_eq (pending_kinds ()) [];
    check_eq (Native_bridge.take_effect ()) "")

let failed_toolbar_literal_arms_no_save () = with_editor (fun session saved ->
  type_text session "Use `code";
  send (Model.PerformOutlinerToolbarAction "tag");
  let toolbar = take_ready () in
  check_eq (kind toolbar) "outliner-toolbar";
  let response = call session ["type", `String "toolbar"; "action", `String "tag"] in
  ignore (Native_bridge.apply_response response);
  ignore (Native_bridge.resolve_effect (effect_id toolbar) false "toolbar rejected");
  check_eq ~msg:"a failed literal toolbar insertion arms no save" (save_ids ()) [];
  drain_without_save "failed literal toolbar insertion";
  check_eq ~msg:"the failed insertion leaves no pending save" (save_ids ()) [];
  check_eq ~msg:"the failed insertion stages nothing" (!saved).Cache_model.title "Before")

let toolbar_literal_block_switch_commits_once () =
  with_two_blocks (fun session saves _blocks ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    apply_effect session toolbar ["type", `String "toolbar"; "action", `String "tag"];
    check_eq ~msg:"the literal insertion arms its own save before the switch"
      (pending_kinds ()) ["save-outliner-editing"];
    let tap = tap_another session in
    check_eq ~msg:"the block switch cancels the pending literal save" (save_ids ()) [];
    check_eq (kind tap) "tap-outliner-block";
    resolve_tap_another session tap;
    check_eq ~msg:"the switch still changes editing" (editing_uuid ()) (Some "another");
    check_eq ~msg:"the outgoing literal draft is staged exactly once"
      (List.rev !saves) [("editing", "Use `code #")];
    let staged_at_switch = !saves in
    drain_without_save "literal toolbar then block switch";
    check_eq ~msg:"the switch leaves no duplicate or stale save" !saves staged_at_switch);
  with_two_blocks (fun session saves _blocks ->
    type_text session "Use `code";
    send (Model.PerformOutlinerToolbarAction "tag");
    let toolbar = take_ready () in
    check_eq (kind toolbar) "outliner-toolbar";
    send (Model.BeginOutlinerEdit "another");
    check_eq ~msg:"the block switch queues behind the in-flight toolbar action"
      (pending_kinds ()) ["tap-outliner-block"];
    let held = call session ["type", `String "toolbar"; "action", `String "tag"] in
    ignore (Native_bridge.apply_response held);
    ignore (Native_bridge.resolve_effect (effect_id toolbar) true held);
    check_eq ~msg:"an in-flight block switch prevents arming the toolbar save"
      (save_ids ()) [];
    let tap = take_ready () in
    check_eq (kind tap) "tap-outliner-block";
    resolve_tap_another session tap;
    check_eq ~msg:"the queued switch still changes editing" (editing_uuid ()) (Some "another");
    check_eq ~msg:"the queued switch stages the outgoing literal draft once"
      (List.rev !saves) [("editing", "Use `code #")];
    let staged_at_switch = !saves in
    drain_without_save "in-flight toolbar then block switch";
    check_eq ~msg:"the queued switch leaves no duplicate save" !saves staged_at_switch)

let cases = [
  case "toolbar literal insertions save once after debounce" toolbar_literal_insertions_save_once_after_debounce;
  case "toolbar open suggestions pause until dismissed" toolbar_open_suggestions_pause_until_dismissed;
  case "toolbar back to back literal actions save final title once" toolbar_back_to_back_literal_actions_save_final_title_once;
  case "toolbar literal response does not arm stale save over newer typing" toolbar_literal_response_does_not_arm_stale_save_over_newer_typing;
  case "failed toolbar literal arms no save" failed_toolbar_literal_arms_no_save;
  case "toolbar literal block switch commits once" toolbar_literal_block_switch_commits_once;
  case "closing autocomplete survives follow-up move before resolution" closing_autocomplete_survives_followup_move_before_resolution;
  case "closing autocomplete survives coalesced pending move after snapshot" closing_autocomplete_survives_coalesced_pending_move_after_snapshot;
  case "transferred caret closure is cancelled by newer typing" transferred_caret_closure_is_cancelled_by_newer_typing;
  case "failed followup move arms no transferred save" failed_followup_move_arms_no_transferred_save;
  case "transferred caret closure does not save across block switch" transferred_caret_closure_does_not_save_across_block_switch;
  case "backspace without a merge target still saves the draft" backspace_without_a_merge_target_still_saves_the_draft;
  case "failed structural input releases the native handoff" failed_structural_input_releases_the_native_handoff;
  case "deleting text saves the latest content" deleting_text_replaces_the_save_with_the_latest_content;
  case "an old no-op save cannot mark newer typing synced" an_old_noop_save_cannot_mark_newer_typing_synced;
  case "toolbar actions that keep editing preserve autosave" toolbar_actions_that_keep_editing_preserve_autosave;
  case "toolbar line break saves the draft" toolbar_line_break_saves_the_draft;
  case "rapid editing and reparenting settles after the last save" rapid_editing_and_reparenting_settles_after_the_last_save;
  case "full pending responses never restart their own pump" full_pending_responses_do_not_restart_a_completed_pump;
  case "external pending work wakes sync once" externally_restored_pending_work_wakes_sync_once;
  case "platform deletion confirmation uses shared effects" platform_delete_confirmation_uses_shared_effects;
  case "idle save commits once then wakes sync" idle_save_commits_once_then_wakes_sync;
  case "autocomplete suppresses idle save" autocomplete_suppresses_idle_save;
  case "composing text waits for commit before autosaving" composing_text_waits_for_commit_before_autosaving;
  case "closing autocomplete by caret arms debounced save" closing_autocomplete_by_caret_arms_debounced_save;
  case "caret closed autocomplete save tracks newer draft" caret_closed_autocomplete_save_tracks_newer_draft;
  case "ordinary caret motion preserves autosave without extra writes" ordinary_caret_motion_preserves_autosave_without_extra_writes;
  case "delayed caret response then newer typing does not arm stale save" delayed_caret_response_then_newer_typing_does_not_arm_stale_save;
  case "failed caret move clears closure and arms nothing" failed_caret_move_clears_closure_and_arms_nothing;
  case "dispatched tap then caret move before tap response does not save" dispatched_tap_then_caret_move_before_tap_response_does_not_save;
  case "caret response before dispatched tap response does not arm stale save" caret_response_before_dispatched_tap_response_does_not_arm_stale_save;
  case "rapid caret moves arm one save after the final response" rapid_caret_moves_arm_one_save_after_the_final_response;
  case "multiple dispatched caret moves arm one save after responses" multiple_dispatched_caret_moves_arm_one_save_after_responses;
  case "completion resumes the save deadline" completion_resumes_the_save_deadline;
  case "new text replaces deadline and ignores stale resolution" newer_text_replaces_deadline_and_stale_resolution;
  case "structural input cancels save without waiting" structural_input_cancels_save_without_waiting;
  case "caret and hydration keep the save deadline" caret_and_hydration_keep_the_save_deadline;
  case "late text resolution after navigation does not arm save" late_text_resolution_after_navigation_does_not_arm_save;
]
