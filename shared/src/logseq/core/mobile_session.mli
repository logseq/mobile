(** Mobile session host: wires the graph/database/keyring hosts into an RPC
    session and registers the `logseq_mobile_call` callback. *)

type mobile_session =
  { database : Mobile_database.mobile_database
  ; keyring : E2ee_keyring.e2ee_keyring
  ; session : Session_types.session ref
  }

val graph_catalog_address : string
val snapshot_request : string
val discard_value : ('a, string) result -> (unit, string) result
val host_options :
  ?journal_tasks:Journal_task_dates.cache ->
  ?show_journal_tasks:(unit -> bool) ->
  Mobile_database.mobile_database ->
  E2ee_keyring.e2ee_keyring ->
  Sqlite.session option ->
  Session_types.host_options
val create :
  ?show_journal_tasks:(unit -> bool) ->
  ?all_tasks_request:(unit -> Journal_task_dates.all_request) ->
  ?task_lookback:(unit -> Journal_task_dates.lookback) ->
  ?show_notifications:(unit -> bool) ->
  (string -> string) ->
  mobile_session
val call : mobile_session -> string -> string
val start :
  ?show_journal_tasks:(unit -> bool) ->
  ?all_tasks_request:(unit -> Journal_task_dates.all_request) ->
  ?task_lookback:(unit -> Journal_task_dates.lookback) ->
  ?show_notifications:(unit -> bool) ->
  (string -> string) ->
  mobile_session
