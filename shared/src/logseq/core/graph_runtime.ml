module Ops = Pending_ops
module Projection = Pending_projection
module Read = Graph_read
module Index = Search_index
module Model = Cache_model
module Cards = Flashcards
module Order = Fractional_order
module Journal = Journal
module Ds = Datascript

type runtime_options =
  { encrypt_title : string -> (string, string) result
  ; search_index_path : string option
  ; current_creator : unit -> Created_by.identity option
  ; auto_create_today : bool
  ; commit_locally : bool
  ; on_authoritative_commit :
      (before:Ds.db -> after:Ds.db -> Ds.datom list -> unit) option
  }

type 'a journal_window = { rows : 'a list; has_more_blocks : bool }

type read_caches =
  { blocks : (int * int option * int, Model.block journal_window) Hashtbl.t
  ; journal_selection : ((int * int option * int) * string journal_window) option
  ; page_blocks : (string, Model.block list) Hashtbl.t
  ; page_readers : (string, Graph_read.page_reader) Hashtbl.t
  ; node_blocks : (string, Model.block list) Hashtbl.t
  ; node_destinations :
      (string, (Model.entity_summary * bool) option) Hashtbl.t
  ; node_kind : (string, bool * bool) Hashtbl.t
  ; journal_page_uuids : (int, string option) Hashtbl.t
  ; tag_pages : Model.entity_summary list option ref
  ; journal_page_count : int option ref
  }

type search_rebuild = Indexing of Ds.datom Seq.t | Pruning of string option

type runtime_state =
  { server_t : int
  ; snapshot : Projection.pending_projection_snapshot
  ; sidebar_cache : (Ds.db * Read.sidebar_pages) option
  ; read_cache : (Ds.db * read_caches) option
  ; journal_limit : int
  ; journal_block_limit : int option
  ; search_index_is_fresh : bool
  ; search_rebuild : search_rebuild option
  ; search_rebuild_failed : bool
  }

type graph_runtime =
  { path : string
  ; mutable conn : Ds.conn
  ; encrypt_title : string -> (string, string) result
  ; current_creator : unit -> Created_by.identity option
  ; search_index : Index.search_index option
  ; state : runtime_state ref
  ; auto_create_today : bool
  ; commit_locally : bool
  ; conn_needs_reload : bool ref
  ; local_kvs_gc_pending : bool ref
  ; on_authoritative_commit :
      (before:Ds.db -> after:Ds.db -> Ds.datom list -> unit) option
  }

(* Reclaim orphaned B-tree nodes left behind by DataScript tail compactions
   outside the typing hot path (on app background or app close). A running
   search rebuild still walks an older index through a lazy cursor, so the
   cleanup waits for it to finish and stays pending meanwhile. *)
let collect_local_garbage ?(force = false) runtime =
  if not runtime.commit_locally || (not force && not !(runtime.local_kvs_gc_pending))
     || (!(runtime.state)).search_rebuild <> None
  then false
  else begin
    runtime.local_kvs_gc_pending := false;
    match (Ds.conn_db runtime.conn).Ds.storage_ref with
    | None -> false
    | Some storage ->
      (try
         Ds.collect_garbage storage;
         true
       with error ->
         let line =
           "LOGSEQ_LOCAL_KVS_GC_ERROR error=" ^ Printexc.to_string error
         in
         Metric_log.line line;
         prerr_endline line;
         false)
  end

(* How many flattened journal blocks the first snapshot materializes:
   enough for the screens the virtual list can show at launch. Any
   loadOlderJournals clears this cap and loads whole pages again. *)
let initial_journal_block_limit = 32

let default_options =
  {
    encrypt_title = (fun value -> Ok value);
    search_index_path = None;
    auto_create_today = false;
    current_creator = (fun () -> None);
    commit_locally = false;
    on_authoritative_commit = None;
  }

let state runtime = !(runtime.state)
let db runtime = (state runtime).snapshot.db

let new_read_caches () =
  {
    blocks = Hashtbl.create 16;
    journal_selection = None;
    page_blocks = Hashtbl.create 64;
    page_readers = Hashtbl.create 32;
    node_blocks = Hashtbl.create 64;
    node_destinations = Hashtbl.create 64;
    node_kind = Hashtbl.create 64;
    journal_page_uuids = Hashtbl.create 64;
    tag_pages = ref None;
    journal_page_count = ref None;
  }

let caches_for_db runtime database =
  match (state runtime).read_cache with
  | Some (cached, caches) when cached == database -> caches
  | _ ->
    let caches = new_read_caches () in
    runtime.state :=
      { !(runtime.state) with read_cache = Some (database, caches) };
    caches

let operation_statuses runtime = (state runtime).snapshot.statuses

let trace_stage metric started stage =
  if Metric_log.available () then
    Metric_log.line
      (metric ^ " stage=" ^ stage
       ^ Printf.sprintf " elapsed_ms=%.3f"
           ((Unix.gettimeofday () -. started) *. 1000.0))

let search_error stage error =
  prerr_endline
    ("LOGSEQ_SEARCH_INDEX_ERROR stage=" ^ stage ^ " error="
     ^ Printexc.to_string error)

let refresh_search runtime =
  match runtime.search_index with
  | Some index when not (state runtime).search_index_is_fresh ->
    (try
       let phase = match (state runtime).search_rebuild with
         | Some phase -> phase
         | None ->
           Graph_sqlite.set_search_version index.path None;
           Indexing (Ds.Db.datoms (db runtime) Ds.Aevt ~a:"block/uuid" ()) in
       let live = db runtime in
       let phase = match phase with
         | Indexing cursor ->
           let deadline = Unix.gettimeofday () +. 0.004 in
           let rec collect count rows removed cursor =
             if count >= 32 || (count > 0 && Unix.gettimeofday () >= deadline) then
               rows, removed, Some (Indexing cursor)
             else match Seq.uncons cursor with
               | None -> rows, removed, Some (Pruning None)
               | Some (d, rest) ->
                 (match d.Ds.v with
                  | Ds.Uuid uuid -> (match Index.row_for_uuid live uuid with
                      | Some row -> collect (count + 1) (row :: rows) removed rest
                      | None -> collect (count + 1) rows (uuid :: removed) rest)
                  | _ -> collect (count + 1) rows removed rest) in
           let rows, removed, phase = collect 0 [] [] cursor in
           if removed <> [] then Index.search_delete index.path removed;
           if rows <> [] then Index.search_upsert index.path (List.rev rows);
           phase
         | Pruning after ->
           let sql, binds = match after with
             | None -> "select id, page, title from blocks order by id limit 32", []
             | Some id -> "select id, page, title from blocks where id > ? order by id limit 32", [id] in
           let rows = Index.search_query index.path sql binds in
           let removed = List.filter_map (fun (uuid, _, _) ->
             if Index.row_for_uuid live uuid = None then Some uuid else None) rows in
           if removed <> [] then Index.search_delete index.path removed;
           (match List.rev rows with [] -> None | (last, _, _) :: _ -> Some (Pruning (Some last))) in
       if phase = None then Graph_sqlite.set_search_version index.path
         (Graph_sqlite.search_source_version runtime.path);
       runtime.state := {!(runtime.state) with search_rebuild = phase;
         search_index_is_fresh = phase = None; search_rebuild_failed = false}
     with error ->
       search_error "refresh" error;
       runtime.state := { !(runtime.state) with search_index_is_fresh = false;
         search_rebuild = None; search_rebuild_failed = true })
  | _ -> ()

