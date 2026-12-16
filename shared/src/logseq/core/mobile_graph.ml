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
  { conn : Ds.conn
    (* Connection at open time. A local commit rollback may replace
       [read_runtime.conn]; always read and write through [read_runtime]. *)
  ; state : Sync.sync_session_state
  ; checkpoint_path : string
  ; graph_id : string
  ; e2ee : bool
  ; mutable markdown_mirror : Markdown_mirror.t
  ; read_runtime : Runtime.graph_runtime
  }

type mobile_graph =
  { crypto : graph_crypto
  ; creator : Created_by.identity option ref
  ; on_authoritative_commit :
      (graph_id:string -> before:Ds.db -> after:Ds.db -> Ds.datom list -> unit) option ref
  ; current : mobile_graph_runtime option ref
  }

let create crypto =
  { crypto; creator = ref None; on_authoritative_commit = ref None; current = ref None }

let set_on_authoritative_commit host hook = host.on_authoritative_commit := hook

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

let projected_db (host : mobile_graph) =
  Option.map (fun opened -> Runtime.db opened.read_runtime) !(host.current)

let authoritative_db (host : mobile_graph) =
  Option.map (fun opened -> Ds.conn_db opened.read_runtime.conn) !(host.current)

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
    let db = Ds.conn_db opened.read_runtime.conn in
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

let collect_local_garbage ?force (host : mobile_graph) =
  match !(host.current) with
  | Some opened -> Runtime.collect_local_garbage ?force opened.read_runtime
  | None -> false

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
    let recorded = Graph_sqlite.sync_failures path |> List.filter (fun (id, _) ->
      let pending_asset = Hashtbl.mem pending_assets id in
      let confirmed_asset = match Ds.entid (Ds.conn_db opened.read_runtime.conn) "block/uuid" (Ds.Uuid id) with
        | Some eid -> Read.value (Ds.conn_db opened.read_runtime.conn) eid "logseq.property.asset/type" <> None
        | None -> false in
      if confirmed_asset && not pending_asset then begin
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

let graph_is_local_only db =
  match Ds.entid db "db/ident" (Ds.Keyword "logseq.kv/graph-remote?") with
  | Some eid -> Read.value db eid "kv/value" = Some (Ds.Bool false)
  | None -> false

let graph_runtime_is_local_only (host : mobile_graph) graph_id =
  match !(host.current) with
  | Some opened when opened.graph_id = graph_id ->
    opened.read_runtime.commit_locally
  | _ -> false

let open_paths (host : mobile_graph) graph_id active_path checkpoint_path
    e2ee =
  let started = Unix.gettimeofday () in
  let ( let* ) = Result.bind in
  let* saved = Checkpoint.load_checkpoint checkpoint_path in
  report_open started "checkpoint_loaded";
  let* saved =
    match saved with
    | Some saved ->
      if saved.graph_id = graph_id then Ok saved
      else Error "graph checkpoint belongs to another graph"
    | None -> Error "graph checkpoint is missing"
  in
  let* conn = Store.restore_conn active_path in
  report_open started "connection_restored";
  let local_only = graph_is_local_only (Ds.conn_db conn) in
  let* () =
    if e2ee then (host.crypto.require_key) graph_id else Ok ()
  in
  report_open started "encryption_ready";
  let state =
    Sync.create_state graph_id saved.schema_version saved.applied_server_t
  in
  let markdown_mirror = Markdown_mirror.create (Filename.dirname active_path) in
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
      commit_locally = local_only;
      on_authoritative_commit =
        Some
          (fun ~before ~after tx_data ->
            if local_only && not e2ee then (
              let mirror = match !(host.current) with
                | Some current when current.graph_id = graph_id -> current.markdown_mirror
                | _ -> markdown_mirror in
              Markdown_mirror.mark_changed mirror ~before ~after tx_data);
            Option.iter
              (fun hook -> hook ~graph_id ~before ~after tx_data)
              !(host.on_authoritative_commit));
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
        state;
        checkpoint_path;
        graph_id;
        e2ee;
        markdown_mirror;
        read_runtime;
      };
  report_open started "complete";
  Ok ()

