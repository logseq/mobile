module Runtime = Graph_runtime
module Assets = Asset_files
module Read = Graph_read
module Sync = Sync_session
module Checkpoint = Sync_checkpoint
module Store = Graph_store
module Payload = Mobile_payload
module Ds = Datascript

type graph_crypto =
  { require_key : string -> (unit, string) result
  ; encrypt_title : string -> string -> (string, string) result
  ; decrypt_title : string -> string -> (string, string) result
  }

type mobile_graph_runtime =
  { mutable conn : Ds.conn
  ; mutable store_scope : Store.connection_scope
  ; state : Sync.sync_session_state
  ; checkpoint_path : string
  ; graph_id : string
  ; e2ee : bool
  ; read_runtime : Runtime.graph_runtime
  }

type mobile_graph =
  { crypto : graph_crypto
  ; creator : Created_by.identity option ref
  ; current : mobile_graph_runtime option ref
  }

let create crypto = { crypto; creator = ref None; current = ref None }

let configure_identity host token = host.creator := Created_by.of_token token

let resolve_asset_path ?(migrate = true) (host : mobile_graph) source_path =
  match !(host.current) with
  | Some opened ->
    Assets.resolve_legacy_path ~migrate (Some opened.checkpoint_path) opened.graph_id source_path
  | None -> source_path

let import_asset_file (host : mobile_graph) uuid source_path =
  match !(host.current) with
  | Some opened -> Assets.import_file (Some opened.checkpoint_path) opened.graph_id uuid source_path
  | None -> Error "Open a graph before importing an asset"

