(** Named migrations for one graph storage directory. *)

val checkpoint_migration : string

val run :
  active_path:string ->
  legacy_checkpoint_path:string ->
  graph_id:string ->
  (unit, string) result
(** Runs the ordered migration ledger next to [active_path]. A legacy
    standalone sync checkpoint is moved into SQLite once, is never allowed to
    overwrite an existing SQLite checkpoint, and is removed only after the
    SQLite write commits. *)
