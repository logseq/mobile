module Ds = Datascript
module Read = Graph_read
module Json = Yojson.Basic
module Uuids = Set.Make (String)
module Task_rows = Map.Make (String)

let scheduled = Task_recurrence.scheduled
let deadline = Task_recurrence.deadline
let fields = Task_recurrence.fields
let member = Json.Util.member
let json_int = function Some value -> `Int value | None -> `Null
let identity value = Ok value
let week_days = 7
let max_upcoming_days = 31

type lookback = OneWeek | OneMonth | ThreeMonths | OneYear

let lookback_to_string = function
  | OneWeek -> "week"
  | OneMonth -> "month"
  | ThreeMonths -> "three-months"
  | OneYear -> "year"

let lookback_of_string = function
  | "month" -> OneMonth
  | "three-months" -> ThreeMonths
  | "year" -> OneYear
  | _ -> OneWeek

let task_group_key section page = "task-page:" ^ section ^ ":" ^ page

let task_group_is_collapsed ~section ~disclosed_groups page =
  List.mem (task_group_key section page) disclosed_groups <> (section = "all")

let task_field key = function
  | `Assoc fields -> Option.value ~default:`Null (List.assoc_opt key fields)
  | _ -> `Null

let visible_in_tasks ~section ~show_completed ~show_past task =
  if section = "all" then true else
    let status = task_field "ident" (task_field "status" (task_field "block" task)) in
    (show_completed || status <> `String Task_recurrence.done_ident)
    && (section = "upcoming" || show_past || task_field "past" task <> `Bool true)

let task_is_visible agenda ~section ~disclosed_groups ~group_by_page ~show_completed ~show_past uuid =
  match task_field section agenda with
  | `List tasks ->
    List.exists (fun task ->
      task_field "uuid" task = `String uuid
      && visible_in_tasks ~section ~show_completed ~show_past task
      && (not group_by_page ||
        match task_field "pageId" (task_field "block" task) with
        | `String page -> not (task_group_is_collapsed ~section ~disclosed_groups page)
        | _ -> true)) tasks
  | _ -> false

let configuration db =
  let read_config datom =
    if datom.Ds.v <> Ds.String "logseq/config.edn" then None
    else Read.string_value (Read.value db datom.e "file/content") in
  let config = Ds.Db.datoms db Ds.Aevt ~a:"file/path" () |> Seq.find_map read_config in
  match Option.map (fun text -> try Dev_query.Edn_util.read_string text with _ -> Ds.Map []) config with
  | Some (Ds.Map entries) ->
    let setting key = List.assoc_opt (Ds.Keyword key) entries in
    let days = match setting "scheduled/future-days" with
      | Some (Ds.Int64 days) when days >= 0L -> Int64.to_int (min (Int64.of_int max_upcoming_days) days)
      | _ -> max_upcoming_days in
    setting "feature/disable-scheduled-and-deadline-query?" = Some (Ds.Bool true), days
  | _ -> false, max_upcoming_days

let valid_date = Task_recurrence.valid_date
let date = Task_recurrence.date

let status_attr = "logseq.property/status"
let doing_ident = "logseq.property/status.doing"

