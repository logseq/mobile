module Ds = Datascript
module Read = Graph_read
module Ops = Pending_ops
module Ids = Set.Make (Int)

let reminder_key uuid = "logseq.kv/task-reminder." ^ uuid
let apple_link_key uuid = "logseq.kv/apple-reminder." ^ uuid

let kv db key =
  Option.bind (Ds.entid db "db/ident" (Ds.Keyword key))
    (fun eid -> Read.value db eid "kv/value")

let set_reminder uuid value =
  (* A synced key/value entity must retain both its ident and value. *)
  let value = Some (Option.value ~default:(Ops.String_value "") value) in
  Ops.Set_key_value {key = reminder_key uuid; value; expected = None}

let occurrence ?scheduled db eid =
  if Read.value db eid (Task_recurrence.repeat_attr "repeated?") <> Some (Ds.Bool true) then []
  else List.map (fun (_, attr) ->
    let time = match scheduled with
      | Some time when attr = Task_recurrence.scheduled -> Some time
      | _ -> Task_recurrence.date db eid attr in
    match time with
    | Some time -> Ds.Int64 (Int64.of_int time)
    | None -> Ds.Nil) Task_recurrence.fields

let manual_time db eid uuid =
  match kv db (reminder_key uuid) with
  | Some (Ds.Vector (Ds.Bool true :: dates)) when dates = occurrence db eid ->
    Task_recurrence.date db eid Task_recurrence.scheduled
  (* Existing manual reminders retained their own time. Keep honoring them until edited. *)
  | Some (Ds.Vector (Ds.Int64 time :: dates)) when dates = occurrence db eid -> Some (Int64.to_int time)
  | _ -> None

let manual_time_for_uuid db uuid =
  Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (fun eid -> manual_time db eid uuid)

let apple_state db uuid =
  match Read.string_value (kv db (apple_link_key uuid)) with
  | None -> `Unlinked
  | Some "" -> `Removed
  | Some identifier ->
    let state = try Yojson.Basic.Util.member "state" (Yojson.Basic.from_string identifier)
      with Yojson.Json_error _ | Yojson.Basic.Util.Type_error _ -> `Null in
    match state with
    | `String "detached" -> `Unlinked
    | `String "removed" -> `Removed
    | _ -> `Linked identifier

let task_status db eid = Task_recurrence.referenced_ident db eid Task_recurrence.status_attr

let is_task db eid =
  match task_status db eid with
  | Some ident when String.starts_with ~prefix:"logseq.property/status." ident -> true
  | _ -> Read.ref_eids db eid Task_recurrence.status_attr <> []
      || Read.entity_is_instance_of db eid "logseq.class/Task"

let open_task db eid =
  is_task db eid && not (Read.recycled db eid)
  && Read.value db eid "logseq.property/deleted-at" = None &&
  match task_status db eid with
  | Some status when status = Task_recurrence.done_ident || status = Task_recurrence.canceled_ident -> false
  | _ -> true

let page_id db eid =
  match Read.ref_eids db eid "block/page" with
  | page :: _ -> Read.uuid_for_eid db page
  | [] -> Read.uuid_for_eid db eid

type temporal = Date of int | Datetime of int64

let value db id attr = Read.value db id attr
let ident db id = match value db id "db/ident" with Some (Ds.Keyword name) -> name | _ -> ""
let ref_id db attr = function
  | Some (Ds.Ref_to reference) -> Option.map (fun entity -> entity.Ds.id) (Ds.entity db reference)
  | raw -> Datascript_value.optional_ref_eid db attr raw

(* Keep the same precedence as Result_view.content for typed property values:
   wrapper entities store text in block/title and non-text scalars in value. *)
let content db attr raw =
  match ref_id db attr (Some raw) with
  | None -> Some raw
  | Some eid ->
    (match value db eid "block/title" with
     | None | Some Ds.Nil -> value db eid "logseq.property/value"
     | Some wrapped -> Some wrapped)

let repeat_metadata_present db id =
  let metadata = Ds.Db.datoms db Ds.Eavt ~e:id ()
    |> Seq.filter (fun (d : Ds.datom) -> String.starts_with ~prefix:"logseq.property.repeat/" d.a)
    |> List.of_seq in
  let repeated_value = List.find_map (fun (d : Ds.datom) ->
    if d.a = "logseq.property.repeat/repeated?" then Some d.v else None) metadata in
  match repeated_value with
  | Some (Ds.Bool true) -> true
  | Some (Ds.Bool false) -> List.exists (fun (d : Ds.datom) ->
      not (List.mem d.a ["logseq.property.repeat/repeated?";
        "logseq.property.repeat/recur-frequency"; "logseq.property.repeat/recur-unit";
        "logseq.property.repeat/repeat-type"; "logseq.property.repeat/temporal-property";
        "logseq.property.repeat/checked-property"])) metadata
  | _ -> metadata <> []

let empty_placeholder db attr raw =
  Option.fold ~none:false ~some:(fun eid -> ident db eid = "logseq.property/empty-placeholder")
    (ref_id db attr raw)