let graph_metadata_name db =
  match Ds.entid db "db/ident" (Ds.Keyword "logseq.kv/graph-name") with
  | Some eid ->
    (match Read.value db eid "kv/value" with
     | Some (Ds.String value) when not (String_kit.is_blank value) ->
       Some (String.trim value)
     | _ -> None)
  | None -> None

let graph_name_from_directory dir_name graph_id =
  let encoded_id = Api.url_encode graph_id in
  let strip_suffix suffix value =
    if String_kit.ends_with ~suffix value then
      Some (String.sub value 0 (String.length value - String.length suffix))
    else None
  in
  let raw =
    match strip_suffix ("-" ^ encoded_id) dir_name with
    | Some prefix -> prefix
    | None ->
      (match strip_suffix (" - " ^ encoded_id) dir_name with
       | Some prefix -> prefix
       | None ->
         (match strip_suffix ("-" ^ graph_id) dir_name with
          | Some prefix -> prefix
          | None ->
            (match strip_suffix (" - " ^ graph_id) dir_name with
             | Some prefix -> prefix
             | None -> if dir_name = graph_id || dir_name = encoded_id then "" else dir_name)))
  in
  let cleaned =
    String.trim (String.map (fun ch -> if ch = '_' then ' ' else ch) raw)
  in
  if cleaned = "" then "Graph" else cleaned

let create_local_graph body =
  let cleanup active_path =
    let staging = Store.staging_path active_path in
    try if Sys.file_exists staging then Sys.remove staging with _ -> ()
  in
  try
    let ( let* ) = Result.bind in
    let* request = Payload.decode_create_local body in
    let* () =
      if Ref_text.is_uuid request.graph_id then Ok ()
      else Error "createLocalGraph requires a valid UUID graphId"
    in
    let* () =
      if String_kit.is_blank request.name then Error "Enter a graph name"
      else Ok ()
    in
    let* () =
      if Sys.file_exists request.active_path then
        Error "A graph database already exists at the target path"
      else Ok ()
    in
    let persist () =
      let* db =
        Graph_bootstrap.database ~remote:false request.graph_id false
          (fun value -> Ok value)
      in
      let* rows = Graph_bootstrap.snapshot_rows db in
      let* () = Store.begin_import request.active_path in
      let* () = Store.append_rows request.active_path rows in
      let* () = Store.activate request.active_path in
      let* () =
        Checkpoint.save_checkpoint_atomic request.checkpoint_path
          (Checkpoint.create request.graph_id Graph_bootstrap.schema_version 0)
      in
      Ok (request.graph_id, request.name, Graph_bootstrap.schema_version)
    in
    match persist () with
    | Ok _ as ok -> ok
    | Error _ as err ->
      cleanup request.active_path;
      err
  with error -> Error (Printexc.to_string error)

