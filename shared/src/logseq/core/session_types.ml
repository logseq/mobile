module Api_ = Api
module Model = Cache_model
module Graph = Graph_read
module Ops = Pending_ops
module Outliner = Outliner_state
module Search = Search_index
module Cards = Flashcards
module Effects = Outliner_effects

type pending_transport =
  | Json_request of Api.api_request
  | File_upload of Api.api_file_upload

type moved_asset =
  { block : Model.block
  ; remote_uuid : string
  }

type created_journal =
  { block : Model.block
  ; encrypted_title : string
  ; page_id : string
  ; journal_day : int
  }

type transport_operation =
  | Create_block of Model.block
  | Upload_asset of Model.block
  | Prepare_asset_upload of Model.block * Api.api_file_upload * Api.api_request
  | Confirm_asset_upload of Model.block * Api.api_request
  | Move_created_asset of moved_asset
  | Update_title of Model.block
  | Update_status of Model.block
  | Create_journal of created_journal

type pending_retry =
  { request_id : int
  ; attempt : int
  ; delay_ms : int
  }

type pending_active =
  { id : int
  ; transport : pending_transport
  ; operation : transport_operation
  ; cleanup_path : string option
  }

type pending_sync =
  { config : Api.api_config
  ; remaining : Model.block list ref
  ; authoritative : (string, unit) Hashtbl.t
  ; resolved_journal_pages : (int, string) Hashtbl.t
  ; active : pending_active option ref
  }

type semantic_pending =
  { operation : Ops.pending_operation
  }

type semantic_active =
  { id : int
  ; pending : semantic_pending
  ; following : semantic_pending list
  ; request : Api.api_request
  }

type node_route =
  { uuid : string
  ; is_tag : bool
  ; is_property : bool
  ; page : Model.entity_summary
  ; scroll_target : string option
  ; zoom_to_block : bool
  ; related_blocks : Model.block list
  ; state : Outliner.outliner_state
  }

