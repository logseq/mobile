type env =
  { active_path : string
  ; legacy_checkpoint_path : string
  ; graph_id : string
  }

let checkpoint_migration = "mobile-sync-checkpoint-sqlite"

let remove_legacy path =
  try
    Unix.unlink path;
    Ok ()
  with
  | Unix.Unix_error (Unix.ENOENT, _, _) -> Ok ()
  | Unix.Unix_error (error, _, _) ->
    Error ("remove legacy sync checkpoint: " ^ Unix.error_message error)
  | error -> Error ("remove legacy sync checkpoint: " ^ Printexc.to_string error)

let regular_file path =
  try (Unix.lstat path).Unix.st_kind = Unix.S_REG
  with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> false

let migrate_checkpoint env =
  let ( let* ) = Result.bind in
  let* stored = Sync_checkpoint_store.read_path env.active_path in
  let* () =
    match stored with
    | Some checkpoint when checkpoint.Sync_checkpoint.graph_id <> env.graph_id
      ->
      Error "graph checkpoint belongs to another graph"
    | _ -> Ok ()
  in
  let legacy_exists = Sys.file_exists env.legacy_checkpoint_path in
  match stored with
  | Some _ ->
    (* Valid SQLite state is authoritative. Leftover legacy bytes, even
       malformed ones, are stale and never parsed or allowed to overwrite it. *)
    if regular_file env.legacy_checkpoint_path then
      remove_legacy env.legacy_checkpoint_path
    else Ok ()
  | None ->
    let* legacy =
      if legacy_exists then
        Sync_checkpoint.load_checkpoint env.legacy_checkpoint_path
      else Ok None
    in
    match legacy with
    | None -> Ok ()
    | Some checkpoint ->
      if checkpoint.Sync_checkpoint.graph_id <> env.graph_id then
        Error "graph checkpoint belongs to another graph"
      else if not (Sys.file_exists env.active_path) then
        Error "graph database is missing for legacy sync checkpoint"
      else
        let* () =
          Sync_checkpoint_store.write_path env.active_path checkpoint
        in
        remove_legacy env.legacy_checkpoint_path

let steps : env Named_migrations.migration list =
  [
    {
      Named_migrations.name = checkpoint_migration;
      run = migrate_checkpoint;
    };
  ]

let message = function
  | Named_migrations.Invalid_name name ->
    "invalid graph migration name: " ^ name
  | Duplicate_name name -> "duplicate graph migration: " ^ name
  | Storage_error message -> "graph migration storage: " ^ message
  | Migration_failed { name; message } ->
    ignore name;
    message

let ledger_path active_path =
  let directory = Filename.dirname active_path in
  let basename = Filename.basename active_path in
  let name =
    if basename = "graph.sqlite" then "migration.sqlite"
    else basename ^ ".migration.sqlite"
  in
  Filename.concat directory name

let run ~active_path ~legacy_checkpoint_path ~graph_id =
  let stored =
    match Sync_checkpoint_store.read_path active_path with
    | Ok (Some _) -> true
    | Ok None -> false
    | Error _ -> true
  in
  if not (Sys.file_exists legacy_checkpoint_path || stored) then Ok ()
  else
    let env = { active_path; legacy_checkpoint_path; graph_id } in
    (match
       Named_migrations.run ~path:(ledger_path active_path) ~env steps
     with
     | Error error -> Error (message error)
     | Ok () ->
       (* Valid SQLite state is authoritative even when an already-recorded
          migration no longer invokes its callback. Best-effort removal keeps
          stale legacy bytes from accumulating after resets/restarts. *)
       (match Sync_checkpoint_store.read_path active_path with
        | Ok (Some checkpoint) when checkpoint.graph_id = graph_id ->
          if regular_file legacy_checkpoint_path then
            ignore (remove_legacy legacy_checkpoint_path);
          Ok ()
        | _ -> Ok ()))
