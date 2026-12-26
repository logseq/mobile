(** Ordered installation-wide mobile migrations. One persistent
    [migration.sqlite] ledger in the catalog/application support directory
    records completed steps. Run [run] during writable app initialization
    before dependent graph or sync work. *)

type env =
  { application_support_directory : string
  ; graphs_directory : string
  }
(** Catalog/application root and the graph storage directory beneath it. *)

val checkpoint_migration : string
(** Registered stable identity of the legacy sync checkpoint migration. *)

val migration_database_path : application_support_directory:string -> string
(** Installation ledger path, [migration.sqlite] under the application root. *)

val registry : env Named_migrations.migration list
(** Registered installation migrations in execution order. Add a future step by
    registering its callback here; earlier recorded names are skipped. *)

val run : application_support_directory:string -> (unit, string) result
(** Create or open [migration.sqlite] with 0600 permissions and run missing
    [registry] steps in order. The checkpoint step covers every regular graph
    directory under [graphs/], including unopened graphs. Failures stop
    execution, leave the failed step unrecorded for the next startup retry,
    and return a diagnostic string. *)

val run_steps :
  application_support_directory:string ->
  env Named_migrations.migration list ->
  (unit, string) result
(** Run missing supplied steps using the same ledger. Used by tests to cover
    ordering, failure and future registration without changing [run]. *)

val migrate_graph_checkpoint :
  ?graph_id:string ->
  ?skip_invalid_legacy:bool ->
  active_path:string ->
  legacy_checkpoint_path:string ->
  unit ->
  (unit, string) result
(** Idempotently move one graph's legacy standalone checkpoint into its
    SQLite database when SQLite has no checkpoint yet. An existing SQLite
    checkpoint is never overwritten, and the legacy file is removed only after
    the SQLite transaction commits. Registration scans pass
    [skip_invalid_legacy:true] so one malformed legacy payload or corrupt graph
    database (SQLite CORRUPT/NOTADB) stays in place without blocking startup;
    real I/O, lock, schema, or write failures still return an error for retry.
    Individual opens keep the explicit payload or corruption error. *)
