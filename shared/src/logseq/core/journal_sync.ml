module Ds = Datascript
module Dev = Dev_sync
module Wire = Dev.Wire

type entry = { t : int; tx_id : string option; tx : Wire.t list }
type journal =
  { t : int; t_before : int option; entries : entry list; graph_id : string option }
type applied =
  { operation_ids : string list
  ; changed_uuids : string list
  ; changed_attributes : string list
  ; changed_eids : int list
  }

let non_negative name fields =
  match List.assoc_opt name fields with
  | Some (`Int n) when n >= 0 -> n
  | _ -> invalid_arg ("journal requires non-negative integer " ^ name)

let decode body =
  try
    match Yojson.Basic.from_string body with
    | `Assoc fields ->
      let typ = List.assoc_opt "type" fields in
      if typ <> Some (`String "pull/ok") && typ <> Some (`String "tx/batch/ok") then
        invalid_arg "expected pull/ok or tx/batch/ok journal";
      let t = non_negative "t" fields in
      (* Local routing context supplied by the host, not a server field. *)
      let graph_id = match List.assoc_opt "graphId" fields with
        | None -> None
        | Some (`String id) when id <> "" -> Some id
        | _ -> invalid_arg "invalid local graphId for journal"
      in
      let t_before =
        if typ = Some (`String "tx/batch/ok") then Some (non_negative "t-before" fields)
        else None
      in
      if Option.fold ~none:false ~some:(fun before -> before > t) t_before then
        invalid_arg "journal t-before exceeds watermark";
      let previous = ref (-1) in
      let entries =
        match List.assoc_opt "txs" fields with
        | Some (`List rows) ->
          List.map
            (function
              | `Assoc fields ->
                let row_t = non_negative "t" fields in
                if row_t <= !previous || row_t > t then
                  invalid_arg "journal rows must be ordered within the watermark";
                previous := row_t;
                let tx =
                  match List.assoc_opt "tx" fields with
                  | Some (`String text) ->
                    (match Dev.Transit_codec.of_string text with
                     | Wire.Array items | Wire.List items -> items
                     | _ -> invalid_arg "journal tx must be a Transit sequence")
                  | _ -> invalid_arg "journal row requires Transit tx"
                in
                let tx_id =
                  match List.assoc_opt "tx-id" fields with
                  | None | Some `Null -> None
                  | Some (`String id) when id <> "" -> Some id
                  | _ -> invalid_arg "journal row has invalid tx-id"
                in
                { t = row_t; tx_id; tx }
              | _ -> invalid_arg "journal row must be an object")
            rows
        | _ -> invalid_arg "journal requires txs"
      in
      Ok { t; t_before; entries; graph_id }
    | _ -> Error "journal must be an object"
  with error -> Error (Printexc.to_string error)

let map_protected transform items =
  let rec loop acc = function
    | [] -> Ok (List.rev acc)
    | item :: rest ->
      let ( let* ) = Result.bind in
      let* item =
        match item with
        | Wire.Array (op :: e :: Wire.Keyword attr :: Wire.String text :: tail)
        | Wire.List (op :: e :: Wire.Keyword attr :: Wire.String text :: tail)
          when Dev.Sync_const.is_encrypt_attr attr ->
          let* text = transform text in
          Ok (Wire.Array (op :: e :: Wire.Keyword attr :: Wire.String text :: tail))
        | _ -> Ok item
      in
      loop (item :: acc) rest
  in
  loop [] items

let extend_report report tx =
  let extra = Ds.with_tx report.Ds.db_after tx in
  { report with db_after = extra.db_after; tx_data = report.tx_data @ extra.tx_data }

let capture_report ?creator report =
  let report = match creator with
    | None -> report
    | Some identity ->
      match Created_by.additions identity report with
      | [] -> report
      | additions -> extend_report report additions
  in
  let forward = Dev.Sync_apply.normalize_tx_data report.db_after report.db_before report.tx_data in
  let reversed = Dev.Sync_apply.reverse_tx_data report.db_before report.db_after report.tx_data in
  report.db_after, Dev.Transit_codec.to_string (Wire.Array forward),
  Dev.Transit_codec.to_string (Wire.Array reversed)

let capture ?creator db tx =
  capture_report ?creator (Ds.with_tx (Dev.Sync_replay.display_db_from_server db) tx)

let pending_tx db tx =
  let reconcile items =
    let newer = Hashtbl.create 4 in
    let timestamp value = Graph_read.int_value (Some (Dev.Ds_wire.value_of_transit value)) in
    List.iter (function
      | Wire.Array (Wire.Keyword "db/add" :: (Wire.Array [Wire.Keyword "block/uuid"; Wire.Uuid uuid] as entity)
                    :: Wire.Keyword "block/updated-at" :: value :: _) ->
        let current = Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid))
            (fun eid -> Graph_read.int_value (Graph_read.value db eid "block/updated-at")) in
        (match current, timestamp value with
         | Some current, Some written when current >= written -> Hashtbl.replace newer entity current
         | _ -> ())
      | _ -> ()) items;
    (* Preserve the recorded edit time on disk. Suppress stale writes and their
       paired retractions against the current base for both replay and upload. *)
    if Hashtbl.length newer = 0 then items
    else List.filter (function
      | Wire.Array (Wire.Keyword ("db/add" | "db/retract") :: entity :: Wire.Keyword "block/updated-at" :: value :: _) ->
        (match Hashtbl.find_opt newer entity, timestamp value with
         | Some current, Some written -> written > current
         | _ -> true)
      | _ -> true) items
  in
  match Dev.Transit_codec.of_string tx with
  | Wire.Array items -> Wire.Array (reconcile items)
  | Wire.List items -> Wire.List (reconcile items)
  | tx -> tx

let replay db operation_id outliner_op tx =
  let conn = Ds.conn_from_db (Dev.Sync_replay.display_db_from_server db) in
  let entry =
    { Dev.Sync_client_op.tx_id = operation_id; tx; outliner_op = Some outliner_op }
  in
  Dev.Sync_replay.replay_pending_entry "mobile" conn entry;
  Ds.conn_db conn

let encode encrypt items =
  try
    Result.map (fun items -> Dev.Transit_codec.to_string (Wire.Array items))
      (map_protected encrypt items)
  with error -> Error (Printexc.to_string error)

let changes operation_ids before after datoms =
  let entities = Hashtbl.create 16 in
  let attributes = Hashtbl.create 16 in
  List.iter (fun (d : Ds.datom) ->
    Hashtbl.replace attributes d.a ();
    Hashtbl.replace entities d.e ()) datoms;
  let changed_eids = Hashtbl.fold (fun eid () ids -> eid :: ids) entities [] in
  let seen = Hashtbl.create 16 in
  List.iter (fun eid ->
    List.iter (fun db ->
      Option.iter (fun uuid -> Hashtbl.replace seen uuid ()) (Graph_read.uuid_for_eid db eid))
      [before; after]) changed_eids;
  { operation_ids
  ; changed_uuids = Hashtbl.fold (fun uuid () acc -> uuid :: acc) seen []
  ; changed_attributes = Hashtbl.fold (fun attr () acc -> attr :: acc) attributes []
  ; changed_eids
  }

let empty_changes =
  { operation_ids = []
  ; changed_uuids = []
  ; changed_attributes = []
  ; changed_eids = []
  }

let plan decrypt conn local_t journal =
  try
    let ( let* ) = Result.bind in
    if journal.t <= local_t then Ok (None, empty_changes)
    else if Option.fold ~none:false ~some:(fun before -> local_t < before) journal.t_before then
      Error "journal prefix is missing; pull before applying ACK"
    else
      let before = Ds.conn_db conn in
      let temp = Ds.conn_from_db (Dev.Sync_replay.display_db_from_server before) in
      let rec loop reports ids = function
        | [] -> Ok (List.rev reports, List.rev ids)
        | (entry : entry) :: rest when entry.t <= local_t -> loop reports ids rest
        | entry :: rest ->
          let* tx = map_protected decrypt entry.tx in
          let tx =
            List.map (Dev.Sync_replay.resolve_temp_id (Ds.conn_db temp)) tx
            |> List.map Dev.Ds_wire.value_of_transit
            |> Dev.Db_sync_tx_sanitize.drop_conflicted_encrypted_retracts
            |> List.map Dev.Ds_wire.transit_of_value
          in
          let reports =
            match Dev.Db_transact.transact temp tx [] with
            | Some report -> List.rev_append report.tx_data reports
            | None -> reports
          in
          let ids = match entry.tx_id with None -> ids | Some id -> id :: ids in
          loop reports ids rest
      in
      let* datoms, ids = loop [] [] journal.entries in
      let after = Ds.conn_db temp in
      let report =
        { Ds.db_before = before
        ; db_after = after
        ; tx_data = datoms
        ; tempids = []
        ; tx_meta = []
        }
      in
      Ok (Some report, changes ids before after datoms)
  with error -> Error (Printexc.to_string error)

let apply decrypt conn local_t journal =
  let ( let* ) = Result.bind in
  let* report, applied = plan decrypt conn local_t journal in
  (match report with
   | None -> ()
   | Some report -> ignore (Ds.apply_report conn report));
  Ok applied