type host_options =
  { configure_identity : (string -> unit) option
  ; storage : Datascript.storage option
  ; outliner_projection_limit : int option
  ; show_journal_tasks : (unit -> bool) option
  ; all_tasks_request : (unit -> Journal_task_dates.all_request) option
  ; task_lookback : (unit -> Journal_task_dates.lookback) option
  ; show_notifications : (unit -> bool) option
  ; open_graph : (string -> (unit, string) result) option
  ; create_local_graph : (string -> (string * string * string, string) result) option
  ; recover_local_graphs : (string -> string list -> Api.api_graph list * string list) option
  ; close_graph : (string -> (unit, string) result) option
  ; import_snapshot : (string -> (unit, string) result) option
  ; model_for_graph : (string -> Model.model) option
  ; apply_sync_event : (string -> (unit, string) result) option
  ; sync_cursor : (unit -> int option) option
  ; graph_blocks : (unit -> Model.block list option) option
  ; graph_db : (unit -> Datascript.db option) option
  ; authoritative_graph_db : (unit -> Datascript.db option) option
  ; authoritative_graph_blocks : (string list -> Model.block list option) option
  ; graph_sidebar_pages : (unit -> Graph.sidebar_pages option) option
  ; graph_tag_pages : (unit -> Model.entity_summary list option) option
  ; graph_node_is_tag : (string -> bool) option
  ; graph_node_is_property : (string -> bool) option
  ; graph_page_blocks : (string -> Model.block list option) option
  ; graph_node_icon : (string -> Yojson.Basic.t option) option
  ; graph_node_destination :
      (string -> (Model.entity_summary * bool) option) option
  ; graph_node_references : (string -> Model.block list option) option
  ; graph_tag_objects : (string -> Model.block list option) option
  ; graph_normalize_titles :
      (string -> string list -> string list * (string * string) list) option
  ; graph_search : (string -> Search.indexed_search_hit list) option
  ; graph_search_page : (?journal_day:int -> offset:int -> limit:int -> string -> Search_index.indexed_search_hit list * bool) option
  ; graph_maintain_search_index : (string -> bool) option
  ; graph_flush_markdown_mirror : (force:bool -> mirror_root:string option -> asset_path:(string -> string option) -> (string * Markdown_mirror.report,string) result) option
  ; graph_acknowledge_markdown_mirror : (graph_id:string -> revision:int -> (unit,string) result) option
  ; graph_maintain_storage : (unit -> bool) option
  ; graph_due_flashcards : (int -> Cards.due_card list) option
  ; graph_review_flashcard :
      (string -> Cards.flashcard_rating -> int -> string -> (unit, string) result)
      option
  ; graph_set_page_favorite :
      (string -> bool -> string -> int -> (unit, string) result) option
  ; graph_delete_page : (string -> string -> int -> (unit, string) result) option
  ; load_older_journals : (unit -> unit) option
  ; empty_journals : (unit -> (Model.entity_summary * int) list) option
  ; has_older_journals : (unit -> bool) option
  ; load_cached_graph_key : (Api.api_config -> (unit, string) result) option
  ; unlock_graph :
      (Api.api_config -> string -> (unit, string) result) option
  ; ensure_user_keys : (Api.api_config -> string option -> (unit, string) result) option
  ; provision_graph_key : (Api.api_config -> (unit, string) result) option
  ; graph_unlocked : (string -> bool) option
  ; graph_is_local_only : (string -> bool) option
  ; encrypt_title : (string -> string -> (string, string) result) option
  ; import_asset_file : string -> string -> (string, string) result
  ; resolve_asset_path : string -> string
  ; locate_asset_path : string -> string
  ; decrypt_asset : (string -> string -> (string, string) result) option
  ; encrypt_asset_file :
      (string -> string -> (string * int, string) result) option
  ; journal_page_id : (int -> string option) option
  ; send : Api.api_request -> (Api.api_response, string) result
  ; upload_file : Api.api_file_upload -> (Api.api_response, string) result
  ; cleanup_file : string -> unit
  ; stage_operation : (Ops.pending_operation -> (unit, string) result) option
  ; prepare_operation :
      (Ops.pending_operation -> (string * string, string) result) option
  ; prepare_operations :
      (Ops.pending_operation list -> (string * string, string) result list) option
  ; pending_operations : (unit -> Ops.pending_operation list) option
  ; load_sync_error : (unit -> string option) option
  ; record_sync_failure : (semantic:bool -> string -> string option -> unit) option
  ; load_graph_catalog : (unit -> string option) option
  ; load_local_graphs : (unit -> string option) option
  ; load_local_recovery_skipped : (unit -> string list) option
  ; load_collapsed_nodes : (string -> string list) option
  ; save_collapsed_nodes : (string -> string list -> unit) option
  ; load_recent_pages : (string -> string list) option
  ; save_recent_pages : (string -> string list -> unit) option
  ; save_graph_catalog : (string -> unit) option
  ; save_local_graphs : (string -> unit) option
  ; save_local_recovery_skipped : (string list -> unit) option
  }

type session_state =
  { model : Model.model
  ; config : Api.api_config option
  ; local_graphs : Api.api_graph list
  ; local_recovery_skipped : string list
  ; available_graphs : Api.api_graph list
  ; related_blocks : Model.block list
  ; selected_sidebar_page : Model.entity_summary option
  ; node_routes : node_route list
  ; node_base_state : Outliner.outliner_state option
  ; bootstrap_generation : int
  ; active_graph_id : string option
  ; accepted_server_t : int option
  ; flashcards : Cards.due_card list
  ; flashcard_decks : Flashcard_decks.state
  ; search_has_more : bool
  ; search_result_pages : Search.indexed_search_hit list list
  ; search_result_count : int
  ; search_query : string
  ; search_journal_day : int option
  ; sync_transport : Sync_driver.t
  ; sync_connected : bool
  ; pending_sync : pending_sync option
  ; pending_retry : pending_retry option
  ; pending_sync_error : string option
  ; next_pending_request_id : int
  ; semantic_queue : semantic_pending list
  ; semantic_active : semantic_active option
  ; outliner_state : Outliner.outliner_state
  ; outliner_optimistic_blocks : Model.block list option
  ; outliner_commands : Effects.outliner_platform_command list
  ; outliner_revision : int
  ; expanded_queries : Outliner_state.Sset.t
  ; sidebar_deferred : bool
  }