let sync_cursor (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Some (Sync.applied_server_t opened.state)
  | None -> None

let large_title_attr = "logseq.property.sync/large-title-object"

let title_asset db eid value =
  match value with
  | Ds.Map fields ->
    let field key = List.assoc_opt (Ds.Keyword key) fields in
    (match field "asset-uuid", field "asset-type", Read.value db eid "block/title" with
     | Some (Ds.String asset), Some (Ds.String "txt"), (None | Some (Ds.String ""))
       when Ref_text.is_uuid asset -> Some asset
     | _ -> None)
  | _ -> None

let restore_title host opened (d : Ds.datom) uuid body =
  let ( let* ) = Result.bind in
  let db = Ds.conn_db opened.conn in
  (* The graph, title or reference can change while the native host downloads. *)
  if not (Option.exists ((==) opened) !(host.current)
          && Read.uuid_for_eid db d.e = Some uuid
          && Read.value db d.e large_title_attr = Some d.v
          && Option.is_some (title_asset db d.e d.v))
  then Ok ()
  else
    let* title = if opened.e2ee then host.crypto.decrypt_title opened.graph_id body else Ok body in
    if title = "" then Error "Empty large block download"
    else begin
      let entity = Ds.Entity_id d.e in
      ignore (Ds.transact_conn opened.conn
        [ Ds.Add (entity, "block/title", Ds.String title);
          Ds.Retract (entity, large_title_attr, Some d.v) ]);
      Runtime.rebase ~changed_attributes:["block/title"] opened.read_runtime
        (Sync.applied_server_t opened.state) [] [uuid];
      Ok ()
    end

(* Desktop sends an empty title plus a text asset. Use the indexed references
   as the durable queue, including after snapshot import or an interrupted pull. *)
let pending_titles (host : mobile_graph) graph_id =
  match !(host.current) with
  | Some opened when opened.graph_id = graph_id ->
    let db = Ds.conn_db opened.conn in
    Ds.Db.datoms db Ds.Aevt ~a:large_title_attr ()
    |> Seq.filter_map (fun (d : Ds.datom) ->
      match title_asset db d.e d.v, Read.uuid_for_eid db d.e with
      | Some asset_uuid, Some uuid ->
        Some { Session_types.asset_uuid; restore = restore_title host opened d uuid }
      | _ -> None)
    |> List.of_seq
  | _ -> []

let projected_db (host : mobile_graph) =
  Option.map (fun opened -> Runtime.db opened.read_runtime) !(host.current)

let authoritative_db (host : mobile_graph) =
  Option.map (fun opened -> Ds.conn_db opened.conn) !(host.current)

let blocks (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Some (Runtime.blocks opened.read_runtime)
  | None -> None

let empty_journals (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Runtime.empty_journals opened.read_runtime
  | None -> []

let authoritative_blocks (host : mobile_graph) uuids =
  match !(host.current) with
  | Some opened ->
    let db = Ds.conn_db opened.conn in
    Some (List.filter_map (fun uuid ->
      Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (fun eid ->
        if Read.page_is_hidden db eid then None
        else Read.block ~with_breadcrumbs:false (fun value -> Ok value) db eid)) uuids)
  | None -> None

let sidebar_pages (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Some (Runtime.sidebar_pages opened.read_runtime)
  | None -> None

let tag_pages (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Some (Runtime.tag_pages opened.read_runtime)
  | None -> None

let node_is_tag (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Runtime.node_is_tag opened.read_runtime uuid
  | None -> false

let node_is_property (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Runtime.node_is_property opened.read_runtime uuid
  | None -> false

let blocks_for_page (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Some (Runtime.blocks_for_page opened.read_runtime uuid)
  | None -> None

let node_icon (host : mobile_graph) uuid =
  Option.bind !(host.current) (fun opened -> Graph_read.node_icon (Runtime.db opened.read_runtime) uuid)

let node_destination (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Runtime.node_destination opened.read_runtime uuid
  | None -> None

let objects_for_tag (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Some (Runtime.objects_for_tag opened.read_runtime uuid)
  | None -> None

let references_for_node (host : mobile_graph) uuid =
  match !(host.current) with
  | Some opened -> Some (Runtime.references_for_node opened.read_runtime uuid)
  | None -> None

let normalize_titles (host : mobile_graph) uuid titles =
  match !(host.current) with
  | Some opened -> Runtime.normalize_titles opened.read_runtime uuid titles
  | None -> (titles, [])

let search (host : mobile_graph) query =
  match !(host.current) with
  | Some opened -> Runtime.search opened.read_runtime query
  | None -> []

let pending_search_index (host : mobile_graph) =
  match !(host.current) with
  | Some opened when Runtime.search_index_pending opened.read_runtime -> Some opened.graph_id
  | _ -> None

let maintain_search_index (host : mobile_graph) graph_id =
  match !(host.current) with
  | Some opened when opened.graph_id = graph_id ->
    Runtime.refresh_search opened.read_runtime;
    (Runtime.state opened.read_runtime).search_index_is_fresh
  | _ -> false

let due_flashcards (host : mobile_graph) now =
  match !(host.current) with
  | Some opened -> Runtime.due_flashcards opened.read_runtime now
  | None -> []

let review_flashcard (host : mobile_graph) uuid rating now operation_id =
  match !(host.current) with
  | Some opened ->
    Runtime.review_flashcard opened.read_runtime uuid rating now
      operation_id
  | None -> Error "graph runtime is not open"

let set_page_favorite (host : mobile_graph) uuid favorite operation_id now =
  match !(host.current) with
  | Some opened ->
    Runtime.set_page_favorite opened.read_runtime uuid favorite
      operation_id now
  | None -> Error "graph runtime is not open"

let delete_page (host : mobile_graph) uuid operation_id now =
  match !(host.current) with
  | Some opened ->
    Runtime.delete_page opened.read_runtime uuid operation_id now
  | None -> Error "graph runtime is not open"

let load_older_journals (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Runtime.load_older_journals opened.read_runtime
  | None -> ()

let has_older_journals (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Runtime.has_older_journals opened.read_runtime
  | None -> false

let journal_page_uuid (host : mobile_graph) day =
  match !(host.current) with
  | Some opened -> Runtime.journal_page_uuid opened.read_runtime day
  | None -> None

let stage ?journal_tasks (host : mobile_graph) operation =
  match !(host.current) with
  | Some opened -> Runtime.stage ?journal_tasks opened.read_runtime operation
  | None -> Error "graph runtime is not open"

let prepare_sync (host : mobile_graph) operation =
  match !(host.current) with
  | Some opened -> Runtime.prepare_sync opened.read_runtime operation
  | None -> Error "graph runtime is not open"

let pending_operations (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Runtime.pending_operations opened.read_runtime
  | None -> []

let prepare_sync_batch (host : mobile_graph) operations =
  match !(host.current) with
  | Some opened -> Runtime.prepare_sync_batch opened.read_runtime operations
  | None -> [Error "graph runtime is not open"]

let record_sync_failure (host : mobile_graph) ~semantic operation_id message =
  match !(host.current) with
  | Some opened ->
    let path = opened.read_runtime.path in
    let message = if semantic && Graph_sqlite.pending_tx path operation_id = None then None else message in
    Graph_sqlite.record_sync_failure path operation_id message
  | None -> ()

let sync_error (host : mobile_graph) =
  match !(host.current) with
  | None -> None
  | Some opened ->
    let path = opened.read_runtime.path in
    let pending = Pending_ops.list path in
    let pending_assets = Hashtbl.create (List.length pending) in
    List.iter (fun (operation : Pending_ops.pending_operation) -> match operation.intent with
      | Pending_ops.Create_asset asset -> Hashtbl.replace pending_assets asset.uuid ()
      | _ -> ()) pending;
    let title_downloads = lazy (
      pending_titles host opened.graph_id |> List.to_seq
      |> Seq.map (fun (item : Session_types.title_download) -> "title/" ^ item.asset_uuid, ())
      |> Hashtbl.of_seq) in
    let recorded = Graph_sqlite.sync_failures path |> List.filter (fun (id, _) ->
      let obsolete_title = String.starts_with ~prefix:"title/" id &&
        not (Hashtbl.mem (Lazy.force title_downloads) id) in
      let pending_asset = Hashtbl.mem pending_assets id in
      let confirmed_asset = Ref_text.is_uuid id &&
        match Ds.entid (Ds.conn_db opened.conn) "block/uuid" (Ds.Uuid id) with
        | Some eid -> Read.value (Ds.conn_db opened.conn) eid "logseq.property.asset/type" <> None
        | None -> false in
      if obsolete_title || (confirmed_asset && not pending_asset) then begin
        Graph_sqlite.record_sync_failure path id None;
        false
      end else true) in
    let recorded_ids = Hashtbl.create (List.length recorded) in
    List.iter (fun (id, _) -> Hashtbl.replace recorded_ids id ()) recorded;
    let conflicts = List.filter_map (fun (operation : Pending_ops.pending_operation) ->
      match operation.state with
      | Pending_ops.Conflicted reason when not (Hashtbl.mem recorded_ids operation.operation_id) ->
        Some (Pending_ops.outliner_op operation.intent ^ " (" ^ operation.operation_id ^ "): " ^ reason)
      | _ -> None) (Pending_ops.list path) in
    match List.map snd recorded @ conflicts with
    | [] -> None
    | messages -> Some (String.concat "\n\n" messages)

let report_open started stage =
  Metric_log.line
    ("LOGSEQ_GRAPH_OPEN_METRIC stage=" ^ stage
     ^ Printf.sprintf " elapsed_ms=%.3f"
         ((Unix.gettimeofday () -. started) *. 1000.0))

let open_paths (host : mobile_graph) graph_id active_path checkpoint_path
    e2ee =
  let started = Unix.gettimeofday () in
  let ( let* ) = Result.bind in
  let* () =
    App_migrations.migrate_graph_checkpoint ~graph_id ~active_path
      ~legacy_checkpoint_path:checkpoint_path ()
  in
  let* saved = Sync_checkpoint_store.read_path active_path in
  report_open started "checkpoint_loaded";
  let* saved =
    match saved with
    | Some saved ->
      if saved.graph_id = graph_id then Ok saved
      else Error "graph checkpoint belongs to another graph"
    | None -> Error "graph checkpoint is missing"
  in
  let* conn, store_scope = Store.restore_conn_with_scope active_path in
  report_open started "connection_restored";
  let* () =
    if e2ee then (host.crypto.require_key) graph_id else Ok ()
  in
  report_open started "encryption_ready";
  let state =
    Sync.create_state graph_id saved.schema_version saved.applied_server_t
  in
  let options =
    {
      Runtime.default_options with
      search_index_path =
        Some
          (Filename.concat
             (Filename.dirname active_path)
             "search/db.sqlite");
      auto_create_today = true;
      current_creator = (fun () -> !(host.creator));
    }
  in
  let options =
    if e2ee then
      {
        options with
        Runtime.encrypt_title = host.crypto.encrypt_title graph_id;
      }
    else options
  in
  let read_runtime =
    Runtime.create active_path saved.applied_server_t conn options
  in
  report_open started "runtime_created";
  host.current :=
    Some
      {
        conn;
        store_scope;
        state;
        checkpoint_path;
        graph_id;
        e2ee;
        read_runtime;
      };
  report_open started "complete";
  Ok ()

let open_graph (host : mobile_graph) body =
  try
    let ( let* ) = Result.bind in
    let* request = Payload.decode_open body in
    open_paths host request.graph_id request.active_path
      request.checkpoint_path request.e2ee
  with error -> Error (Printexc.to_string error)

let import_snapshot (host : mobile_graph) body =
  try
    let ( let* ) = Result.bind in
    let* request = Payload.decode_import body in
    let* metadata = Sync.decode_snapshot_metadata request.metadata_body in
    let* _ =
      Sync.import_snapshot_file
        (if request.e2ee then Some (host.crypto.decrypt_title request.graph_id)
         else None)
        request.graph_id request.active_path request.checkpoint_path
        metadata request.download_path
    in
    open_paths host request.graph_id request.active_path
      request.checkpoint_path request.e2ee
  with error -> Error (Printexc.to_string error)

let apply_sync_event ?journal_tasks (host : mobile_graph) body =
  let ( let* ) = Result.bind in
  let* journal = Journal_sync.decode body in
  match !(host.current) with
  | None -> Error "graph runtime is not open"
  | Some opened when Option.fold ~none:false ~some:(fun id -> id <> opened.graph_id) journal.graph_id ->
    Error "journal belongs to another graph"
  | Some opened ->
    let local_t = Sync.applied_server_t opened.state in
    let decrypt =
      if opened.e2ee then host.crypto.decrypt_title opened.graph_id
      else fun value -> Ok value
    in
    let* report, applied =
      Journal_sync.plan decrypt opened.conn local_t journal
    in
    (match report with
     | None -> Ok ()
     | Some report ->
       let checkpoint =
         Checkpoint.create opened.graph_id opened.state.schema_version journal.t
       in
       let* () =
         match
           Store.commit_report_with_checkpoint opened.store_scope opened.conn
             opened.read_runtime.path report checkpoint
         with
         | Ok () -> Ok ()
         | Error message ->
           (match
              Store.restore_conn_with_scope opened.read_runtime.path
            with
            | Ok (conn, store_scope) ->
              opened.conn <- conn;
              opened.store_scope <- store_scope;
              opened.read_runtime.conn <- conn
            | Error _ -> ());
           Error message
       in
       opened.state.applied_server_t := journal.t;
       let agenda_update = Option.map (fun cache -> cache, applied) journal_tasks in
       Runtime.rebase ?agenda_update ~changed_attributes:applied.changed_attributes
         opened.read_runtime journal.t applied.operation_ids applied.changed_uuids;
       Ok ())

let search_page host ?journal_day ~offset ~limit query =
  match !(host.current) with
  | Some opened -> Runtime.search_page opened.read_runtime ?journal_day ~offset ~limit query
  | None -> [], false