let recover_local_graphs graphs_dir known_ids =
  if not (Sys.file_exists graphs_dir) || not (Sys.is_directory graphs_dir) then ([], [])
  else
    let known = Hashtbl.create (List.length known_ids + 8) in
    List.iter (fun id -> Hashtbl.replace known id ()) known_ids;
    let entries = try Array.to_list (Sys.readdir graphs_dir) with _ -> [] in
    let recovered = ref [] in
    let non_local = ref [] in
    entries
    |> List.sort String.compare
    |> List.iter (fun dir_name ->
      let dir_path = Filename.concat graphs_dir dir_name in
      let active_path = Filename.concat dir_path "graph.sqlite" in
      let checkpoint_path = Filename.concat dir_path "sync.checkpoint" in
      if
        (try Sys.is_directory dir_path with _ -> false)
        && Sys.file_exists active_path
        && Sys.file_exists checkpoint_path
      then
        match Checkpoint.load_checkpoint checkpoint_path with
        | Ok (Some checkpoint) when not (Hashtbl.mem known checkpoint.graph_id) ->
          Hashtbl.replace known checkpoint.graph_id ();
          if checkpoint.applied_server_t <> 0 then
            (* Synced remote graphs with a server cursor cannot be local-only;
               skip opening graph.sqlite completely. *)
            non_local := checkpoint.graph_id :: !non_local
          else
            (match Store.restore_db active_path with
             | Ok db when graph_is_local_only db ->
               let name =
                 match graph_metadata_name db with
                 | Some name -> name
                 | None -> graph_name_from_directory dir_name checkpoint.graph_id
               in
               recovered :=
                 {
                   Api.id = checkpoint.graph_id;
                   name;
                   schema_version = Some checkpoint.schema_version;
                   role = None;
                   e2ee = false;
                   ready = true;
                   origin = Api.Local;
                 }
                 :: !recovered
             | Ok _ -> non_local := checkpoint.graph_id :: !non_local
             | Error _ -> ())
        | _ -> ());
    (List.rev !recovered, List.rev !non_local)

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
    (* A server snapshot must never replace a graph that only lives on this
       device, even if a catalog entry with the same id claims otherwise. *)
    let* () =
      if Sys.file_exists request.active_path then
        match Store.restore_db request.active_path with
        | Ok db when graph_is_local_only db ->
          Error "local graphs cannot be replaced by a server snapshot"
        | _ -> Ok ()
      else Ok ()
    in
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
  | Some opened when opened.read_runtime.commit_locally ->
    Error "local graphs do not accept sync events"
  | Some opened ->
    let local_t = Sync.applied_server_t opened.state in
    let* applied = Journal_sync.apply
        (if opened.e2ee then host.crypto.decrypt_title opened.graph_id else fun value -> Ok value)
        opened.read_runtime.conn local_t journal in
    if journal.t <= local_t then Ok ()
    else
      let* () = Checkpoint.save_checkpoint_atomic opened.checkpoint_path
          (Checkpoint.create opened.graph_id opened.state.schema_version journal.t) in
      opened.state.applied_server_t := journal.t;
      let agenda_update = Option.map (fun cache -> cache, applied) journal_tasks in
      Runtime.rebase ?agenda_update ~changed_attributes:applied.changed_attributes
        opened.read_runtime journal.t applied.operation_ids applied.changed_uuids;
      Ok ()

let search_page host ?journal_day ~offset ~limit query =
  match !(host.current) with
  | Some opened -> Runtime.search_page opened.read_runtime ?journal_day ~offset ~limit query
  | None -> [], false

let flush_markdown_mirror host ~force ~mirror_root ~asset_path =
  match !(host.current) with
  | None -> Error "Open a local graph before exporting Markdown"
  | Some opened when opened.e2ee || not (graph_is_local_only (Ds.conn_db opened.read_runtime.conn)) ->
    Error "Markdown history is available for local graphs"
  | Some opened ->
    let desired = match mirror_root with Some root -> Filename.concat (Filename.concat root (Api.url_encode opened.graph_id)) "markdown"
      | None -> Filename.concat (Filename.dirname opened.read_runtime.path) "mirror/markdown" in
    if (Markdown_mirror.current_path opened.markdown_mirror) <> desired then
      opened.markdown_mirror <- Markdown_mirror.create ?mirror_root ~graph_id:opened.graph_id (Filename.dirname opened.read_runtime.path);
    Markdown_mirror.flush ~force ~asset_path opened.markdown_mirror
      (Ds.conn_db opened.read_runtime.conn) |> Result.map (fun report -> opened.graph_id,report)

let acknowledge_markdown_mirror host ~graph_id ~revision =
  match !(host.current) with
  | Some opened when opened.graph_id = graph_id ->
    (try Markdown_mirror.acknowledge opened.markdown_mirror ~revision; Ok () with exn -> Error (Printexc.to_string exn))
  | _ -> Error "The active graph changed before history acknowledgement"