type session =
  { host : host_options
  ; state : session_state ref
  ; collapsed_nodes : (string, Outliner_state.Sset.t) Hashtbl.t
  ; recent_page_visits : (string, string list) Hashtbl.t
  ; recent_pages_cache : (Graph.sidebar_pages * string list * Graph.sidebar_pages) option ref
  ; reference_cache : (string, Model.block list) Hashtbl.t
  ; reference_collapsed : (string option * string, bool) Hashtbl.t
  ; result_view_cache : Result_view.cache
  ; discussion : (string * string) option ref
  ; collaboration_inbox : (Datascript.db * string * Yojson.Basic.t list) option ref
  ; pdf_workspace : (string * string * Datascript.db) option ref
  ; widget_snapshot : (string * Datascript.db * string) option ref
  ; widget_random_sample : (string * int * int list) option ref
  ; journal_tasks : Journal_task_dates.cache
  ; reference_generation : (string option * int option * int) option ref
  }

let default_options =
  { configure_identity = None;
    storage = None;
    outliner_projection_limit = None;
    show_journal_tasks = None;
    all_tasks_request = None;
    task_lookback = None;
    show_notifications = None;
    open_graph = None;
    create_local_graph = None;
    recover_local_graphs = None;
    close_graph = None;
    import_snapshot = None;
    model_for_graph = None;
    apply_sync_event = None;
    sync_cursor = None;
    graph_blocks = None;
    graph_db = None;
    authoritative_graph_db = None;
    authoritative_graph_blocks = None;
    graph_sidebar_pages = None;
    graph_tag_pages = None;
    graph_node_is_tag = None;
    graph_node_is_property = None;
    graph_page_blocks = None;
    graph_node_icon = None;
    graph_node_destination = None;
    graph_node_references = None;
    graph_tag_objects = None;
    graph_normalize_titles = None;
    graph_search = None;
    graph_search_page = None;
    graph_maintain_search_index = None;
    graph_flush_markdown_mirror = None;
    graph_acknowledge_markdown_mirror = None;
    graph_maintain_storage = None;
    graph_due_flashcards = None;
    graph_review_flashcard = None;
    graph_set_page_favorite = None;
    graph_delete_page = None;
    load_older_journals = None;
    empty_journals = None;
    has_older_journals = None;
    load_cached_graph_key = None;
    unlock_graph = None;
    ensure_user_keys = None;
    provision_graph_key = None;
    graph_unlocked = None;
    graph_is_local_only = None;
    encrypt_title = None;
    import_asset_file = (fun _ path -> Ok path);
    resolve_asset_path = (fun path -> path);
    locate_asset_path = (fun path -> path);
    decrypt_asset = None;
    encrypt_asset_file = None;
    journal_page_id = None;
    send = Http.send;
    upload_file = Http.upload_file;
    cleanup_file =
      (fun path -> try Sys.remove path with _ -> ());
    stage_operation = None;
    prepare_operation = None;
    prepare_operations = None;
    pending_operations = None;
    load_sync_error = None;
    record_sync_failure = None;
    load_graph_catalog = None;
    load_local_graphs = None;
    load_local_recovery_skipped = None;
    save_graph_catalog = None;
    save_local_graphs = None;
    save_local_recovery_skipped = None;
    load_collapsed_nodes = None;
    save_collapsed_nodes = None;
    load_recent_pages = None;
    save_recent_pages = None;
  }

let state session = !(session.state)
let host session = session.host
let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)
let debug message = prerr_endline ("Logseq core " ^ message)

