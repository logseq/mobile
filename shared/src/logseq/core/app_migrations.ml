type env =
  { application_support_directory : string
  ; graphs_directory : string
  }

let checkpoint_migration = "mobile-sync-checkpoint-sqlite"

let graphs_directory ~application_support_directory =
  Filename.concat application_support_directory "graphs"

let migration_database_path ~application_support_directory =
  Filename.concat application_support_directory "migration.sqlite"

let remove_legacy path =
  try
    Unix.unlink path;
    Ok ()
  with
  | Unix.Unix_error (Unix.ENOENT, _, _) -> Ok ()
  | Unix.Unix_error (error, _, _) ->
    Error ("remove legacy sync checkpoint: " ^ Unix.error_message error)
  | error -> Error ("remove legacy sync checkpoint: " ^ Printexc.to_string error)

let lstat_kind path =
  try Some (Unix.lstat path).Unix.st_kind
  with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> None

let regular_file path = lstat_kind path = Some Unix.S_REG
let regular_directory path = lstat_kind path = Some Unix.S_DIR

let validate_graph_id expected checkpoint =
  match expected with
  | Some graph_id when checkpoint.Sync_checkpoint.graph_id <> graph_id ->
    Error "graph checkpoint belongs to another graph"
  | _ -> Ok ()

let read_legacy ?(skip_invalid = false) path =
  if not (regular_file path) then Ok None
  else
    match Sync_checkpoint.load_checkpoint path with
    | Ok value -> Ok value
    | Error message
      when skip_invalid
           && not (String.starts_with ~prefix:"read checkpoint " message) ->
      (* A malformed legacy payload is left in place for an explicit
         per-graph error on open, without blocking other graphs. I/O errors
         keep the migration unrecorded so the next startup retries. *)
      Ok None
    | Error message -> Error message

let migrate_graph_checkpoint ?graph_id ?(skip_invalid_legacy = false)
    ~active_path ~legacy_checkpoint_path () =
  let ( let* ) = Result.bind in
  if not (regular_file legacy_checkpoint_path) then Ok ()
  else if not (regular_file active_path) then
    let* legacy =
      read_legacy ~skip_invalid:skip_invalid_legacy legacy_checkpoint_path
    in
    match legacy with
    | None -> Ok ()
    | Some checkpoint ->
      let* () = validate_graph_id graph_id checkpoint in
      Error "graph database is missing for legacy sync checkpoint"
  else
    match Sync_checkpoint_store.read_path_typed active_path with
    | Error (Sync_checkpoint_store.Corrupt_database _)
      when skip_invalid_legacy ->
      (* Preserve the corrupt database and legacy checkpoint untouched. An
         explicit graph open reports the error, and a repaired database retries
         this import lazily. Real I/O, lock and schema failures still abort. *)
      Ok ()
    | stored ->
      let* stored =
        stored
        |> Result.map_error Sync_checkpoint_store.read_error_message
      in
      (match stored with
       | Some checkpoint ->
         (* Valid SQLite state is authoritative. Leftover legacy bytes, even
            malformed ones, are stale and never parsed or allowed to overwrite it. *)
         let* () = validate_graph_id graph_id checkpoint in
         remove_legacy legacy_checkpoint_path
       | None ->
         let* legacy =
           read_legacy ~skip_invalid:skip_invalid_legacy legacy_checkpoint_path
         in
         (match legacy with
          | None -> Ok ()
          | Some checkpoint ->
            let* () = validate_graph_id graph_id checkpoint in
            if not (regular_file active_path) then
              Error "graph database is missing for legacy sync checkpoint"
            else
              let* imported =
                Sync_checkpoint_store.import_path_if_absent active_path
                  checkpoint
              in
              let* () =
                match imported with
                | Sync_checkpoint_store.Existing stored ->
                  validate_graph_id graph_id stored
                | Sync_checkpoint_store.Imported -> Ok ()
              in
              remove_legacy legacy_checkpoint_path))

let graph_directories graphs_directory =
  if not (regular_directory graphs_directory) then Ok []
  else
    try
      Sys.readdir graphs_directory |> Array.to_list
      |> List.sort String.compare
      |> List.filter_map (fun name ->
             if name = "." || name = ".." then None
             else
               let directory = Filename.concat graphs_directory name in
               if regular_directory directory then Some directory else None)
      |> fun directories -> Ok directories
    with Sys_error message ->
      Error ("read graphs directory: " ^ message)

let migrate_graphs graphs_directory =
  let ( let* ) = Result.bind in
  let* directories = graph_directories graphs_directory in
  List.fold_left
    (fun result directory ->
      let* () = result in
      let active_path = Filename.concat directory "graph.sqlite" in
      let legacy_checkpoint_path =
        Filename.concat directory "sync.checkpoint"
      in
      if regular_file active_path && regular_file legacy_checkpoint_path then
        migrate_graph_checkpoint ~skip_invalid_legacy:true ~active_path
          ~legacy_checkpoint_path ()
      else Ok ())
    (Ok ()) directories

let registry : env Named_migrations.migration list =
  [
    {
      Named_migrations.name = checkpoint_migration;
      run = (fun env -> migrate_graphs env.graphs_directory);
    };
  ]

let migration_error = function
  | Named_migrations.Invalid_name name ->
    "Invalid migration name: " ^ name
  | Duplicate_name name -> "Duplicate migration name: " ^ name
  | Storage_error message -> "Migration ledger failed: " ^ message
  | Migration_failed { name; message } ->
    "Migration failed (" ^ name ^ "): " ^ message

let prepare_ledger_path path =
  try
    let fd = Unix.openfile path [ Unix.O_RDWR; Unix.O_CREAT ] 0o600 in
    Unix.close fd;
    Unix.chmod path 0o600;
    Ok ()
  with exn -> Error (Printexc.to_string exn)

let run_steps ~application_support_directory steps =
  let ledger = migration_database_path ~application_support_directory in
  if application_support_directory = ""
     || String.contains application_support_directory '\000'
  then
    Error
      (migration_error
         (Named_migrations.Storage_error
            "Invalid application support directory"))
  else
    match prepare_ledger_path ledger with
    | Error message ->
      Error
        (migration_error (Named_migrations.Storage_error message))
    | Ok () ->
      let env =
        {
          application_support_directory;
          graphs_directory =
            graphs_directory ~application_support_directory;
        }
      in
      Named_migrations.run ~path:ledger ~env steps
      |> Result.map_error migration_error

let run ~application_support_directory =
  run_steps ~application_support_directory registry
