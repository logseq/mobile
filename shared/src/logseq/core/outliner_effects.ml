module State = Outliner_state
module Model = Cache_model
module Ops = Pending_ops
module Order = Fractional_order

type outliner_platform_command =
  | Platform_haptic of State.outliner_haptic
  | Focus_block of string
  | Confirm_delete of string list
  | Set_clipboard_blocks of string
  | Set_clipboard_images of string * (string * string * bool) list
  | Set_clipboard_text of string
  | Set_clipboard_references of string list
  | Set_clipboard_urls of string list
  | Platform_pick_attachment of string
  | Platform_take_photo of string
  | Platform_record_audio of string

type outliner_effects =
  { operations : Ops.pending_operation list
  ; platform : outliner_platform_command list
  }

let result operations platform = { operations; platform }

let find_block context uuid = State.find_block context uuid

let sorted_siblings (context : State.outliner_context) parent =
  List.sort
    (fun (left : Model.block) (right : Model.block) ->
      match (left.order, right.order) with
      | Some a, Some b ->
        if a <> b then compare a b else compare left.uuid right.uuid
      | Some _, None -> -1
      | None, Some _ -> 1
      | _ -> compare left.uuid right.uuid)
    (List.filter
       (fun (block : Model.block) -> block.parent_id = parent)
       context.blocks)

let next_order context (block : Model.block) =
  let siblings = sorted_siblings context block.parent_id in
  match State.index_of_uuid block.uuid siblings with
  | Some index ->
    let rec find rest =
      match rest with
      | [] -> None
      | (candidate : Model.block) :: remaining ->
        (match (block.order, candidate.order) with
         | Some lower, Some upper ->
           if compare upper lower > 0 then Some upper else find remaining
         | _ -> find remaining)
    in
    let rec drop n xs =
      if n <= 0 then xs
      else match xs with [] -> [] | _ :: rest -> drop (n - 1) rest
    in
    find (drop (index + 1) siblings)
  | None -> None

let operation base_t fresh_uuid intent =
  {
    Ops.operation_id = fresh_uuid ();
    base_t;
    state = Ops.Queued;
    intent;
  }

let status_reference (status : Model.status) =
  match status.ident with
  | Some ident -> Ops.Ref_ident ident
  | None -> Ops.Ref_uuid status.uuid

let stored_status_value db uuid =
  Option.map (fun value ->
    match Datascript_value.ref_eid db "logseq.property/status" value with
    | Some eid ->
      (match Graph_read.value db eid "db/ident" with
       | Some (Datascript.Keyword ident) -> Ops.Ref_ident ident
       | _ -> Ops.Ref_uuid (Option.get (Graph_read.uuid_for_eid db eid)))
    | None -> invalid_arg "Invalid task status reference")
    (Pending_projection.one_value db (Pending_projection.lookup uuid) "logseq.property/status")

let expected_status (context : State.outliner_context) (block : Model.block) =
  match context.db with
  | Some db when Datascript.entid db "block/uuid" (Datascript.Uuid block.uuid) <> None ->
    stored_status_value db block.uuid
  | _ -> Option.map status_reference block.status

let next_status_value (block : Model.block) =
  match block.status with
  | Some { Model.ident = Some "logseq.property/status.todo"; _ } ->
    Some (Ops.Ref_ident "logseq.property/status.doing")
  | Some { Model.ident = Some "logseq.property/status.doing"; _ } ->
    Some (Ops.Ref_ident "logseq.property/status.done")
  | Some { Model.ident = Some "logseq.property/status.done"; _ } -> None
  | _ -> Some (Ops.Ref_ident "logseq.property/status.todo")

let task_status_edit (context : State.outliner_context) ~now ~uuid ~expected ~value =
  Task_recurrence.status_edit ?db:context.db ~now ~uuid ~expected ~value
    (Ops.task_status_edit ~now ~uuid ~expected ~value)

let append_result left right =
  result (left.operations @ right.operations) (left.platform @ right.platform)