let temporal db id attr =
  match value db id attr with
  | None -> None
  | Some raw ->
    let typ = Option.bind (Ds.entid db "db/ident" (Ds.Keyword attr))
      (fun property -> match value db property "logseq.property/type" with
        | Some (Ds.Keyword typ) -> Some typ | _ -> None) in
    (match typ with
     | Some "date" ->
       Option.bind (ref_id db attr (Some raw)) (fun eid ->
         let day = match value db eid "block/journal-day" with Some day -> Some day | None -> value db eid "logseq.property/value" in
         match day with
         | Some (Ds.Int64 day) when Journal.valid_day (Int64.to_int day) -> Some (Date (Int64.to_int day))
         | Some (Ds.Instant day) when Journal.valid_day (Int64.to_int day) -> Some (Date (Int64.to_int day))
         | _ -> None)
     | Some "datetime" ->
       let unwrapped = match ref_id db attr (Some raw) with
         | Some eid when ident db eid = "logseq.property/empty-placeholder" -> None
         | _ -> content db attr raw in
       (match unwrapped with
        | None -> None
        | Some (Ds.Int64 timestamp | Ds.Instant timestamp) ->
          let day = Option.bind (Read.uuid_for_eid db id) (fun uuid ->
            Task_recurrence.calendar_day db uuid attr (Some (Int64.to_int timestamp))) in
          Some (match day with Some day -> Date day | None -> Datetime timestamp)
        | Some (Ds.Float timestamp) when Float.is_finite timestamp && abs_float timestamp <= 8.64e15 -> Some (Datetime (Int64.of_float timestamp))
        | _ -> None)
     | _ -> None)

let scheduled_or_deadline db id =
  let scheduled = value db id Task_recurrence.scheduled in
  let attr = match scheduled with
    | Some _ when not (empty_placeholder db Task_recurrence.scheduled scheduled) -> Task_recurrence.scheduled
    | _ -> Task_recurrence.deadline in
  temporal db id attr

let temporal_json = function
  | Date day -> `Assoc ["kind", `String "date"; "day", `Int day]
  | Datetime timestamp -> `Assoc ["kind", `String "datetime"; "timestampMs", `Int (Int64.to_int timestamp)]

let reminders db =
  let eids attr =
    Ds.Db.datoms db Ds.Aevt ~a:attr () |> Seq.map (fun (datom : Ds.datom) -> datom.e) in
  let manual_eids =
    Ds.Db.datoms db Ds.Aevt ~a:"kv/value" ()
    |> Seq.filter_map (fun (datom : Ds.datom) ->
      match Read.value db datom.e "db/ident", datom.v with
      | Some (Ds.Keyword key), Ds.Vector _ when String.starts_with ~prefix:(reminder_key "") key ->
        let n = String.length (reminder_key "") in
        Ds.entid db "block/uuid" (Ds.Uuid (String.sub key n (String.length key - n)))
      | _ -> None) in
  let candidates = Ids.of_seq (Seq.concat (List.to_seq [
    eids Task_recurrence.scheduled; eids Task_recurrence.deadline; manual_eids])) in
  let reminder eid =
    let ( let* ) = Option.bind in
    let* uuid = Read.uuid_for_eid db eid in
    let* page = page_id db eid in
    if not (open_task db eid) then None
    else
      let state = apple_state db uuid in
      let item temporal manual =
        let decode title = Ok title in
        let title = Read.entity_title decode db eid
          |> Option.map (fun title -> String.trim (Read.display_title decode db title)) in
        `Assoc ["uuid", `String uuid; "pageId", `String page; "manual", `Bool manual;
          "title", Option.fold ~none:`Null ~some:(fun title -> `String title) title;
          "temporal", temporal_json temporal] in
      match state, manual_time db eid uuid with
      | `Linked _, _ -> None
      | _, Some time when Task_recurrence.valid_date time -> Some (item (Datetime (Int64.of_int time)) true)
      | `Unlinked, _ when not (repeat_metadata_present db eid) ->
        Option.map (fun temporal -> item temporal false) (scheduled_or_deadline db eid)
      | _ -> None in
  List.filter_map reminder (Ids.elements candidates)

let reminder_details db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | None -> []
  | Some eid ->
    let json_int = Option.fold ~none:`Null ~some:(fun value -> `Int value) in
    let manual = manual_time db eid uuid in
    let scheduled = Task_recurrence.date db eid Task_recurrence.scheduled in
    let automatic = match scheduled_or_deadline db eid with
      | Some _ as time when open_task db eid && apple_state db uuid = `Unlinked
                           && not (repeat_metadata_present db eid) -> time
      | _ -> None in
    let fields = ["reminder", json_int manual; "scheduled", json_int scheduled;
      "automatic", Option.fold ~none:`Null ~some:temporal_json automatic] in
    List.filter (fun (_, value) -> value <> `Null) fields

let set_manual db ~uuid ~now time =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid), apple_state db uuid with
  | Some eid, (`Unlinked | `Removed) when open_task db eid ->
    (match time with
     | None -> Ok (set_reminder uuid None)
     | Some time when time > now && Task_recurrence.valid_date time ->
       let dates = List.map (function Ds.Int64 value -> Ops.Int_value (Int64.to_int value)
         | _ -> Ops.Nil_value) (occurrence ~scheduled:time db eid) in
       let reminder = set_reminder uuid (Some (Ops.Vector_value (Ops.Bool_value true :: dates))) in
       let attr = Task_recurrence.scheduled in
       let current = Task_recurrence.date db eid attr in
       let metadata = Option.to_list (Task_recurrence.calendar_day_edit db uuid attr None) in
       if current = Some time && metadata = [] then Ok reminder
       else
         let expected = Task_recurrence.stored_property db eid attr in
         let changes = [{Ops.attr; expected; value = Some (Ops.Int_value time)}] in
         let scheduled = Ops.Set_properties {uuid; updated_at = Some now; changes} in
         Ok (Ops.Atomic (scheduled :: reminder :: metadata))
     | Some _ -> Error "Choose a future date and time")
  | _, `Linked _ -> Error "This task is reminded by Apple"
  | _ -> Error "The task is no longer available"
