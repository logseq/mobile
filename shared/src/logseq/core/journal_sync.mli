(** Adapter for the dev journal protocol and vendored normalization/replay core. *)
type entry = { t : int; tx_id : string option; tx : Dev_sync.Wire.t list }
type journal =
  { t : int; t_before : int option; entries : entry list; graph_id : string option }
type applied =
  { operation_ids : string list
  ; changed_uuids : string list
  ; changed_attributes : string list
  ; changed_eids : int list
  }
val decode : string -> (journal, string) result
val extend_report : Datascript.tx_report -> Datascript.tx_op list -> Datascript.tx_report
val capture_report : ?creator:Created_by.identity -> Datascript.tx_report -> Datascript.db * string * string
val capture : ?creator:Created_by.identity -> Datascript.db -> Datascript.tx_op list -> Datascript.db * string * string
val pending_tx : Datascript.db -> string -> Dev_sync.Wire.t
val replay : Datascript.db -> string -> string -> Dev_sync.Wire.t -> Datascript.db
val encode : (string -> (string, string) result) -> Dev_sync.Wire.t list -> (string, string) result
val plan :
  (string -> (string, string) result) ->
  Datascript.conn ->
  int ->
  journal ->
  (Datascript.tx_report option * applied, string) result
val apply :
  (string -> (string, string) result) -> Datascript.conn -> int -> journal ->
  (applied, string) result