let search_index_pending runtime = runtime.search_index <> None
  && not (state runtime).search_index_is_fresh && not (state runtime).search_rebuild_failed

let refresh_search_affected runtime before intent operations =
  if (state runtime).search_index_is_fresh || (state runtime).search_rebuild <> None then
    match runtime.search_index with
    | Some search_index ->
      (try
         let created = List.filter_map (function
           | Ds.Entity entity -> (match List.assoc_opt "block/uuid" entity.Ds.attrs with
               | Some (Ds.One_value (Ds.Uuid uuid)) -> Some uuid | _ -> None)
           | Ds.Add (_, "block/uuid", Ds.Uuid uuid) -> Some uuid
           | _ -> None) operations in
         let version =
           if (state runtime).search_index_is_fresh then
             Graph_sqlite.search_source_version runtime.path
           else None
         in
         Index.refresh_uuids_with_version search_index before (db runtime)
           (created @ Ops.affected_uuids before intent) ~version
       with error ->
         runtime.state :=
           { !(runtime.state) with search_index_is_fresh = false; search_rebuild = None };
         (match error with Failure _ -> () | _ -> raise error))
    | None -> ()

let refresh_search_after_rebase runtime before operations changed_uuids =
  if (state runtime).search_index_is_fresh || (state runtime).search_rebuild <> None then
    match runtime.search_index with
    | Some search_index ->
      let after = db runtime in
      let affected =
        changed_uuids
        @ List.concat_map
            (fun (operation : Ops.pending_operation) ->
              Ops.affected_uuids before operation.intent
              @ Ops.affected_uuids after operation.intent)
            operations
      in
      (try
         Graph_sqlite.set_search_version search_index.path None;
         (* Local writes are already indexed. An acknowledgement may change the
            persisted graph and sync metadata without changing any search rows. *)
         Index.refresh_uuids ~skip_unchanged:(state runtime).search_index_is_fresh
           search_index before after affected;
         if (state runtime).search_index_is_fresh then
           Graph_sqlite.set_search_version search_index.path (Graph_sqlite.search_source_version runtime.path)
       with Failure _ ->
         runtime.state :=
           { !(runtime.state) with search_index_is_fresh = false; search_rebuild = None })
    | None -> ()

let confirmed_operation confirmed server_t _authoritative
    (operation : Ops.pending_operation) =
  List.mem operation.operation_id confirmed
  || match operation.state with
     | Ops.Accepted t -> t <= server_t
     | _ -> false

let stored_transaction runtime database (operation : Ops.pending_operation) =
  let recompile = operation.base_t <> (state runtime).server_t &&
    match operation.intent, operation.state with
    | Ops.Add_comment _, _ | Ops.Set_reaction _, _ -> true
    | Ops.Delete_page _, Ops.Accepted _ -> false
    | Ops.Delete_page _, _ -> true
    | _ -> false in
  match Graph_sqlite.pending_tx runtime.path operation.operation_id with
  | Some (tx, _) when not recompile -> Ok tx
  | _ ->
    (* Re-resolve discussion writes and pending page deletions when the graph
       changes. In particular, unlink references from the current titles. *)
    let ( let* ) = Result.bind in
    let* () =
      if operation.base_t <> (state runtime).server_t && not (Ops.safe_to_rebase operation.intent) then
        Error "legacy structural intent has no recorded datoms and cannot be rebased safely"
      else Ok ()
    in
    let* operations = Projection.compile database operation.intent in
    let _, tx, reversed = Journal_sync.capture ?creator:(runtime.current_creator ()) database operations in
    Graph_sqlite.store_pending_tx runtime.path operation.operation_id tx reversed;
    Ok tx

let rebase_operation runtime server_t projected operation =
  match operation.Ops.state with
  | Ops.Conflicted message -> Ops.Conflicted message
  | _ ->
    (try
       match stored_transaction runtime !projected operation with
       | Error message ->
         Ops.save runtime.path { operation with state = Ops.Conflicted message };
         Ops.Conflicted message
       | Ok tx ->
         let tx = Journal_sync.pending_tx !projected tx in
         projected := Journal_sync.replay !projected operation.operation_id
                        (Ops.outliner_op operation.intent) tx;
         if operation.base_t <> server_t then
           Ops.save runtime.path
             { operation with base_t = server_t;
               state = (match operation.state with Ops.Retryable -> Ops.Queued | state -> state) };
         Ops.Applied
     with error ->
       Metric_log.line ("db-sync/pending-replay-deferred tx-id=" ^ operation.operation_id
                        ^ " error=" ^ Printexc.to_string error);
       Ops.Queued)

