(** SQLite persistence for the per-graph sync checkpoint. *)

type checkpoint_import =
  | Existing of Sync_checkpoint.sync_checkpoint
  | Imported

type read_error =
  | Corrupt_database of Sqlite3.Rc.t * string
  | Read_failure of string

val read_error_message : read_error -> string
val ensure_schema : Sqlite3.db -> (unit, string) result
val read_database :
  Sqlite3.db -> (Sync_checkpoint.sync_checkpoint option, string) result
val read_path :
  string -> (Sync_checkpoint.sync_checkpoint option, string) result
(* Like [read_path], but classifies SQLite [CORRUPT] and [NOTADB] failures as
   [Corrupt_database] instead of hiding them in a message. Other I/O, lock,
   and schema failures remain [Read_failure]. *)
val read_path_typed :
  string -> (Sync_checkpoint.sync_checkpoint option, read_error) result
val write_database :
  Sqlite3.db -> Sync_checkpoint.sync_checkpoint -> (unit, string) result

val import_path_if_absent :
  string ->
  Sync_checkpoint.sync_checkpoint ->
  (checkpoint_import, string) result
(** Insert the checkpoint only when no sync_meta row exists yet. The check and
    insert run in one graph write transaction, so a concurrently advanced row
    is returned as [Existing] and never overwritten. Opens an existing file
    without creating one. *)