let command base_t now fresh_uuid context cmd =
  let ( let* ) = Result.bind in
  match cmd with
  | State.Editor_error message -> Error message
  | State.Execute_editor operation_ ->
    (match context.State.db with
     | None -> Error "Open a graph before using this command"
     | Some db ->
       let* intents = Editor_command_effects.plan db ~now:(now ()) ~fresh_uuid operation_ in
       Ok (result (List.map (operation base_t fresh_uuid) intents) []))
  | State.Haptic haptic -> Ok (result [] [ Platform_haptic haptic ])
  | State.Commit_title value ->
    Ok (result [ operation base_t fresh_uuid (Ops.Save_title value) ] [])
  | State.Set_numbered (uuid, enabled) ->
    (match context.db with
     | None -> Ok (result [] [])
     | Some db ->
       let changes = Pending_projection.list_type_writer db ~now:(now ()) ~fresh_uuid ~uuid
         (if enabled then Some "number" else None) in
       Ok (result (if changes = [] then [] else [operation base_t fresh_uuid (Ops.Atomic changes)]) []))
  | State.Split_at value ->
    (match find_block context value.State.split_uuid with
     | Some block ->
       let parent_uuid = Option.value ~default:block.page_id block.parent_id in
       let lower, upper, parent_uuid = match value.split_placement with
         | State.Inside -> None, (match sorted_siblings context (Some block.uuid) with
             | first :: _ -> first.order | [] -> None), block.uuid
         | State.Before ->
           let rec previous order = function
             | [] -> order | (sibling : Cache_model.block) :: _ when sibling.uuid = block.uuid -> order
             | sibling :: rest -> previous sibling.order rest in
           previous None (sorted_siblings context (Some parent_uuid)), block.order, parent_uuid
         | State.After -> block.order, next_order context block, parent_uuid in
       let* new_order = Order.between lower upper in
       let operation_id = fresh_uuid () in
       let new_uuid = fresh_uuid () in
       let intents = match value.split_placement with
         | State.After -> [Ops.Split_block {
             uuid = value.split_uuid; expected_title = value.split_expected_title;
             before = String_kit.trim value.before; after = value.after; new_uuid; new_order; created_at = now ()}]
         | State.Inside | State.Before ->
           let title, inserted = if value.split_placement = State.Before then value.after, value.before
             else value.before, value.after in
           [Ops.Save_title {uuid = block.uuid; expected_title = value.split_expected_title; title = String_kit.trim title};
             Ops.Insert_block {uuid = new_uuid; title = inserted; page_uuid = block.page_id;
               parent_uuid; order = new_order; created_at = now ()}]
       in
       let list_changes = match context.db with
         | None -> []
         | Some db ->
           let list_type uuid =
             Option.bind (Datascript.entid db "block/uuid" (Datascript.Uuid uuid)) (Graph_read.list_type db) in
           let inherited =
             if value.start_numbered then Some "number"
             else match value.split_placement with
               | State.Inside ->
                 Option.bind (List.nth_opt (sorted_siblings context (Some block.uuid)) 0)
                   (fun (child : Cache_model.block) -> list_type child.uuid)
               | State.Before | State.After -> list_type block.uuid in
           let writer = Pending_projection.list_type_writer db ~now:(now ()) ~fresh_uuid in
           let set uuid = writer ~uuid (Some "number") in
           let source_changes = if value.start_numbered then set block.uuid else [] in
           source_changes @ (if inherited = Some "number" then set new_uuid else []) in
       let intent = match intents @ list_changes with [only] -> only | all -> Ops.Atomic all in
       Ok
         (result
            [
              {
                Ops.operation_id;
                base_t;
                state = Ops.Queued;
                intent;
              };
            ]
            [ Focus_block new_uuid ])
     | None -> Error "split source no longer exists")
  | State.Merge_into_previous value ->
    Ok
      (result
         [
           operation base_t fresh_uuid
             (Ops.Merge_backward
                {
                  uuid = value.State.merge_uuid;
                  expected_title = value.merge_expected_title;
                  title = value.merge_title;
                  previous_uuid = value.previous_uuid;
                  expected_previous_title = value.expected_previous_title;
                  merged_title = None;
                });
         ]
         [ Focus_block value.previous_uuid ])
  | State.Reparent_blocks moves ->
    if moves = [] then Error "move batch must not be empty"
    else
      Ok (result [ operation base_t fresh_uuid (Ops.Move_blocks { moves }) ] [])
  | State.Request_delete_confirmation uuids ->
    Ok (result [] [ Confirm_delete uuids ])
  | State.Remove_blocks uuids ->
    Ok
      (result
         (if uuids = [] then []
          else
            [
              operation base_t fresh_uuid (Ops.Delete_blocks { uuids });
            ])
         [])
  | State.Cycle_task_status uuid ->
    (match find_block context uuid with
     | Some block ->
       let block = match context.db with
         | Some db ->
           (match Datascript.entid db "block/uuid" (Datascript.Uuid uuid) with
            | Some eid -> {block with Model.status = Graph_read.status_for_eid (fun text -> Ok text) db eid}
            | None -> block)
         | None -> block in
       Ok
         (result
            [
              operation base_t fresh_uuid
                (task_status_edit context ~now:(now ()) ~uuid
                   ~expected:(expected_status context block) ~value:(next_status_value block));
            ]
            [])
     | None -> Error "task block no longer exists")
  | State.Set_task_status_value value ->
    (match find_block context value.State.status_uuid with
     | Some block ->
       Ok
         (result
            [
              operation base_t fresh_uuid
                (task_status_edit context ~now:(now ()) ~uuid:value.status_uuid
                   ~expected:(expected_status context block) ~value:(Some value.status));
            ]
            [])
     | None -> Error "task block no longer exists")
  | State.Set_task_priority_value value ->
    (match find_block context value.State.priority_uuid with
     | Some block ->
       let change : Ops.property_change = {
         attr = "logseq.property/priority";
         expected = Option.map status_reference block.Model.priority;
         value = value.priority;
       } in
       Ok (result [operation base_t fresh_uuid (Ops.Set_properties {
         uuid = value.priority_uuid; updated_at = Some (now ()); changes = [change];
       })] [])
     | None -> Error "task block no longer exists")
  | State.Create_linked_page title ->
    let title = String_kit.trim title in
    if title = "" then Error "page title must not be empty"
    else
      let uuid = fresh_uuid () in
      Ok
        (result
           [
             operation base_t fresh_uuid
               (Ops.Create_page
                  { uuid; title; created_at = now () });
           ]
           [])
  | State.Assign_tag value ->
    if Option.is_some (find_block context value.State.tag_target_uuid) then
      match
        List.find_opt
          (fun (candidate : State.outliner_candidate) ->
            candidate.value = value.value)
          context.tags
      with
      | Some candidate ->
        Ok
          (result
             [
               operation base_t fresh_uuid
                 (Ops.Add_tag
                    {
                      uuid = value.tag_target_uuid;
                      tag_uuid = candidate.value;
                    });
             ]
             [])
      | None ->
        let title = String_kit.trim value.value in
        if title = "" then Error "tag title must not be empty"
        else
          let tag_uuid = fresh_uuid () in
          let create =
            operation base_t fresh_uuid
              (Ops.Create_tag
                 { uuid = tag_uuid; title; created_at = now () })
          in
          let add =
            operation base_t fresh_uuid
              (Ops.Add_tag
                 { uuid = value.tag_target_uuid; tag_uuid })
          in
          Ok (result [ create; add ] [])
    else Error "tag target block no longer exists"
  | State.Assign_reference_tag (reference, value, editing) ->
    let name = reference.name in
    (match context.State.db with
     | None -> Error "Open a graph before tagging a reference"
     | Some db ->
       let target, created =
         let existing = if Ref_text.is_uuid name then
             Option.map (fun _ -> name) (Datascript.entid db "block/uuid" (Datascript.Uuid name))
           else match Graph_read.unique_named_uuid false db name with
             (* A lone tag can normally be linked by name. In [[name]]#name
                the selected tag and the page receiving it must be distinct. *)
             | Some uuid when uuid = value -> None
             | target -> target in
         match existing with
         | Some uuid -> uuid, []
         | None when Ref_text.is_uuid name -> "", []
         | None -> let uuid = fresh_uuid () in uuid, [Ops.Create_page {uuid; title = name; created_at = now ()}] in
       if target = "" then Error "The referenced node no longer exists" else
       let selected = List.find_opt (fun (tag : State.outliner_candidate) -> tag.value = value) context.tags in
       let tag, created = match selected with
         | Some tag -> tag.value, created
         | None -> let uuid = fresh_uuid () in uuid,
             created @ [Ops.Create_tag {uuid; title = String.trim value; created_at = now ()}] in
       let assign = operation base_t fresh_uuid (Ops.Atomic (created @ [Ops.Add_tag {uuid = target; tag_uuid = tag}])) in
       (* Autosave may already have linked the draft to the lone tag. Bind
          only the reference the user just tagged, leaving other links intact. *)
       let save = match selected with
         | Some tag when Node_title.name name = Node_title.name tag.label ->
           let title = State.replace_range editing.title reference.start_pos reference.end_pos ("[[" ^ target ^ "]]") in
           [operation base_t fresh_uuid (Ops.Save_title {uuid = editing.content_uuid;
              expected_title = editing.expected_title; title})]
         | _ -> [] in
       Ok (result (assign :: save) []))
  | State.Insert_root_block value ->
    let lower =
      match List.rev (sorted_siblings context (Some value.State.page_uuid)) with
      | last :: _ -> last.order
      | [] -> None
    in
    let* position = Order.between lower None in
    let operation_id = fresh_uuid () in
    let uuid = fresh_uuid () in
    let page_uuid = match List.find_opt (fun (block : Cache_model.block) ->
      block.uuid = value.page_uuid) context.State.blocks with
      | Some block -> block.page_id | None -> value.page_uuid in
    let intent =
      Ops.Insert_block
        {
          uuid;
          title = "";
          page_uuid;
          parent_uuid = value.page_uuid;
          order = position;
          created_at = now ();
        }
    in
    Ok
      (result
         [ { Ops.operation_id; base_t; state = Ops.Queued; intent } ]
         [ Focus_block uuid ])
  | State.Pick_attachment uuid ->
    Ok (result [] [ Platform_pick_attachment uuid ])
  | State.Take_photo uuid -> Ok (result [] [ Platform_take_photo uuid ])
  | State.Record_audio uuid -> Ok (result [] [ Platform_record_audio uuid ])
  | State.Copy_blocks uuids ->
    (match context.State.db, context.graph_id with
     | Some db, Some graph -> let* payload = Block_clipboard.copy db ~graph uuids in
       Ok (result [] [Set_clipboard_blocks payload])
     | _ -> Error "Select a graph before copying blocks")
  | State.Copy_images images ->
    (match context.State.db, context.State.graph_id with
     | Some db, Some graph ->
       let uuids = List.map fst images in
       let has_children uuid =
         Option.exists (fun eid -> Pending_projection.children db eid <> [])
           (Datascript.entid db "block/uuid" (Datascript.Uuid uuid)) in
       if List.exists has_children uuids then
         let* payload = Block_clipboard.copy db ~graph uuids in
         Ok (result [] [Set_clipboard_blocks payload])
       else
         let images = List.map (fun (uuid, kind) ->
           let numbered = Option.bind (Datascript.entid db "block/uuid" (Datascript.Uuid uuid))
             (Graph_read.list_type db) = Some "number" in
           (uuid, kind, numbered)) images in
         Ok (result [] [Set_clipboard_images (graph, images)])
     | _ -> Error "Select a graph before copying images")
  | State.Paste_blocks content ->
    (match context.State.db, context.graph_id with
     | Some db, Some graph ->
       let* pasted = Block_clipboard.paste db ~graph ~now:(now ()) ~fresh_uuid content in
       Ok (result [operation base_t fresh_uuid pasted.intent]
         (Option.fold ~none:[] ~some:(fun uuid -> [Focus_block uuid]) pasted.focus))
     | _ -> Error "Select a graph before pasting blocks")
  | State.Copy_text text -> Ok (result [] [ Set_clipboard_text text ])
  | State.Copy_references uuids ->
    Ok (result [] [ Set_clipboard_references uuids ])
  | State.Copy_urls uuids ->
    let encode value =
      let buffer = Buffer.create (String.length value) in
      String.iter (fun c -> match c with
        | 'a'..'z' | 'A'..'Z' | '0'..'9' | '-' | '_' | '.' | '~' -> Buffer.add_char buffer c
        | _ -> Buffer.add_string buffer (Printf.sprintf "%%%02X" (Char.code c))) value;
      Buffer.contents buffer in
    (match context.State.graph_id with
     | Some graph -> Ok (result [] [Set_clipboard_text (String.concat "\n" (List.map (fun uuid ->
         "logseq://graph/" ^ encode graph ^ "?block-id=" ^ encode uuid) uuids))])
     | None -> Ok (result [] [Set_clipboard_urls uuids]))

let interpret base_t now fresh_uuid context commands =
  let ( let* ) = Result.bind in
  let rec loop operations platform = function
    | [] -> Ok (result (List.rev operations) (List.rev platform))
    | cmd :: rest ->
      let* command_context = match cmd, context.State.db, operations with
        | State.Copy_blocks _, Some db, _ :: _ ->
          let intents = List.rev_map (fun (operation : Ops.pending_operation) -> operation.intent) operations in
          let* tx = Pending_projection.compile db (Ops.Atomic intents) in
          Ok {context with State.db = Some (Datascript.db_with tx db)}
        | _ -> Ok context in
      let* next = command base_t now fresh_uuid command_context cmd in
      loop (List.rev_append next.operations operations)
        (List.rev_append next.platform platform) rest
  in
  loop [] [] commands