let rows ?actor ?on_comment_reference ?eids ~lookback ~include_all db today lookahead =
  let offset_day days =
    Option.value ~default:today (Dev_query.Date_time_util.journal_day_plus today days) in
  let first_upcoming = offset_day 1 in
  let module Date = Dev_query.Date_time_util in
  let midnight = Date.journal_day_to_local_ms today in
  let calendar_start period count =
    Cache_model.journal_day_for_ms
      (Int64.to_int Date.(plus Days 1 (minus period count midnight))) in
  let first_today = match lookback with
    | OneWeek -> offset_day (1 - week_days)
    | OneMonth -> calendar_start Date.Months 1
    | ThreeMonths -> calendar_start Date.Months 3
    | OneYear -> calendar_start Date.Years 1 in
  let last_upcoming = Cache_model.journal_day_for_ms (Int64.to_int (Date.plus Months 1 midnight)) in
  let upcoming_end = Option.map (fun days -> min last_upcoming (offset_day days)) lookahead in
  let last_activity eid =
    let activity attr = match Read.int_value (Read.value db eid attr) with
      | Some timestamp as value when valid_date timestamp -> value
      | _ -> None in
    match activity "block/updated-at" with
    | Some _ as updated -> updated
    | None -> activity "block/created-at" in
  let seen = Hashtbl.create 32 in
  let pages = Hashtbl.create 16 in
  let decorate = Node_presentation.decorate ?actor ?on_comment_reference db in
  let default_status_eid = Read.default_task_status_eid db in
  let default_status = Option.bind default_status_eid (Read.choice_metadata identity db) in
  let page_details page =
    match Hashtbl.find_opt pages page with
    | Some details -> details
    | None ->
      let title = match Read.entity_summary identity db page with
        | Some summary -> summary.title | None -> "" in
      let created = Read.int_value (Read.value db page "block/created-at") in
      let updated = Read.int_value (Read.value db page "block/updated-at") in
      let details = title, created, (if updated = None then created else updated) in
      Hashtbl.add pages page details;
      details in
  let eids_with_ref attr value =
    Datascript_value.datoms_by_ref db Ds.Aevt attr value |> Seq.map (fun datom -> datom.Ds.e) in
  let doing = Ds.entid db "db/ident" (Ds.Keyword doing_ident) in
  let task_classes () =
    Option.fold ~none:[] ~some:(Read.class_descendants db)
      (Ds.entid db "db/ident" (Ds.Keyword "logseq.class/Task")) in
  let all_task_classes = if not include_all then [] else
    let status_classes =
      match Ds.entid db "db/ident" (Ds.Keyword status_attr) with
      | None -> []
      | Some property ->
        eids_with_ref "logseq.property.class/properties" property
        |> Seq.flat_map (fun eid -> List.to_seq (Read.class_descendants db eid))
        |> List.of_seq in
    List.sort_uniq Int.compare (task_classes () @ status_classes) in
  let all_class_set = Hashtbl.create (List.length all_task_classes) in
  List.iter (fun eid -> Hashtbl.add all_class_set eid ()) all_task_classes;
  let has_task_class eid = List.exists (Hashtbl.mem all_class_set) (Read.ref_eids db eid "block/tags") in
  let doing_classes =
    if Option.exists (fun eid -> default_status_eid = Some eid) doing then task_classes () else [] in
  let start = Date.journal_day_to_local_ms first_today in
  let next_after_upcoming = Option.value ~default:last_upcoming (Date.journal_day_plus last_upcoming 1) in
  let stop = Int64.pred (Date.journal_day_to_local_ms next_after_upcoming) in
  let date_in_range (datom : Ds.datom) =
    match datom.v with
    | Ds.Int64 time | Ds.Instant time -> time >= start && time <= stop
    | _ -> false in
  let dated_eids () = List.to_seq fields |> Seq.flat_map (fun (_, attr) ->
      let datoms = if Ds.Schema.schema_attr_is_avet_accessible (Ds.schema db) attr then
          Ds.index_range db attr ~start:(Ds.Int64 start) ~stop:(Ds.Int64 stop) ()
        else Ds.Db.datoms db Ds.Aevt ~a:attr () in
      Seq.filter date_in_range datoms |> Seq.map (fun datom -> datom.Ds.e)) in
  let journal_attr = "block/journal-day" in
  let journal_pages first last =
    let first = Int64.of_int first and last = Int64.of_int last in
    let datoms = if Ds.Schema.schema_attr_is_avet_accessible (Ds.schema db) journal_attr then
        Ds.index_range db journal_attr ~start:(Ds.Int64 first) ~stop:(Ds.Int64 last) ()
      else Ds.Db.datoms db Ds.Aevt ~a:journal_attr () in
    let seen_days = Hashtbl.create week_days in
    datoms |> Seq.filter_map (fun (datom : Ds.datom) ->
      match datom.v with
      | Ds.Int64 day when day >= first && day <= last && not (Hashtbl.mem seen_days day)
          && not (Read.page_is_hidden db datom.e) && Read.uuid_for_eid db datom.e <> None ->
        Hashtbl.add seen_days day ();
        Some datom.e
      | _ -> None) in
  let in_today day = day >= first_today && day <= today in
  let agenda_candidates = match eids with
    | None ->
      let doing_eids = Option.fold ~none:Seq.empty ~some:(eids_with_ref status_attr) doing in
      let doing_class_eids = List.to_seq doing_classes |> Seq.flat_map (eids_with_ref "block/tags") in
      let recent_eids = journal_pages first_today today |> Seq.flat_map (eids_with_ref "block/page") in
      Seq.concat (List.to_seq [dated_eids (); doing_eids; doing_class_eids; recent_eids])
    | Some eids ->
      let canonical_pages = Hashtbl.create (List.length eids) in
      let on_recent_journal page =
        match Read.int_value (Read.value db page journal_attr) with
        | Some day when in_today day ->
          let canonical = match Hashtbl.find_opt canonical_pages day with
            | Some value -> value
            | None ->
              let value = Option.map fst (Seq.uncons (journal_pages day day)) in
              Hashtbl.add canonical_pages day value;
              value in
          canonical = Some page
        | _ -> false in
      List.to_seq eids |> Seq.filter (fun eid ->
        List.exists (fun (_, attr) ->
          Seq.exists date_in_range (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:attr ())) fields
        || Option.exists (Read.has_ref db eid status_attr) doing
        || List.exists (Read.has_ref db eid "block/tags") doing_classes
        || List.exists on_recent_journal (Read.ref_eids db eid "block/page")) in
  let candidates, in_agenda =
    if not include_all then agenda_candidates, (fun _ -> true)
    else
      let agenda_eids = Hashtbl.create 32 in
      Seq.iter (fun eid -> Hashtbl.replace agenda_eids eid ()) agenda_candidates;
      let all_candidates = match eids with
        | Some eids -> List.to_seq eids
        | None ->
          let with_attr attr = Ds.Db.datoms db Ds.Aevt ~a:attr () |> Seq.map (fun datom -> datom.Ds.e) in
          let class_eids = List.to_seq all_task_classes |> Seq.flat_map (eids_with_ref "block/tags") in
          Seq.concat (List.to_seq [with_attr status_attr; with_attr scheduled; with_attr deadline; class_eids]) in
      Seq.append (Hashtbl.to_seq_keys agenda_eids) all_candidates, Hashtbl.mem agenda_eids in
  let order_path eid page =
    let rec collect seen path eid =
      if eid = page || List.mem eid seen then path
      else
        let order = Option.value ~default:"" (Read.string_value (Read.value db eid "block/order")) in
        let path = `String order :: path in
        match Read.ref_eids db eid "block/parent" with
        | parent :: _ -> collect (eid :: seen) path parent
        | [] -> path in
    collect [] [] eid in
  let all_page_visibility = Hashtbl.create 16 in
  let all_page_visible page =
    match Hashtbl.find_opt all_page_visibility page with
    | Some visible -> visible
    | None ->
      let visible = not (Read.page_is_hidden db page) in
      Hashtbl.add all_page_visibility page visible;
      visible in
  let candidates = Seq.filter_map (fun eid ->
    if Hashtbl.mem seen eid then None else (
      Hashtbl.add seen eid ();
      let scheduled_at = date db eid scheduled in
      let deadline_at = date db eid deadline in
      let status = Read.status_for_eid identity db eid in
      let ident = Option.bind status (fun status -> status.Cache_model.ident) in
      let uuid = Read.uuid_for_eid db eid in
      let calendar_day attr timestamp = Option.bind uuid (fun uuid ->
        Task_recurrence.calendar_day db uuid attr timestamp) in
      let scheduled_day = calendar_day scheduled scheduled_at and deadline_day = calendar_day deadline deadline_at in
      let day timestamp calendar = match calendar with
        | Some _ -> calendar | None -> Option.map Cache_model.journal_day_for_ms timestamp in
      let dates = List.filter_map Fun.id [day scheduled_at scheduled_day; day deadline_at deadline_day] in
      let upcoming = Option.exists (fun last -> List.exists (fun day -> day >= first_upcoming && day <= last) dates)
        upcoming_end in
      let due = lookahead <> None && List.exists in_today dates in
      if Read.recycled db eid then None
        else match Read.ref_eids db eid "block/page" with
          | page :: _ ->
            let day = Read.int_value (Read.value db page "block/journal-day") in
            let all_row = include_all && (dates <> [] || status <> None || has_task_class eid)
              && all_page_visible page in
            let visible = ident <> Some "logseq.property/status.canceled" in
            let journal_task = dates = [] && status <> None && Option.exists in_today day in
            let recently_active = dates = [] && ident = Some doing_ident
              && Option.exists (fun date -> in_today (Cache_model.journal_day_for_ms date)) (last_activity eid) in
            let past = (due && not (List.mem today dates)) || (journal_task && day <> Some today) in
            let today_row = in_agenda eid && visible && (due || journal_task || recently_active) in
            let upcoming_row = in_agenda eid && visible && upcoming && ident <> Some "logseq.property/status.done" in
            if not today_row && not upcoming_row && not all_row then None else
            Option.map (fun block ->
              let status = match status with Some _ -> status | None -> default_status in
              let render_block = {block with Cache_model.status} in
              let title, created, updated = page_details page in
              (today_row, upcoming_row, all_row, block.uuid,
                `Assoc (["uuid", `String block.uuid; "block", decorate block.uuid (Rpc_encode.block_json render_block);
                  "page", `String title; "pageJournalDay", json_int day;
                  "pageCreated", json_int created; "pageUpdated", json_int updated;
                  "orderPath", `List (order_path eid page); "past", `Bool past;
                  "repeat", Task_recurrence.recurrence_json db eid;
                  "scheduled", json_int scheduled_at; "deadline", json_int deadline_at] @
                  List.filter_map (fun (name, day) -> Option.map (fun day -> name, `Int day) day)
                    ["scheduledDay", scheduled_day; "deadlineDay", deadline_day])))
              (Read.block ~with_breadcrumbs:false identity db eid)
          | _ -> None)) candidates
    |> List.of_seq
    |> List.sort (fun (_, _, _, left, _) (_, _, _, right, _) -> String.compare left right) in
  let today = List.filter_map (fun (today, _, _, _, row) -> if today then Some row else None) candidates in
  let upcoming = List.filter_map (fun (_, upcoming, _, _, row) -> if upcoming then Some row else None) candidates in
  let all = if include_all then
      `List (List.filter_map (fun (_, _, all, _, row) -> if all then Some row else None) candidates)
    else `Null in
  `List today, `List upcoming, all

type all_request = All_hidden | All_visible of int option

type all_projection = {
  revision : int;
  rows_by_uuid : Json.t Task_rows.t;
  delta : (int * Json.t) option;
}

type cached_projection = {
  day : int;
  timezone : string;
  actor : string option;
  lookback : lookback;
  all : all_projection option;
  db : Ds.db Weak.t;
  result : Json.t;
  comment_references : Uuids.t;
}

type cache = (string * cached_projection) list ref

let create_cache () : cache = ref []
let remove_cached_graph cache graph = cache := List.remove_assoc graph !cache
let clear_cache cache = cache := []

let next_revision = Atomic.make 1
let new_revision () = Atomic.fetch_and_add next_revision 1
let row_uuid row = task_field "uuid" row
let rows_by_uuid = function
  | `List rows -> List.fold_left (fun indexed row -> match row_uuid row with
      | `String uuid -> Task_rows.add uuid row indexed
      | _ -> indexed) Task_rows.empty rows
  | _ -> Task_rows.empty

let replace_rows uuids previous updated =
  match previous, updated with
  | `List previous, `List updated ->
    let previous = List.filter (fun row -> match row_uuid row with
      | `String uuid -> not (Uuids.mem uuid uuids) | _ -> true) previous in
    `List (List.merge (fun left right -> compare (row_uuid left) (row_uuid right)) previous updated)
  | _ -> updated

let full_projection_fields projection =
  let fields = Json.Util.to_assoc projection.result in
  let all = match projection.all with
    | None -> `Null
    | Some all -> `List (Task_rows.bindings all.rows_by_uuid |> List.map snd) in
  fields @ ["all", all]

let projection_payload request projection =
  match request, projection.all with
  | All_visible (Some known), Some all when known = all.revision -> `Null
  | All_visible known, Some all ->
    let revision = "allRevision", `Int all.revision in
    (match all.delta with
     | Some (base, delta) when known = Some base ->
       let metadata = Json.Util.to_assoc projection.result |> List.filter (fun (key, _) ->
         key <> "today" && key <> "upcoming") in
       `Assoc (revision :: ("allDelta", delta) :: metadata)
     | _ -> `Assoc (revision :: full_projection_fields projection))
  | _ -> `Assoc (full_projection_fields projection)

let projection_revision agenda =
  match task_field "allRevision" agenda with `Int id -> Some id | _ -> None

let delta_base agenda =
  match task_field "from" (task_field "allDelta" agenda) with `Int id -> Some id | _ -> None

let apply_delta previous incoming =
  let previous_revision = projection_revision previous in
  match delta_base incoming, projection_revision incoming with
  | _, Some revision when Option.exists (fun known -> known > revision) previous_revision -> previous
  | None, _ -> incoming
  | Some base, _ when previous_revision = Some base ->
    let delta = task_field "allDelta" incoming in
    let uuids = match task_field "uuids" delta with
      | `List ids -> List.filter_map (function `String uuid -> Some uuid | _ -> None) ids |> Uuids.of_list
      | _ -> Uuids.empty in
    let merged section = section, replace_rows uuids (task_field section previous) (task_field section delta) in
    `Assoc (List.filter (fun (key, _) -> key <> "allDelta") (Json.Util.to_assoc incoming)
      @ List.map merged ["today"; "upcoming"; "all"])
  | Some _, _ -> previous

let read_projection ?read_rows ?actor ?(lookback = OneWeek) ~include_all cache ~graph ~now ~force db =
  let comment_references = ref Uuids.empty in
  let on_comment_reference uuid = comment_references := Uuids.add uuid !comment_references in
  let read_rows = Option.value ~default:(fun db day days ->
    rows ?actor ~on_comment_reference ~lookback ~include_all db day days) read_rows in
  let day = Cache_model.journal_day_for_ms now in
  let timezone = Int64.to_string (Dev_query.Date_time_util.journal_day_to_local_ms day) in
  let previous = match List.assoc_opt graph !cache with
    | Some value when value.day = day && value.timezone = timezone && value.actor = actor
                   && value.lookback = lookback -> Some value
    | _ -> None in
  let remember value =
    let remaining = List.remove_assoc graph !cache in
    (* Keep up to four recently viewed graphs. *)
    cache := (graph, value) :: List.filteri (fun index _ -> index < 3) remaining;
    value in
  match previous with
  | Some value when not force && Option.is_some value.all = include_all
      && Option.exists ((==) db) (Weak.get value.db 0) ->
    remember value
  | _ ->
    let range = "lookback", `String (lookback_to_string lookback) in
    let result, all_rows =
      try
        let disabled, days = configuration db in
        let today, upcoming, all = read_rows db day (if disabled then None else Some days) in
        `Assoc ["graphId", `String graph; "day", `Int day; "error", `Bool false; "success", `Bool true;
          "retained", `Bool false; range; "today", today; "upcoming", upcoming], rows_by_uuid all
      with error ->
        prerr_endline ("journal task query: " ^ Printexc.to_string error);
        let prior name = match previous with Some value -> member name value.result | None -> `List [] in
        `Assoc ["graphId", `String graph; "day", `Int day; "error", `Bool true;
          "retained", `Bool (Option.exists (fun value -> member "success" value.result = `Bool true || member "retained" value.result = `Bool true) previous);
          range; "today", prior "today"; "upcoming", prior "upcoming"],
        (match Option.bind previous (fun projection -> projection.all) with
         | Some all -> all.rows_by_uuid
         | None -> Task_rows.empty) in
    let all = if include_all then Some {revision = new_revision (); rows_by_uuid = all_rows; delta = None}
      else None in
    let source = Weak.create 1 in
    Weak.set source 0 (Some db);
    remember {day; timezone; actor; lookback; db = source; result; all;
      comment_references = !comment_references}

let project ?read_rows ?actor ?lookback ?(include_all = false) cache ~graph ~now ~force db =
  `Assoc (full_projection_fields (read_projection ?read_rows ?actor ?lookback ~include_all cache ~graph ~now ~force db))

let projection_task_is_visible projection ~section ~disclosed_groups ~group_by_page ~show_completed ~show_past uuid =
  let agenda = if section <> "all" then projection.result else
    let row = Option.bind projection.all (fun all -> Task_rows.find_opt uuid all.rows_by_uuid) in
    `Assoc ["all", `List (Option.to_list row)] in
  task_is_visible agenda ~section ~disclosed_groups ~group_by_page ~show_completed ~show_past uuid

let refreshable_attr = function
  | "block/title" | "block/updated-at" | "block/tx-id"
  | "logseq.property/status" | "logseq.property/priority"
  | "logseq.property/scheduled" | "logseq.property/deadline" -> true
  | _ -> false

let refresh_blocks cache ~before ~after eids =
  let has_incoming db attr eid =
    not (Seq.is_empty (Datascript_value.datoms_by_ref db Ds.Aevt attr eid)) in
  let rec outside_embeds db seen eid =
    if List.mem eid seen || has_incoming db "block/link" eid then false
    else List.for_all (outside_embeds db (eid :: seen)) (Read.ref_eids db eid "block/parent") in
  let independent db eid =
    Read.ref_eids db eid "block/page" <> []
    && List.for_all (fun attr -> Read.value db eid attr = None)
      ["block/name"; "db/ident"; "block/closed-value-property"; "logseq.property/created-from-property"]
    && not (Read.is_comments_area db eid || Read.is_comment db eid)
    && List.for_all (fun attr -> not (has_incoming db attr eid))
      ["block/refs"; "block/tags"; "logseq.property/asset"; "logseq.property/status";
       "logseq.property/priority"; "logseq.property/order-list-type"]
    && outside_embeds db [] eid in
  let refresh cached =
    match Weak.get cached.db 0, cached.result with
    | Some db, `Assoc fields when db == before && member "success" cached.result = `Bool true ->
      if not (List.for_all (fun eid ->
        match Read.uuid_for_eid before eid, Read.uuid_for_eid after eid with
        | Some left, Some right ->
          left = right && independent before eid && independent after eid
          && (not (Uuids.mem right cached.comment_references)
              || Read.value before eid "block/title" = Read.value after eid "block/title")
        | _ -> false) eids) then cached
      else
        (* These edits can only affect their own rendered rows. Re-evaluate
           the task membership and keep the other rows from the last agenda. *)
        (* Keep dependencies from untouched rows. Removed rows can leave
           conservative entries until the next full projection. *)
        let comment_references = ref cached.comment_references in
        let on_comment_reference uuid = comment_references := Uuids.add uuid !comment_references in
        let result, all = if eids = [] then cached.result, cached.all else
          let disabled, days = configuration after in
          let uuids = List.filter_map (Read.uuid_for_eid after) eids |> Uuids.of_list in
          let today, upcoming, all = rows ?actor:cached.actor ~on_comment_reference ~eids
            ~lookback:cached.lookback ~include_all:(Option.is_some cached.all)
            after cached.day (if disabled then None else Some days) in
          let replace = replace_rows uuids in
          let result = `Assoc (List.map (function
            | "today", old -> "today", replace old today
            | "upcoming", old -> "upcoming", replace old upcoming
            | field -> field) fields) in
          let all_projection = Option.map (fun previous ->
            let updated = rows_by_uuid all in
            let rows_by_uuid = Uuids.fold (fun uuid rows ->
              Task_rows.update uuid (fun _ -> Task_rows.find_opt uuid updated) rows) uuids previous.rows_by_uuid in
            let unchanged = Uuids.for_all (fun uuid ->
              Task_rows.find_opt uuid rows_by_uuid = Task_rows.find_opt uuid previous.rows_by_uuid) uuids in
            if unchanged && result = cached.result then previous
            else
              let revision = new_revision () in
              let delta = `Assoc ["from", `Int previous.revision;
                "uuids", `List (List.map (fun uuid -> `String uuid) (Uuids.elements uuids));
                "today", today; "upcoming", upcoming; "all", all] in
              {revision; rows_by_uuid; delta = Some (previous.revision, delta)}) cached.all in
          result, all_projection in
        let source = Weak.create 1 in
        Weak.set source 0 (Some after);
        {cached with db = source; result; all; comment_references = !comment_references}
    | _ -> cached in
  (* An unreadable row can be handled by the normal full query and its
     retained-result fallback. The edit is already staged. *)
  (try cache := List.map (fun (graph, cached) -> graph, refresh cached) !cache with _ -> ())

