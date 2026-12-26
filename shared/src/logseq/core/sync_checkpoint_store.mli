(** SQLite persistence for the per-graph sync checkpoint. *)

val ensure_schema : Sqlite3.db -> (unit, string) result
val read_database :
  Sqlite3.db -> (Sync_checkpoint.sync_checkpoint option, string) result
val read_path :
  string -> (Sync_checkpoint.sync_checkpoint option, string) result
val write_database :
  Sqlite3.db -> Sync_checkpoint.sync_checkpoint -> (unit, string) result
val write_path :
  string -> Sync_checkpoint.sync_checkpoint -> (unit, string) result
