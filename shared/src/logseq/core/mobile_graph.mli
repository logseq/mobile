(** Mobile graph host: holds the open graph's DataScript connection, sync
    state, and read runtime; exposes the host-facing loaders the session
    layer binds into `host_options`. *)

type graph_crypto =
  { require_key : string -> (unit, string) result
  ; encrypt_title : string -> string -> (string, string) result
  ; decrypt_title : string -> string -> (string, string) result
  }

type mobile_graph_runtime =
  { conn : Datascript.conn
  ; state : Sync_session.sync_session_state
  ; checkpoint_path : string
  ; graph_id : string
  ; e2ee : bool
  ; mutable markdown_mirror : Markdown_mirror.t
  ; read_runtime : Graph_runtime.graph_runtime
  }

type mobile_graph =
  { crypto : graph_crypto
  ; creator : Created_by.identity option ref
  ; on_authoritative_commit :
      (graph_id:string -> before:Datascript.db -> after:Datascript.db -> Datascript.datom list -> unit) option ref
  ; current : mobile_graph_runtime option ref
  }

val create : graph_crypto -> mobile_graph
val set_on_authoritative_commit :
  mobile_graph ->
  (graph_id:string -> before:Datascript.db -> after:Datascript.db -> Datascript.datom list -> unit) option ->
  unit
val configure_identity : mobile_graph -> string -> unit
val import_asset_file : mobile_graph -> string -> string -> (string, string) result
val resolve_asset_path : ?migrate:bool -> mobile_graph -> string -> string
val sync_cursor : mobile_graph -> int option
val blocks : mobile_graph -> Cache_model.block list option
val projected_db : mobile_graph -> Datascript.db option
val authoritative_db : mobile_graph -> Datascript.db option
val authoritative_blocks : mobile_graph -> string list -> Cache_model.block list option
val sidebar_pages : mobile_graph -> Graph_read.sidebar_pages option
val tag_pages : mobile_graph -> Cache_model.entity_summary list option
val node_is_tag : mobile_graph -> string -> bool
val node_is_property : mobile_graph -> string -> bool
val blocks_for_page : mobile_graph -> string -> Cache_model.block list option
val node_destination :
  mobile_graph ->
  string ->
  (Cache_model.entity_summary * bool) option
val objects_for_tag : mobile_graph -> string -> Cache_model.block list option
val references_for_node : mobile_graph -> string -> Cache_model.block list option
val normalize_titles :
  mobile_graph -> string -> string list -> string list * (string * string) list
val search : mobile_graph -> string -> Search_index.indexed_search_hit list
val pending_search_index : mobile_graph -> string option
val maintain_search_index : mobile_graph -> string -> bool
val collect_local_garbage : ?force:bool -> mobile_graph -> bool
val due_flashcards : mobile_graph -> int -> Flashcards.due_card list
val review_flashcard :
  mobile_graph ->
  string ->
  Flashcards.flashcard_rating ->
  int ->
  string ->
  (unit, string) result
val set_page_favorite :
  mobile_graph -> string -> bool -> string -> int -> (unit, string) result
val delete_page : mobile_graph -> string -> string -> int -> (unit, string) result
val load_older_journals : mobile_graph -> unit
val has_older_journals : mobile_graph -> bool
val journal_page_uuid : mobile_graph -> int -> string option
val stage :
  ?journal_tasks:Journal_task_dates.cache ->
  mobile_graph -> Pending_ops.pending_operation -> (unit, string) result
val prepare_sync :
  mobile_graph ->
  Pending_ops.pending_operation ->
  (string * string, string) result
val pending_operations : mobile_graph -> Pending_ops.pending_operation list
val prepare_sync_batch :
  mobile_graph -> Pending_ops.pending_operation list -> (string * string, string) result list
val record_sync_failure : mobile_graph -> semantic:bool -> string -> string option -> unit
val sync_error : mobile_graph -> string option
val report_open : float -> string -> unit
val open_paths :
  mobile_graph ->
  string ->
  string ->
  string ->
  bool ->
  (unit, string) result
val graph_is_local_only : Datascript.db -> bool
val graph_runtime_is_local_only : mobile_graph -> string -> bool
val create_local_graph : string -> (string * string * string, string) result
val recover_local_graphs : string -> string list -> Api.api_graph list * string list
val open_graph : mobile_graph -> string -> (unit, string) result
val import_snapshot : mobile_graph -> string -> (unit, string) result
val apply_sync_event : ?journal_tasks:Journal_task_dates.cache -> mobile_graph -> string -> (unit, string) result

val search_page : mobile_graph -> ?journal_day:int -> offset:int -> limit:int -> string ->
  Search_index.indexed_search_hit list * bool

val node_icon : mobile_graph -> string -> Yojson.Basic.t option

val empty_journals : mobile_graph -> (Cache_model.entity_summary * int) list

val flush_markdown_mirror : mobile_graph -> force:bool -> mirror_root:string option -> asset_path:(string -> string option) -> (string * Markdown_mirror.report, string) result
val acknowledge_markdown_mirror : mobile_graph -> graph_id:string -> revision:int -> (unit,string) result