let refresh_local_edit cache ~before ~after changes =
  if List.for_all (fun (datom : Ds.datom) -> refreshable_attr datom.a) changes then
    let eids = List.map (fun (datom : Ds.datom) -> datom.e) changes |> List.sort_uniq Int.compare in
    refresh_blocks cache ~before ~after eids

let targets db uuids =
  List.map (function
    | `String uuid ->
      (match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
       | Some eid when Read.ref_eids db eid "block/page" <> [] && not (Read.recycled db eid) -> uuid, eid
       | _ -> invalid_arg "A selected block is no longer available")
    | _ -> invalid_arg "Invalid task date target") uuids

let values db targets =
  if targets = [] then invalid_arg "Select a block";
  `Assoc ["targets", `List (List.map (fun (uuid, eid) ->
    `Assoc (("uuid", `String uuid) :: ("repeat", Task_recurrence.recurrence_json db eid) :: List.map (fun (name, attr) ->
      name, json_int (date db eid attr)) fields)) targets)]

let reschedule_on_day day current =
  if Option.exists (fun value -> Cache_model.journal_day_for_ms value = day) current then current
  else begin
    let module Date = Dev_query.Date_time_util in
    let midnight = Date.journal_day_to_local_ms day in
    let stamp = match current with
      | None -> midnight
      | Some value ->
        let time = Unix.localtime (floor (float_of_int value /. 1000.)) in
        let millis = (value mod 1000 + 1000) mod 1000 in
        Date.date_at_local_ms midnight time.tm_hour time.tm_min time.tm_sec millis in
    let stamp = Int64.to_int stamp in
    if valid_date stamp then Some stamp else invalid_arg "Choose a valid date and time"
  end

let mutation db ~now input =
  let expected = Json.Util.to_list (member "targets" input) in
  let targets = targets db (List.map (member "uuid") expected) in
  if targets = [] then invalid_arg "Select a block";
  let changes = Json.Util.to_assoc (member "changes" input) in
  let edits = List.map (fun (name, value) ->
    let attr = List.assoc name fields in
    let selection = match value with `Null -> None | input ->
      match Task_recurrence.parse_date_selection input with Some date -> Some date
      | None -> invalid_arg "Choose a valid date and time" in
    name, attr, selection) changes in
  let writes = List.map2 (fun (uuid, eid) expected ->
    let edits = List.map (fun (name, attr, selection) ->
      let current = date db eid attr in
      if member name expected <> json_int current then
        invalid_arg "A task date changed. Reopen Task dates and try again";
      let previous_day = Task_recurrence.calendar_day db uuid attr current in
      let next, day = match selection with
        | None -> None, None
        | Some (Task_recurrence.Date_and_time time) -> Some time, None
        | Some (Task_recurrence.Calendar_day day) when current = None || previous_day <> None ->
          let time = if previous_day = Some day then Option.get current else Task_recurrence.midnight day in
          Some time, Some (time, day)
        | Some (Task_recurrence.Calendar_day day) -> reschedule_on_day day current, None in
      let metadata = Task_recurrence.calendar_day_edit db uuid attr day in
      let change = if current = next && metadata = None then None else
        Some {Pending_ops.attr; expected = Task_recurrence.stored_property db eid attr;
              value = Option.map (fun time -> Pending_ops.Int_value time) next} in
      change, metadata) edits in
    let changes = List.filter_map fst edits @ Task_recurrence.repeat_changes db eid expected input in
    if changes = [] then [] else
      Pending_ops.Set_properties {uuid; updated_at = Some now; changes} :: List.filter_map snd edits)
    targets expected |> List.concat in
  match writes with
  | [] -> None
  | [write] -> Some write
  | _ -> Some (Pending_ops.Atomic writes)