let fresh_squuid () =
  match Datascript.squuid () with
  | Datascript.Uuid uuid -> uuid
  | _ -> failwith "Datascript.squuid returned a non-UUID value"

let projection_server_t session =
  match session.host.sync_cursor with
  | Some cursor -> cursor ()
  | None -> None

let submission_server_t session =
  match (projection_server_t session, (state session).accepted_server_t) with
  | Some applied, Some accepted -> Some (max applied accepted)
  | Some applied, None -> Some applied
  | None, accepted -> accepted

let record_accepted_server_t session accepted =
  let current = state session in
  session.state :=
    {
      current with
      accepted_server_t =
        Some
          (match current.accepted_server_t with
           | Some previous -> max previous accepted
           | None -> accepted);
    }

let create_session ?(journal_tasks = Journal_task_dates.create_cache ()) options =
  let options =
    {
      options with
      authoritative_graph_blocks =
        (match options.authoritative_graph_blocks with
         | Some _ -> options.authoritative_graph_blocks
         | None -> Option.map (fun load _uuids -> load ()) options.graph_blocks);
    }
  in
  let catalog =
    match options.load_graph_catalog with
    | Some load -> load ()
    | None -> None
  in
  let remote_graphs =
    match catalog with
    | Some body ->
      (try Api.graphs_from_graphs_body body with _ -> [])
    | None -> []
  in
  let local_graphs =
    match options.load_local_graphs with
    | Some load ->
      (match load () with
       | Some body ->
         (try
            List.map
              (fun (graph : Api.api_graph) -> { graph with Api.origin = Api.Local })
              (Api.graphs_from_graphs_body body)
          with _ -> [])
       | None -> [])
    | None -> []
  in
  let local_recovery_skipped =
    match options.load_local_recovery_skipped with
    | Some load -> load ()
    | None -> []
  in
  let graphs = Api.merge_graph_catalogs ~local:local_graphs ~remote:remote_graphs in
  {
    host = options;
    collapsed_nodes = Hashtbl.create 4;
    recent_page_visits = Hashtbl.create 4;
    recent_pages_cache = ref None;
    reference_cache = Hashtbl.create 8;
    reference_collapsed = Hashtbl.create 32;
    result_view_cache = Result_view.create_cache ();
    journal_tasks;
    reference_generation = ref None;
    discussion = ref None;
    collaboration_inbox = ref None;
    pdf_workspace = ref None;
    widget_snapshot = ref None;
    widget_random_sample = ref None;
    state =
      ref
        {
          model = Model.create options.storage;
          config = None;
          local_graphs;
          local_recovery_skipped;
          available_graphs = graphs;
          related_blocks = [];
          selected_sidebar_page = None;
          node_routes = [];
          node_base_state = None;
          bootstrap_generation = 0;
          active_graph_id = None;
          accepted_server_t = None;
          flashcards = [];
          flashcard_decks = Flashcard_decks.empty;
          search_result_pages = [];
          search_result_count = 0;
          search_has_more = false;
          search_query = "";
          search_journal_day = None;
          sync_transport = Sync_driver.empty;
          sync_connected = false;
          pending_sync = None;
          pending_retry = None;
          pending_sync_error = None;
          next_pending_request_id = 0;
          semantic_queue = [];
          semantic_active = None;
          outliner_state = Outliner.empty;
          outliner_optimistic_blocks = None;
          outliner_commands = [];
          outliner_revision = 0;
          expanded_queries = Outliner.Sset.empty;
          sidebar_deferred = false;
        };
  }

let empty_sidebar = { Graph.favorites = []; recent_pages = [] }

let transport_operation_block operation =
  match operation with
  | Prepare_asset_upload (block, _, _) | Confirm_asset_upload (block, _)
  | Create_block block | Upload_asset block | Update_title block
  | Update_status block -> block
  | Move_created_asset moved -> moved.block
  | Create_journal journal -> journal.block
