module Ds = Datascript
module Read = Graph_read
module Ops = Pending_ops
module Json = Yojson.Basic

let configuration_key = "logseq.kv/apple-reminders"
let link_key = Task_reminders.apple_link_key
let read db key = Read.string_value (Task_reminders.kv db key)

let configuration db =
  match read db configuration_key with Some "" -> None | value -> value

let write db key value =
  let expected = Option.map (fun value -> Ops.String_value value) (read db key) in
  let value = Some (Ops.String_value (Option.value ~default:"" value)) in
  Ops.Set_key_value {key; expected = Some expected; value}

let owner = function
  | None -> None
  | Some text ->
    try match Json.Util.member "device" (Json.from_string text) with
      | `String device -> Some device | _ -> None
    with Yojson.Json_error _ | Json.Util.Type_error _ -> None

let json_string = function None -> `Null | Some value -> `String value
let json_int = function None -> `Null | Some value -> `Int value

let date_day db eid attr =
  match Task_reminders.temporal db eid attr with
  | Some (Task_reminders.Date day) -> Some day
  | _ -> None

let date_only db attr =
  match Ds.entid db "db/ident" (Ds.Keyword attr) with
  | Some property -> Read.value db property "logseq.property/type" = Some (Ds.Keyword "date")
  | None -> false

let priority_attr = "logseq.property/priority"

let priority_ident name = priority_attr ^ "." ^ name

let priorities = ["urgent"; "high"; "medium"; "low"]

let priority db eid =
  let ident = Task_recurrence.referenced_ident db eid priority_attr in
  List.find_opt (fun name -> ident = Some (priority_ident name)) priorities

let custom_priority db eid =
  Read.value db eid priority_attr <> None && priority db eid = None
  && Task_recurrence.referenced_ident db eid priority_attr <> Some "logseq.property/empty-placeholder"

let live db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | Some eid when not (Read.recycled db eid)
      && Read.value db eid "logseq.property/deleted-at" = None -> Some eid
  | _ -> None

let plain title =
  Ref_text.references title = []
  && not (String_kit.includes ~sub:"((" title)
  && List.for_all (function Markup.Markup_text _ -> true | _ -> false) (Markup.parse [] [] title)

let literal title =
  if plain title then title
  else
    let buffer = Buffer.create (String.length title) in
    String.iter (fun character ->
      if String.contains {|\`*_{}[]()#+-.!|>~=|} character then Buffer.add_char buffer '\\';
      Buffer.add_char buffer character) title;
    Buffer.contents buffer

let snapshot_task db uuid =
  match live db uuid with
  | Some eid when Task_reminders.is_task db eid ->
    let raw_title = Option.value ~default:"" (Read.string_value (Read.value db eid "block/title")) in
    let protected = not (plain raw_title)
      || Option.is_some (Read.display_type_for_eid db eid)
      || Read.value db eid "logseq.property/heading" <> None in
    let title = match Json.Util.member "displayTitle" (Node_presentation.preview db eid) with
      | `String title -> title | _ -> raw_title in
    let status = Task_reminders.task_status db eid in
    `Assoc [
      "rawTitle", `String raw_title;
      "title", `String title;
      "protectedTitle", `Bool protected;
      "deadline", json_int (Task_recurrence.date db eid Task_recurrence.deadline);
      "deadlineDay", json_int (date_day db eid Task_recurrence.deadline);
      "dateOnly", `Bool (date_only db Task_recurrence.deadline);
      "scheduled", json_int (Task_recurrence.date db eid Task_recurrence.scheduled);
      "scheduledDay", json_int (date_day db eid Task_recurrence.scheduled);
      "scheduledDateOnly", `Bool (date_only db Task_recurrence.scheduled);
      "priority", json_string (priority db eid);
      "customPriority", `Bool (custom_priority db eid);
      "completed", `Bool (status = Some Task_recurrence.done_ident);
      "canceled", `Bool (status = Some Task_recurrence.canceled_ident);
      "recurring", `Bool (Task_reminders.repeat_metadata_present db eid);
      "editedAt", json_int (Read.int_value (Read.value db eid "block/updated-at"));
    ]
  | _ -> `Null

let links db =
  let prefix = link_key "" in
  Ds.Db.datoms db Ds.Aevt ~a:"kv/value" ()
  |> Seq.filter_map (fun (datom : Ds.datom) ->
      match Read.value db datom.e "db/ident", datom.v with
      | Some (Ds.Keyword key), Ds.String link when String.starts_with ~prefix key && link <> "" ->
        let n = String.length prefix in
        Some (String.sub key n (String.length key - n), link)
      | _ -> None)
  |> List.of_seq

let snapshot ~graph ~device ~include_disconnected ?uuid db authoritative =
  let projected_configuration = configuration db in
  let configuration = configuration authoritative in
  let linked =
    if configuration <> None && owner configuration <> Some device then []
    else match uuid with
    | Some uuid -> [uuid, read db (link_key uuid)]
    | None when configuration = None && not include_disconnected -> []
    | None -> List.map (fun (uuid, link) -> uuid, Some link) (links db) in
  `Assoc [
    "graphId", `String graph;
    "configuration", json_string configuration;
    "projectedConfiguration", json_string projected_configuration;
    "deadlineDateOnly", `Bool (date_only db Task_recurrence.deadline);
    "scheduledDateOnly", `Bool (date_only db Task_recurrence.scheduled);
    "links", `List (List.map (fun (uuid, link) ->
      `Assoc ["uuid", `String uuid; "link", json_string link;
         "task", snapshot_task db uuid;
         "deleted", `Bool (live db uuid = None && live authoritative uuid = None);
         "confirmedLink", json_string (read authoritative (link_key uuid))]) linked);
  ]

let task_edits db ~uuid ~now ~new_uuid ~current changes =
  let eid = Option.get (live db uuid) in
  (* An imported reminder starts as a plain block until its first status edit. *)
  let current = match current with `Null -> `Assoc [] | task -> task in
  let member = Json.Util.member in
  let title = match List.assoc_opt "title" changes with
    | None -> []
    | Some (`String title) when member "protectedTitle" current = `Bool false ->
      let expected_title = Json.Util.to_string (member "rawTitle" current) in
      [Ops.Save_title {uuid; expected_title; title = literal title}]
    | _ -> invalid_arg "The Logseq title is protected" in
  let completion = match List.assoc_opt "completed" changes with
    | None -> []
    | Some _ when member "canceled" current = `Bool true -> invalid_arg "The Logseq task is canceled"
    | Some (`Bool completed) ->
      let expected = Task_recurrence.stored_property db eid Task_recurrence.status_attr in
      let value = Some (Ops.Ref_ident (if completed then Task_recurrence.done_ident else Task_recurrence.todo_ident)) in
      [Task_recurrence.status_edit ~db ~now ~uuid ~expected ~value
         (Ops.Set_properties {uuid; updated_at = Some now;
           changes = [{attr = Task_recurrence.status_attr; expected; value}]})]
    | _ -> invalid_arg "Invalid Apple completion" in
  let prepared_days = ref [] in
  let date_edit name attr = match List.assoc_opt name changes with
    | None -> []
    | Some value ->
      let expected = Task_recurrence.stored_property db eid attr in
      let invalid_date () = invalid_arg ("Invalid Apple " ^ name) in
      let prepare, value, calendar_date = match value with
        | `Null -> [], None, None
        | `Assoc fields ->
          let day = List.assoc_opt "day" fields in
          let timestamp = List.assoc_opt "timestamp" fields in
          if date_only db attr then
            (match day with
            | Some (`Int day) when Journal.valid_day day ->
              let page, prepare = match Read.journal_page_uuid db day with
                | Some page -> page, []
                | None ->
                  let page = Journal.page_uuid day in
                  if List.mem day !prepared_days then page, []
                  else begin
                    prepared_days := day :: !prepared_days;
                    page, [Ops.Create_journal {page_uuid = page; block_uuid = new_uuid (); block_title = "";
                      title = Journal.title db day; journal_day = day; created_at = now}]
                  end in
              prepare, Some (Ops.Ref_uuid page), None
            | _ -> invalid_date ())
          else
            (match timestamp with
            | Some (`Int value) when Task_recurrence.valid_date value ->
              let calendar_date = match List.assoc_opt "dateOnly" fields, day with
                | Some (`Bool true), Some (`Int day) when Journal.valid_day day -> Some (value, day)
                | Some (`Bool true), _ -> invalid_date ()
                | _ -> None in
              [], Some (Ops.Int_value value), calendar_date
            | _ -> invalid_date ())
        | _ -> invalid_date () in
      prepare @ [Ops.Set_properties {uuid; updated_at = Some now; changes = [{attr; expected; value}]}]
      @ Option.to_list (Task_recurrence.calendar_day_edit db uuid attr calendar_date) in
  let priority = match List.assoc_opt "priority" changes with
    | None -> []
    | Some _ when custom_priority db eid -> invalid_arg "Logseq has a custom priority"
    | Some input ->
      let value = match input with
        | `Null -> None
        | `String name when List.mem name priorities
            && Ds.entid db "db/ident" (Ds.Keyword (priority_ident name)) <> None ->
          Some (Ops.Ref_ident (priority_ident name))
        | _ -> invalid_arg "Invalid Apple priority" in
      let expected = Task_recurrence.stored_property db eid priority_attr in
      if expected = value then [] else
        [Ops.Set_properties {uuid; updated_at = Some now; changes = [{attr = priority_attr; expected; value}]}] in
  title @ completion @ List.concat_map (fun (name, attr) -> date_edit name attr) Task_recurrence.fields @ priority