let local_property_changes intent =
  (* RTC intentionally omits device preferences, including table sorting.
     Keep them by UUID so acknowledgements and replacement snapshots cannot
     discard them with the pending transaction overlay. *)
  let rec collect acc = function
    | Ops.Set_properties properties ->
      List.fold_left (fun acc (change : Ops.property_change) ->
        if List.mem change.attr Dev_sync.Sync_const.ignore_attrs_when_syncing then
          (properties.uuid, change.attr, Yojson.Basic.to_string
            (Option.fold ~none:`Null ~some:Ops.semantic_value_json change.value)) :: acc
        else acc) acc properties.changes
    | Ops.Atomic intents -> List.fold_left collect acc intents
    | _ -> acc in
  List.rev (collect [] intent)

let apply_local_properties runtime database =
  let operations = Graph_sqlite.local_properties runtime.path |> List.filter_map (fun (uuid, attr, encoded) ->
    if Ds.entid database "block/uuid" (Ds.Uuid uuid) = None then None else
    let value = match Yojson.Basic.from_string encoded with
      | `Null -> None | value -> Some (Ops.semantic_value_of_json value) in
    Some (Projection.property_tx uuid attr value)) in
  if operations = [] then database else Ds.db_with operations database

let preserve_journal_selection runtime before operations changed_attributes changed_uuids =
  match changed_attributes, (state runtime).read_cache, (state runtime).journal_block_limit with
  | Some attributes, Some (cached, caches), Some limit
    when cached == before && limit <= initial_journal_block_limit
      && List.for_all (fun attr -> attr = "block/title" || attr = "block/updated-at") attributes
      && List.for_all (fun (op : Ops.pending_operation) ->
        match op.intent with Ops.Save_title _ -> true | _ -> false) operations ->
    let after = db runtime in
    let title_present database uuid =
      Option.map (fun eid -> match Read.value database eid "block/title" with
        | Some (Ds.String _) -> true | _ -> false)
        (Ds.entid database "block/uuid" (Ds.Uuid uuid)) in
    let affected = changed_uuids @ List.concat_map
        (fun (op : Ops.pending_operation) -> Ops.affected_uuids before op.intent) operations in
    if List.for_all (fun uuid -> title_present before uuid = title_present after uuid) affected then begin
      let through_day = Model.journal_day_for_ms (int_of_float (Unix.gettimeofday () *. 1000.)) in
      let key = (state runtime).journal_limit, Some limit, through_day in
      let selected = match Hashtbl.find_opt caches.blocks key with
        | Some window ->
          let uuids = List.map (fun (block : Model.block) -> block.uuid) window.rows in
          Some (key, { window with rows = uuids })
        | None ->
          (match caches.journal_selection with
           | Some (selected_key, _) as selection when selected_key = key -> selection
           | _ -> None) in
      Option.iter (fun selection ->
        let caches = { (new_read_caches ()) with journal_selection = Some selection } in
        runtime.state := { !(runtime.state) with read_cache = Some (after, caches) }) selected
    end
  | _ -> ()

let rebase ?agenda_update ?changed_attributes runtime server_t operation_ids changed_uuids =
  let started = Unix.gettimeofday () in
  let before = db runtime in
  let authoritative = Ds.conn_db runtime.conn in
  let pending = Ops.list runtime.path in
  let operations =
    List.filter
      (fun (operation : Ops.pending_operation) ->
        if
          confirmed_operation operation_ids server_t authoritative
            operation
        then begin
          Ops.remove runtime.path operation.operation_id;
          false
        end
        else true)
      pending
  in
  let projected = ref (Dev_sync.Sync_replay.display_db_from_server authoritative) in
  trace_stage "LOGSEQ_REBASE_METRIC" started "confirmed";
  runtime.state := { !(runtime.state) with server_t };
  let statuses =
    List.map
      (fun (operation : Ops.pending_operation) ->
        ( operation.operation_id
        , rebase_operation runtime server_t projected operation ))
      operations
  in
  projected := apply_local_properties runtime !projected;
  (* Publish the projection already built during reconciliation, without
     replaying it. *)
  runtime.state :=
    {
      !(runtime.state) with
      snapshot =
        {
          Projection.db = !projected;
          server_t;
          statuses;
        };
    };
  trace_stage "LOGSEQ_REBASE_METRIC" started "projected";
  (match agenda_update with
   | Some (cache, (applied : Journal_sync.applied)) when operations = []
       && List.for_all Journal_task_dates.refreshable_attr applied.changed_attributes ->
     (* With the pending queue settled, only the incoming journal and the
        confirmed writes can differ from the previous visible graph. *)
     let confirmed_target (op : Ops.pending_operation) =
       let allowed = Journal_task_dates.refreshable_attr in
       match op.intent with
       | Ops.Save_title title when not (String_kit.is_blank title.expected_title) -> Some title.uuid
       | Ops.Set_property change when allowed change.attr -> Some change.uuid
       | Ops.Set_properties value when List.for_all (fun (change : Ops.property_change) -> allowed change.attr) value.changes ->
         Some value.uuid
       | _ -> None in
     let after = db runtime in
     let targets = List.filter_map confirmed_target pending in
     if List.length targets = List.length pending then begin
       let confirmed = List.filter_map (fun uuid -> Ds.entid before "block/uuid" (Ds.Uuid uuid)) targets in
       if List.length confirmed = List.length targets then
         Journal_task_dates.refresh_blocks cache ~before ~after
           (List.sort_uniq Int.compare (applied.changed_eids @ confirmed))
     end
   | _ -> ());
  preserve_journal_selection runtime before pending changed_attributes changed_uuids;
  refresh_search_after_rebase runtime before operations changed_uuids;
  trace_stage "LOGSEQ_REBASE_METRIC" started "complete"

let repair_legacy_page_creations runtime operations =
  let database = Ds.conn_db runtime.conn in
  if Ds.entid database "db/ident" (Ds.Keyword "logseq.class/Page") <> None then
    List.iter (fun (operation : Ops.pending_operation) ->
      match operation.intent, operation.state with
      | Ops.Create_page page, (Ops.Queued | Ops.Retryable | Ops.Conflicted "db transact failed")
        when Ds.entid database "block/uuid" (Ds.Uuid page.uuid) = None ->
        (match Graph_sqlite.pending_tx runtime.path operation.operation_id with
         | None -> ()
         | Some (tx, reversed) ->
           let module Wire = Dev_sync.Wire in
           let items = Dev_sync.Sync_apply.normalize_tx_data_for_rebase (Dev_sync.Transit_codec.of_string tx) in
           let entity = List.find_map (function
             | Wire.Array (Wire.Keyword "db/add" :: entity :: Wire.Keyword "block/uuid" :: Wire.Uuid uuid :: _)
               when uuid = page.uuid -> Some entity
             | _ -> None) items in
           (match entity with
            | None -> ()
            | Some entity ->
              let has_type = List.exists (function
                | Wire.Array (Wire.Keyword "db/add" :: target :: Wire.Keyword "block/tags" :: _)
                  when target = entity -> true
                | _ -> false) items in
              if not has_type then begin
                (* Old page creations failed server validation before any write.
                   Repair their recorded datoms once, retaining every dependent edit. *)
                let page_type = Wire.Array [Wire.Keyword "db/ident"; Wire.Keyword "logseq.class/Page"] in
                let add = Wire.Array [Wire.Keyword "db/add"; entity; Wire.Keyword "block/tags"; page_type] in
                let retract = Wire.Array [Wire.Keyword "db/retract";
                  Wire.Array [Wire.Keyword "block/uuid"; Wire.Uuid page.uuid];
                  Wire.Keyword "block/tags"; page_type] in
                let reverse = Dev_sync.Sync_apply.normalize_tx_data_for_rebase (Dev_sync.Transit_codec.of_string reversed) in
                Graph_sqlite.store_pending_tx runtime.path operation.operation_id
                  (Dev_sync.Transit_codec.to_string (Wire.Array (List.rev_append (List.rev items) [add])))
                  (Dev_sync.Transit_codec.to_string (Wire.Array (retract :: reverse)));
                (match operation.state with
                 | Ops.Conflicted _ -> Ops.save runtime.path { operation with state = Ops.Queued }
                 | _ -> ())
              end))
      | _ -> ()) operations

let repair_legacy_page_deletions runtime operations =
  let database = Ds.conn_db runtime.conn in
  List.iter (fun (operation : Ops.pending_operation) ->
    match operation.intent, operation.state with
    | Ops.Delete_page page, (Ops.Queued | Ops.Retryable | Ops.Conflicted "db transact failed") ->
      let undeleted = match Ds.entid database "block/uuid" (Ds.Uuid page.page_uuid) with
        | Some eid -> Graph_read.value database eid "logseq.property/deleted-at" = None
        | None -> false in
      if undeleted then
        (match Graph_sqlite.pending_tx runtime.path operation.operation_id with
         | None -> ()
         | Some (tx, reverse) ->
           let module Wire = Dev_sync.Wire in
           let changed = ref false in
           let rewrite encoded =
             let items = Dev_sync.Sync_apply.normalize_tx_data_for_rebase (Dev_sync.Transit_codec.of_string encoded) in
             let items = List.map (function
               | Wire.Array ((Wire.Keyword ("db/add" | "db/retract") as op) :: entity ::
                   Wire.Keyword "logseq.property/deleted-at" :: Wire.Date_ms timestamp :: rest)
                 when timestamp = Int64.of_int page.deleted_at ->
                 changed := true;
                 Wire.Array (op :: entity :: Wire.Keyword "logseq.property/deleted-at" :: Wire.Int64 timestamp :: rest)
               | item -> item) items in
             Dev_sync.Transit_codec.to_string (Wire.Array items) in
           let repaired = rewrite tx in
           let repaired_reverse = rewrite reverse in
           if !changed then begin
             Graph_sqlite.store_pending_tx runtime.path operation.operation_id repaired repaired_reverse;
             (match operation.state with
              | Ops.Conflicted _ -> Ops.save runtime.path { operation with state = Ops.Queued }
              | _ -> ())
           end)
    | _ -> ()) operations

let create_base path server_t conn options =
  let started = Unix.gettimeofday () in
  let search_index =
    match options.search_index_path with
    | Some path ->
      let directory = Filename.dirname path in
      (try
         if not (Sys.file_exists directory) then Unix.mkdir directory 0o755;
         if not (Sys.file_exists path) then
           close_out (open_out_gen [ Open_creat; Open_wronly ] 0o644 path);
         Some { Index.path }
       with error ->
         search_error "open" error;
         None)
    | None -> None
  in
  let runtime =
    {
      path;
      conn;
      encrypt_title = options.encrypt_title;
      current_creator = options.current_creator;
      auto_create_today = options.auto_create_today;
      commit_locally = options.commit_locally;
      conn_needs_reload = ref false;
      (* Orphans from a previous session survive an app kill or a graph
         switch; let the first background cleanup of this session check. *)
      local_kvs_gc_pending = ref options.commit_locally;
      on_authoritative_commit = options.on_authoritative_commit;
      search_index;
      state =
        ref
          {
            server_t;
            snapshot =
              {
                Projection.db = Ds.conn_db conn;
                server_t;
                statuses = [];
              };
            sidebar_cache = None;
            read_cache = None;
            journal_limit = 1;
            journal_block_limit = Some initial_journal_block_limit;
            search_index_is_fresh = false;
            search_rebuild = None;
            search_rebuild_failed = false;
          };
    }
  in
  trace_stage "LOGSEQ_RUNTIME_METRIC" started "search";
  (match Ops.list runtime.path with
   | [] -> ()
   | operations ->
     repair_legacy_page_creations runtime operations;
     repair_legacy_page_deletions runtime operations);
  rebase runtime server_t [] [];
  let fresh = match search_index with
    | None -> false
    | Some index when (try (Unix.stat index.path).Unix.st_size = 0 with _ -> true) -> false
    | Some index ->
      (try match Graph_sqlite.search_source_version path with
       | Some version -> Graph_sqlite.search_version index.path = Some version
       | None -> false
       with error -> search_error "restore-version" error; false) in
  runtime.state := { !(runtime.state) with search_index_is_fresh = fresh };
  runtime

let fresh_uuid () =
  match Ds.squuid () with
  | Ds.Uuid uuid -> uuid
  | _ -> failwith "Datascript.squuid returned a non-UUID value"

let pending_operations runtime =
  let projected_states = operation_statuses runtime in
  List.filter
    (fun (operation : Ops.pending_operation) ->
      (match operation.state with
       | Ops.Queued -> true
       | Ops.Retryable -> true
       | Ops.Submitted -> true
       | _ -> false)
      &&
      match List.assoc_opt operation.operation_id projected_states with
      | Some (Ops.Conflicted _) -> false
      | _ -> true)
    (Ops.list runtime.path)

let db_before_operation runtime operation_id =
  let projected = ref (Dev_sync.Sync_replay.display_db_from_server (Ds.conn_db runtime.conn)) in
  let rec loop = function
    | [] -> !projected
    | (operation : Ops.pending_operation) :: _ when operation.operation_id = operation_id -> !projected
    | operation :: rest ->
      ignore (rebase_operation runtime (state runtime).server_t projected operation);
      loop rest
  in
  loop (Ops.list runtime.path)

let prepare_sync_batch runtime operations =
  let queued = Hashtbl.create 32 in
  List.iter (fun (op : Ops.pending_operation) -> Hashtbl.replace queued op.operation_id ()) (Ops.list runtime.path);
  let before = match operations with
    | first :: _ -> db_before_operation runtime first.Ops.operation_id
    | [] -> Ds.conn_db runtime.conn in
  let created = Hashtbl.create 32 in
  let prepare before operation =
    let ( let* ) = Result.bind in
    let* () =
      if operation.Ops.base_t <> (state runtime).server_t
         && not (Hashtbl.mem queued operation.operation_id) then
        Error "operation was created against a stale server cursor"
      else Ok ()
    in
    let* tx = stored_transaction runtime before operation in
    let tx = Journal_sync.pending_tx before tx in
    let items = Dev_sync.Sync_apply.normalize_tx_data_for_rebase tx in
    Hashtbl.iter (fun uuid value -> Hashtbl.replace created uuid value)
      (Dev_sync.Sync_replay.tx_self_created items);
    if Dev_sync.Sync_replay.pending_tx_unresolvable (Ds.conn_db runtime.conn) ~created items then
      Error "pending transaction is waiting for confirmed dependencies"
    else
      let* wire = Journal_sync.encode runtime.encrypt_title items in
      Ok (tx, (Ops.outliner_op operation.intent, wire))
  in
  let rec loop before reversed = function
    | [] -> List.rev reversed
    | operation :: rest ->
      (match prepare before operation with
       | Error message -> List.rev (Error message :: reversed)
       | Ok (tx, wire) ->
         let before = Journal_sync.replay before operation.Ops.operation_id (Ops.outliner_op operation.intent) tx in
         loop before (Ok wire :: reversed) rest)
  in
  loop before [] operations

let prepare_sync runtime operation =
  match prepare_sync_batch runtime [operation] with
  | [result] -> result
  | _ -> assert false

let transport_state (value : Ops.pending_state) =
  match value with
  | Ops.Submitted -> true
  | Ops.Accepted _ -> true
  | Ops.Retryable -> true
  | _ -> false

(* Preserve the complete page read across a normal adjacent split. Only the
   source, new leaf and labels referring to the source need to be hydrated. *)
let refresh_split_page_cache runtime before intent =
  match intent, (state runtime).read_cache with
  | Ops.Split_block split, Some (cached_db, cached) when cached_db == before ->
    let page = Hashtbl.fold (fun page blocks found ->
      match found with
      | Some _ -> found
      | None -> Option.map (fun source -> page, blocks, source)
          (List.find_opt (fun (block : Model.block) -> block.uuid = split.uuid) blocks))
        cached.page_blocks None in
    Option.iter (fun (page, blocks, source) ->
      let adjacent = match source.Model.order with
        | None -> false
        | Some lower -> split.new_order > lower && not (List.exists (fun (block : Model.block) ->
            block.parent_id = source.parent_id && Option.fold ~none:false
              ~some:(fun order -> order > lower && order <= split.new_order) block.order) blocks) in
      let database = db runtime in
      let read uuid = Option.bind (Ds.entid database "block/uuid" (Ds.Uuid uuid))
          (Read.block ~with_breadcrumbs:false (fun value -> Ok value) database) in
      if adjacent then match read split.uuid, read split.new_uuid with
      | Some source, Some created ->
        let subtree = Hashtbl.create 16 in
        Hashtbl.add subtree split.uuid ();
        let seen_source = ref false and inserted = ref false and missing = ref false in
        let label_changed (items : Model.entity_summary list) =
          List.exists (fun (item : Model.entity_summary) -> item.uuid = split.uuid) items in
        let choice_changed (value : Model.status option) =
          Option.fold ~none:false ~some:(fun (value : Model.status) -> value.uuid = split.uuid) value in
        let reversed = List.fold_left (fun acc (block : Model.block) ->
          let descendant = Option.fold ~none:false ~some:(Hashtbl.mem subtree) block.parent_id in
          if !seen_source && descendant then Hashtbl.replace subtree block.uuid ();
          let acc = if !seen_source && not descendant && not !inserted then
              (inserted := true; created :: acc) else acc in
          let refreshed = if block.uuid = split.uuid then source
            else if label_changed block.references || label_changed block.tags
                    || choice_changed block.status || choice_changed block.priority then
              match read block.uuid with Some value -> value | None -> missing := true; block
            else block in
          if block.uuid = split.uuid then seen_source := true;
          refreshed :: acc) [] blocks in
        let reversed = if !inserted then reversed else created :: reversed in
        if not !missing then begin
          let caches = new_read_caches () in
          Hashtbl.add caches.page_blocks page (List.rev reversed);
          runtime.state := { !(runtime.state) with read_cache = Some (database, caches) }
        end
      | _ -> ()) page
  | Ops.Insert_block ins, Some (cached_db, cached) when cached_db == before ->
    (match Hashtbl.find_opt cached.page_blocks ins.page_uuid with
     | Some blocks ->
       let database = db runtime in
       let read uuid = Option.bind (Ds.entid database "block/uuid" (Ds.Uuid uuid))
           (Read.block ~with_breadcrumbs:false (fun value -> Ok value) database) in
       (match read ins.uuid with
        | Some ({ order = Some co; _ } as created) ->
          let valid = ref true in
          let prev_sibling =
            List.fold_left (fun acc (block : Model.block) ->
              if block.parent_id = created.parent_id then
                match block.order with
                | Some bo when String.compare bo co < 0 -> Some block.uuid
                | Some _ -> acc
                | None -> valid := false; acc
              else acc) None blocks
          in
          let updated =
            if not !valid then None
            else match prev_sibling with
            | Some prev_uuid ->
              let subtree = Hashtbl.create 16 in
              Hashtbl.add subtree prev_uuid ();
              let seen = ref false and inserted = ref false in
              let reversed = List.fold_left (fun acc (block : Model.block) ->
                let descendant = Option.fold ~none:false ~some:(Hashtbl.mem subtree) block.parent_id in
                if !seen && descendant then Hashtbl.replace subtree block.uuid ();
                let acc = if !seen && not descendant && not !inserted then
                    (inserted := true; created :: acc) else acc in
                if block.uuid = prev_uuid then seen := true;
                block :: acc) [] blocks in
              let reversed = if !inserted then reversed else created :: reversed in
              Some (List.rev reversed)
            | None ->
              (match created.parent_id with
               | None -> Some (created :: blocks)
               | Some pid when pid = ins.page_uuid -> Some (created :: blocks)
               | Some pid ->
                 let inserted = ref false in
                 let reversed = List.fold_left (fun acc (block : Model.block) ->
                   let acc = block :: acc in
                   if block.uuid = pid && not !inserted then (inserted := true; created :: acc)
                   else acc) [] blocks in
                 if !inserted then Some (List.rev reversed) else None)
          in
          Option.iter (fun updated ->
            let caches = new_read_caches () in
            Hashtbl.add caches.page_blocks ins.page_uuid updated;
            runtime.state := { !(runtime.state) with read_cache = Some (database, caches) }) updated
        | _ -> ())
     | None -> ())
  | _ -> ()

let rollback_local_conn runtime conn_before =
  match conn_before.Ds.storage_ref with
  | Some storage ->
    (match try Ds.restore_conn storage with _ -> None with
     | Some restored ->
       runtime.conn <- restored;
       runtime.conn_needs_reload := false
     | None ->
       Ds.Conn.update_db runtime.conn (fun _ -> conn_before);
       runtime.conn_needs_reload := true)
  | None ->
    Ds.Conn.update_db runtime.conn (fun _ -> conn_before);
    runtime.conn_needs_reload := false

let ensure_clean_local_conn runtime =
  if not !(runtime.conn_needs_reload) then Ok ()
  else
    match (Ds.conn_db runtime.conn).Ds.storage_ref with
    | None ->
      runtime.conn_needs_reload := false;
      Ok ()
    | Some storage ->
      (try
         match Ds.restore_conn storage with
         | Some restored ->
           runtime.conn <- restored;
           runtime.conn_needs_reload := false;
           Ok ()
         | None -> Error "reload local graph storage: missing root"
       with error ->
         Error ("reload local graph storage: " ^ Printexc.to_string error))

let run_post_commit stage f =
  try f ()
  with error ->
    let line =
      "LOGSEQ_LOCAL_COMMIT_POST_ERROR stage=" ^ stage ^ " error="
      ^ Printexc.to_string error
    in
    Metric_log.line line;
    prerr_endline line

let commit_local_report runtime ~journal_tasks ~visible_before ~before
    ~(normalized : Ops.pending_operation) ~operations (report : Ds.tx_report) =
  let ( let* ) = Result.bind in
  let* () = ensure_clean_local_conn runtime in
  let conn_before = Ds.conn_db runtime.conn in
  let* () =
    if report.Ds.tx_data = [] then Ok ()
    else
      try
        ignore
          (Ds.apply_report runtime.conn
             { report with Ds.db_before = conn_before });
        Ok ()
      with error ->
        rollback_local_conn runtime conn_before;
        Error ("commit local graph change: " ^ Printexc.to_string error)
  in
  let s = state runtime in
  if report.Ds.tx_data <> [] && Ds.Conn.storage_tail runtime.conn = [] then
    runtime.local_kvs_gc_pending := true;
  let after = Ds.conn_db runtime.conn in
  let projected = Dev_sync.Sync_replay.display_db_from_server after in
  runtime.state :=
    {
      !(runtime.state) with
      snapshot = { s.snapshot with Projection.db = projected; statuses = [] };
    };
  run_post_commit "journal-tasks" (fun () ->
      Option.iter
        (fun cache ->
          Journal_task_dates.refresh_local_edit cache ~before ~after:projected
            report.Ds.tx_data)
        journal_tasks);
  run_post_commit "journal-selection" (fun () ->
      match normalized.intent, (state runtime).read_cache, (state runtime).journal_block_limit with
      | Ops.Save_title _, Some (cached, _), Some limit
        when cached == visible_before && limit <= initial_journal_block_limit ->
        let attributes = List.fold_left (fun attributes -> function
          | Ds.Add (_, attr, _) | Ds.Retract (_, attr, _) ->
            Option.map (fun attributes -> attr :: attributes) attributes
          | _ -> None) (Some []) operations in
        preserve_journal_selection runtime visible_before [] attributes
          (Ops.affected_uuids before normalized.intent)
      | _ -> ());
  run_post_commit "search-index" (fun () ->
      refresh_search_affected runtime before normalized.intent operations);
  run_post_commit "split-page-cache" (fun () ->
      refresh_split_page_cache runtime before normalized.intent);
  run_post_commit "authoritative-hook" (fun () ->
      Option.iter
        (fun hook -> hook ~before:conn_before ~after report.Ds.tx_data)
        runtime.on_authoritative_commit);
  Ok ()

let stage ?journal_tasks runtime (operation : Ops.pending_operation) =
  let previous =
    if runtime.commit_locally then None
    else Ops.find_opt runtime.path operation.operation_id
  in
  match previous with
  | Some previous when (match operation.state with Ops.Conflicted _ -> true | _ -> false) ->
    Ops.save runtime.path { previous with state = operation.state };
    rebase runtime (state runtime).server_t [] [];
    Ok ()
  | None when (match operation.state with Ops.Accepted t -> t <= (state runtime).server_t | _ -> false)
      || (operation.base_t < (state runtime).server_t
          && (transport_state operation.state
              || (match operation.state with Ops.Conflicted _ -> true | _ -> false))) ->
    (* A server journal can confirm and remove an operation before its request
       completes. Late transport outcomes must not recreate that operation. *)
    Ok ()
  | Some previous when transport_state operation.state
      || (match previous.state, operation.state, previous.intent, operation.intent with
          | Ops.Applied, Ops.Queued, Ops.Create_asset _, Ops.Create_asset _ -> true
          | _ -> false) ->
    Ops.save runtime.path { previous with state = operation.state };
    (match runtime.search_index with
     | Some index when (state runtime).search_index_is_fresh ->
       (try Graph_sqlite.set_search_version index.path (Graph_sqlite.search_source_version runtime.path)
        with error -> search_error "save-version" error;
          runtime.state := { !(runtime.state) with search_index_is_fresh = false; search_rebuild = None })
     | _ -> ());
    Ok ()
  | _ ->
    let s = state runtime in
    if operation.base_t <> s.server_t then
      Error "operation was created against a stale server cursor"
    else
      let visible_before = db runtime in
      let before = match previous with
        | None -> db runtime
        | Some _ -> db_before_operation runtime operation.operation_id
      in
      let ( let* ) = Result.bind in
      let* normalized = Ops.normalize_operation before operation in
      let now = int_of_float (Unix.gettimeofday () *. 1000.) in
      (* Persist the edit time in the resolved transaction so retries reuse it. *)
      let* operations = Projection.compile ~updated_at:now before normalized.intent in
      let report = Ds.with_tx (Dev_sync.Sync_replay.display_db_from_server before) operations in
      (* Template copies can add tags too (a date variable creates a journal), so
         repeat until no new template applies; each template applies in one pass. *)
      let rec apply_templates applied templates additions txs db pass =
        let* template = Editor_command_effects.tag_template_intent ~applied pass ~now ~fresh_uuid in
        match template with
        | None -> Ok (templates, additions, txs, db)
        | Some template ->
          let* operations = Projection.compile ~updated_at:now db template in
          let pass = Ds.with_tx db operations in
          let applied = List.fold_left (fun applied (d : Ds.datom) ->
            if d.added && d.a = "logseq.property/used-template" then
              match Datascript_value.ref_eid pass.db_after d.a d.v with
              | Some source -> source :: applied | None -> applied
            else applied) applied pass.tx_data in
          apply_templates applied (template :: templates) (operations :: additions)
            (pass.tx_data :: txs) pass.db_after pass in
      let* templates, additions, txs, db_after = apply_templates [] [] [] [] report.db_after report in
      let normalized, operations, report = match templates with
        | [] -> normalized, operations, report
        | _ ->
          {normalized with intent = Ops.Atomic (normalized.intent :: List.rev templates)},
          List.concat (operations :: List.rev additions),
          {report with db_after; tx_data = List.concat (report.tx_data :: List.rev txs)} in
      if runtime.commit_locally then
        commit_local_report runtime ~journal_tasks ~visible_before ~before
          ~normalized ~operations report
      else begin
        let projected, tx, reversed = Journal_sync.capture_report ?creator:(runtime.current_creator ()) report in
        let local_properties = local_property_changes normalized.intent in
        let local_only = local_properties <> [] && tx = "[]" in
        if local_only then Graph_sqlite.store_local_properties runtime.path local_properties
        else Graph_sqlite.store_resolved_pending ~local_properties runtime.path normalized.operation_id normalized.base_t
            (Ops.state_string normalized.state)
            (Yojson.Basic.to_string (Ops.intent_json normalized.intent)) tx reversed;
        (match previous with
         | Some _ -> rebase runtime s.server_t [] []
         | None ->
           runtime.state :=
             { !(runtime.state) with snapshot =
                 { s.snapshot with Projection.db = projected;
                   statuses = if local_only then s.snapshot.statuses else s.snapshot.statuses @ [ operation.operation_id, Ops.Applied ] } };
           if projected == report.db_after then
             Option.iter (fun cache ->
               Journal_task_dates.refresh_local_edit cache ~before ~after:projected report.tx_data) journal_tasks);
        (match normalized.intent, (state runtime).read_cache, (state runtime).journal_block_limit with
         | Ops.Save_title _, Some (cached, _), Some limit
           when cached == visible_before && limit <= initial_journal_block_limit ->
           let attributes = List.fold_left (fun attributes -> function
             | Ds.Add (_, attr, _) | Ds.Retract (_, attr, _) ->
               Option.map (fun attributes -> attr :: attributes) attributes
             | _ -> None) (Some []) operations in
           let existing = Ops.list runtime.path in
           preserve_journal_selection runtime visible_before existing attributes
             (Ops.affected_uuids before normalized.intent)
         | _ -> ());
        refresh_search_affected runtime before normalized.intent operations;
        (match previous with None -> refresh_split_page_cache runtime before normalized.intent | Some _ -> ());
        Ok ()
      end

let queued_operation runtime operation_id intent =
  {
    Ops.operation_id;
    base_t = (state runtime).server_t;
    state = Ops.Queued;
    intent;
  }

let ensure_today_journal runtime =
  let created_at = int_of_float (Unix.gettimeofday () *. 1000.0) in
  let day = Model.journal_day_for_ms created_at in
  match Read.journal_page_uuid (db runtime) day with
  | Some _ -> Ok ()
  | None ->
    stage runtime
      (queued_operation runtime (fresh_uuid ())
         (Ops.Create_journal
            {
              Ops.page_uuid = Journal.page_uuid day;
              block_uuid = fresh_uuid (); block_title = "";
              title = Journal.title (db runtime) day;
              journal_day = day;
              created_at;
            }))

let create path server_t conn options =
  let started = Unix.gettimeofday () in
  let runtime = create_base path server_t conn options in
  trace_stage "LOGSEQ_RUNTIME_METRIC" started "base";
  if options.auto_create_today then
    (match ensure_today_journal runtime with
     | Ok () -> ()
     | Error message ->
       failwith ("create today's journal: " ^ message));
  runtime

let journal_window runtime =
  let caches = caches_for_db runtime (db runtime) in
  let limit = (state runtime).journal_limit in
  let block_limit = (state runtime).journal_block_limit in
  let through_day = Model.journal_day_for_ms (int_of_float (Unix.gettimeofday () *. 1000.)) in
  match Hashtbl.find_opt caches.blocks (limit, block_limit, through_day) with
  | Some window -> window
  | None ->
    let window =
      match caches.journal_selection with
      | Some (key, selection) when key = (limit, block_limit, through_day) ->
        let database = db runtime in
        let rows = List.filter_map (fun uuid ->
          Option.bind (Ds.entid database "block/uuid" (Ds.Uuid uuid))
            (Read.block ~with_breadcrumbs:false (fun value -> Ok value) database)) selection.rows in
        { selection with rows }
      | _ ->
        let read_limit = Option.map succ block_limit in
        let rows = Read.blocks ?block_limit:read_limit ~through_day (fun v -> Ok v) limit (db runtime) in
        match block_limit with
        | Some limit when List.length rows > limit -> { rows = List.take limit rows; has_more_blocks = true }
        | _ -> { rows; has_more_blocks = false }
    in
    Hashtbl.replace caches.blocks (limit, block_limit, through_day) window;
    window

let blocks runtime =
  if runtime.auto_create_today then
    (match ensure_today_journal runtime with Ok () -> ()
     | Error message -> failwith ("create today journal: " ^ message));
  (journal_window runtime).rows

let empty_journals runtime =
  let database = db runtime in
  Read.recent_journal_page_ids (state runtime).journal_limit database
  |> List.filter_map (fun eid ->
    if Seq.uncons (Datascript_value.datoms_by_ref database Ds.Aevt "block/parent" eid) <> None then None
    else match Read.page_summary (fun value -> Ok value) database eid,
      Read.int_value (Read.value database eid "block/journal-day") with
    | Some page, Some day -> Some (page, day)
    | _ -> None)

let due_flashcards runtime now = Cards.due_cards (db runtime) now

let semantic_option value =
  match value with
  | Some value ->
    let ( let* ) = Result.bind in
    let* value = Ops.semantic_value_from_datascript value in
    Ok (Some value)
  | None -> Ok None

let review_flashcard runtime uuid rating now operation_id =
  let database = db runtime in
  match Cards.card_for_uuid database now uuid with
  | Some card ->
    let repeated = Cards.repeat now card.card rating in
    let eid = Ds.entid database "block/uuid" (Ds.Uuid uuid) in
    let current attr =
      match eid with
      | Some eid -> Read.value database eid attr
      | None -> None
    in
    let ( let* ) = Result.bind in
    let* expected_state =
      semantic_option (current "logseq.property.fsrs/state")
    in
    let* expected_due =
      semantic_option (current "logseq.property.fsrs/due")
    in
    let* value =
      Ops.semantic_value_from_datascript (Cards.state_value repeated)
    in
    stage runtime
      (queued_operation runtime operation_id
         (Ops.Set_properties
            {
              Ops.uuid;
              updated_at = None;
              changes =
                [
                  {
                    Ops.attr = "logseq.property.fsrs/state";
                    expected = expected_state;
                    value = Some value;
                  };
                  {
                    Ops.attr = "logseq.property.fsrs/due";
                    expected = expected_due;
                    value = Some (Ops.Int_value repeated.due);
                  };
                ];
            }))
  | None -> Error "block is not a flashcard"

let has_older_journals runtime =
  let limit = (state runtime).journal_limit in
  List.length (Read.recent_journal_page_ids (limit + 1) (db runtime))
  > limit
  || ((state runtime).journal_block_limit <> None && (journal_window runtime).has_more_blocks)

let load_older_journals runtime =
  runtime.state :=
    {
      !(runtime.state) with
      journal_limit = (state runtime).journal_limit + 2;
      journal_block_limit = None;
    }

let blocks_for_page runtime page_uuid =
  let caches = caches_for_db runtime (db runtime) in
  match Hashtbl.find_opt caches.page_blocks page_uuid with
  | Some blocks -> blocks
  | None ->
    let blocks =
      Read.blocks_for_page (fun v -> Ok v) (db runtime) page_uuid
    in
    Hashtbl.replace caches.page_blocks page_uuid blocks;
    blocks

let page_window ?(collapsed = []) ?offset ?limit runtime uuid =
  let database = db runtime in
  let caches = caches_for_db runtime database in
  let reader = match Hashtbl.find_opt caches.page_readers uuid with
    | Some reader -> Read.page_reader_with_collapsed reader collapsed
    | None -> Read.page_reader ~collapsed database uuid in
  Hashtbl.replace caches.page_readers uuid reader;
  Read.read_page_window ?offset ?limit (fun title -> Ok title) reader

let sidebar_pages runtime =
  let database = db runtime in
  match (state runtime).sidebar_cache with
  | Some (cached, pages) when cached == database -> pages
  | _ ->
    let pages = Read.sidebar_pages (fun v -> Ok v) database in
    runtime.state :=
      {
        !(runtime.state) with
        sidebar_cache = Some (database, pages);
      };
    pages

let set_page_favorite runtime page_uuid favorite operation_id now =
  let database = db runtime in
  let save favorite_uuid order =
    stage runtime
      (queued_operation runtime operation_id
         (Ops.Set_favorite
            {
              Ops.page_uuid;
              favorite_uuid;
              favorite;
              order;
              created_at = now;
            }))
  in
  if Read.page_is_favorite database page_uuid = favorite then Ok ()
  else if favorite then
    let ( let* ) = Result.bind in
    let* value = Order.between (Read.last_favorite_order database) None in
    save (fresh_uuid ()) value
  else
    match Read.favorite_block_uuid database page_uuid with
    | Some uuid -> save uuid ""
    | None -> Ok ()

let delete_page runtime page_uuid operation_id now =
  let ( let* ) = Result.bind in
  let* order = Order.between (Read.last_recycle_order (db runtime)) None in
  stage runtime
    (queued_operation runtime operation_id
       (Ops.Delete_page
          { Ops.page_uuid; order; deleted_at = now }))

let node_destination runtime uuid =
  let caches = caches_for_db runtime (db runtime) in
  match Hashtbl.find_opt caches.node_destinations uuid with
  | Some destination -> destination
  | None ->
    let destination =
      Read.node_destination (fun v -> Ok v) (db runtime) uuid
    in
    Hashtbl.replace caches.node_destinations uuid destination;
    destination

let node_blocks_for runtime kind uuid =
  let caches = caches_for_db runtime (db runtime) in
  let key = kind ^ uuid in
  match Hashtbl.find_opt caches.node_blocks key with
  | Some blocks -> blocks
  | None ->
    let blocks =
      match kind with
      | "tag:" -> Read.objects_for_tag (fun v -> Ok v) (db runtime) uuid
      | "refs:" ->
        Read.references_for_node (fun v -> Ok v) (db runtime) uuid
      | _ -> Read.blocks_for_page (fun v -> Ok v) (db runtime) uuid
    in
    Hashtbl.replace caches.node_blocks key blocks;
    blocks

let objects_for_tag runtime uuid = node_blocks_for runtime "tag:" uuid
let references_for_node runtime uuid = node_blocks_for runtime "refs:" uuid

let tag_pages runtime =
  let caches = caches_for_db runtime (db runtime) in
  match !(caches.tag_pages) with
  | Some pages -> pages
  | None ->
    let pages = Read.tag_pages (fun v -> Ok v) (db runtime) in
    caches.tag_pages := Some pages;
    pages

let node_kind runtime uuid =
  let caches = caches_for_db runtime (db runtime) in
  match Hashtbl.find_opt caches.node_kind uuid with
  | Some kind -> kind
  | None ->
    let kind =
      ( Read.node_is_tag (db runtime) uuid
      , Read.node_is_property (db runtime) uuid )
    in
    Hashtbl.replace caches.node_kind uuid kind;
    kind

let node_is_tag runtime uuid = fst (node_kind runtime uuid)
let node_is_property runtime uuid = snd (node_kind runtime uuid)

let journal_page_uuid runtime journal_day =
  let caches = caches_for_db runtime (db runtime) in
  match Hashtbl.find_opt caches.journal_page_uuids journal_day with
  | Some uuid -> uuid
  | None ->
    let uuid = Read.journal_page_uuid (db runtime) journal_day in
    Hashtbl.replace caches.journal_page_uuids journal_day uuid;
    uuid

let normalize_titles runtime uuid titles =
  Read.normalize_titles_creating_tags (db runtime) fresh_uuid uuid titles

let search runtime query =
  match runtime.search_index with
  | Some search_index ->
    if (state runtime).search_rebuild_failed then
      runtime.state := {!(runtime.state) with search_rebuild_failed = false};
    (try
       let hits = Index.search_hits 100 search_index (db runtime) query in
       prerr_endline
         (Printf.sprintf
            "LOGSEQ_SEARCH_INDEX_QUERY query=%S fresh=%b hits=%d" query
            (state runtime).search_index_is_fresh
            (List.length hits));
       hits
     with error ->
       prerr_endline
         (Printf.sprintf
            "LOGSEQ_SEARCH_INDEX_ERROR stage=query query=%S error=%s"
            query (Printexc.to_string error));
       [])
  | None -> []

let search_page runtime ?journal_day ~offset ~limit query =
  match runtime.search_index with
  | None ->
    let journal = if offset = 0 && limit > 0 then Option.bind journal_day (Index.journal_search_hit (db runtime)) else None in
    Option.to_list journal, false
  | Some index ->
    if (state runtime).search_rebuild_failed then
      runtime.state := {!(runtime.state) with search_rebuild_failed = false};
    try Index.search_hits_page ?journal_day ~offset ~limit index (db runtime) query
    with error -> search_error "page" error; [], false
