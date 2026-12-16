(** Durable, incremental Markdown projection. Call [mark_changed] after local or
    remote transactions and [flush] from an idle/background core job. *)
type t
type report = { path:string; changed:string list; files:string list; errors:string list; has_changes:bool; revision:int; pending:bool }
val create : ?mirror_root:string -> ?graph_id:string -> ?clock:(unit -> float) -> ?budget_clock:(unit -> float) -> ?after_plan_persist:(unit -> unit) -> string -> t
val current_path : t -> string
val mark_changed : t -> before:Datascript.db -> after:Datascript.db -> Datascript.datom list -> unit
val flush : ?force:bool -> ?asset_path:(string -> string option) -> t -> Datascript.db -> (report,string) result
(* Acknowledge only after the host has durably staged the reported revision.
    Until then paths are replayed after flush and process restart. *)
val acknowledge : t -> revision:int -> unit
val normalize_file_stem : string -> string option
val page_relative_paths : Datascript.db -> (int * string) list

val own_serializations : t -> int
