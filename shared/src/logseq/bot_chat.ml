module J = Yojson.Basic
module Data = Bot_store

type page = Index | Create | Main of string | Sessions of string * bool | Thread of string * string
  | Settings of string | Automation of string

let is_bot_page = function
  | Index | Create -> false
  | Main _ | Sessions _ | Thread _ | Settings _ | Automation _ -> true

type mention = { start : int; stop : int; query : string }

type draft = { text : string; mention_revision : int }

type attachment =
  { uuid : string
  ; title : string
  ; local_path : string
  ; payload : string
  }

type t =
  { page : page
  ; view : J.t
  ; preview : J.t
  ; conversation_previews : (string * J.t) list
  ; covered_views : (string * J.t) list
  ; sync_queue : Data.sync list
  ; drafts : (string * draft) list
  ; optimistic : (string * J.t list) list
  ; editing_failure : (string * J.t * draft * attachment list * bool) option
  ; last_send : (string * string) option
  ; bot_references : (string * (string * string)) list
  ; graph_ids : string list
  ; graph_id : string option
  ; shareable_graphs : string list
  ; shared_graph : string option
  ; attachments : (string * attachment list) list
  ; active_mention : mention option
  ; composing : bool
  ; attachment_notice : (string * string) option
  ; missing_attachments : string list
  ; focus_request : bool
  ; name : string
  ; repository : string
  ; graph_target : string
  ; default_agent : string
  ; proposal : J.t
  ; automation_from_settings : bool
  ; automation_edit : string option
  ; automation_save : string option
  ; automation_error : string
  ; time_zone : string
  ; caret : int option
  ; sessions_query : string
  ; sessions_result : (string * bool * J.t list * bool) option
  ; sessions_searching : bool
  ; sessions_error : string
  ; sessions_anchor : string option
  ; task_routes : string list
  ; thread_origin : page option
  }

type action =
  | Open of page | Back | Back_steps of int | Reload of int64 option | Retry | Older | Receive of J.t
  | Draft of string | Native_draft of string * int | Caret of int | Pick_agent | Select_agent of string | Select_bot of string | Dismiss_mentions
  | Share_graph of bool | Attachment_limit
  | Stage_attachment of string * attachment | Remove_attachment of string
  | Send | Edit_failed of string | Cancel_failed_edit | Retry_failed of string | Dismiss_failed of string
  | Session_query of string | Search_sessions of bool | Session_anchor of string
  | Time_zone of string | Rule_time of int * int
  | New_task | Cancel_task | Start_fresh
  | Name of string | Repository of string | Graph_target of string | Default_agent of string
  | Save_bot | Add_automation | Edit_automation of J.t | Rule_field of string * J.t
  | Save_automation | Toggle_automation of string * bool | Reuse_automation of string * bool
  | Run_automation of string | Decide_permission of string * bool | Preview of J.t

let empty = {page = Index; view = `Null; preview = `Null; conversation_previews = []; covered_views = []; sync_queue = []; drafts = []; optimistic = []; last_send = None; bot_references = []; graph_ids = []; graph_id = None; shareable_graphs = []; shared_graph = None; attachments = []; editing_failure = None; active_mention = None; composing = false; attachment_notice = None; missing_attachments = [];
  focus_request = false;
  name = ""; repository = ""; graph_target = ""; default_agent = ""; proposal = `Null;
  thread_origin = None; automation_from_settings = false; automation_edit = None; automation_save = None;
  automation_error = ""; time_zone = "UTC"; caret = None;
  sessions_query = ""; sessions_result = None; sessions_searching = false; sessions_error = "";
  sessions_anchor = None; task_routes = []}

let parent_page state = function
  | Index -> None
  | Create | Main _ -> Some Index
  | Automation id when state.automation_from_settings -> Some (Settings id)
  | Settings id | Sessions (id, _) | Automation id -> Some (Main id)
  | Thread (id, _) -> Some (Option.value ~default:(Main id) state.thread_origin)

let navigation_path state =
  let rec collect page path =
    match parent_page state page with
    | None -> path
    | Some parent -> collect parent (page :: path) in
  collect state.page []

let bot_path id = "/bots/" ^ id
let route = function
  | Index | Create -> "/bots"
  | Main id | Sessions (id, _) | Settings id | Automation id -> bot_path id
  | Thread (id, thread) -> bot_path id ^ "/sessions/" ^ thread

let request ?before ?(history_fetched = false) ?path ?(method_ = "GET") ?(body = `Null) state =
  let route = route state.page in
  let fields = ["route", `String route; "path", `String (Option.value ~default:route path);
    "method", `String method_; "body", body] in
  let cursor key = function None -> [] | Some value -> [key, `String (Int64.to_string value)] in
  Some (J.to_string (`Assoc (fields @ cursor "before" before @ ["historyFetched", `Bool history_fetched])))

let draft_entry state =
  Option.value ~default:{text = ""; mention_revision = 0}
    (List.assoc_opt (route state.page) state.drafts)

let draft state = (draft_entry state).text
let mention_revision state = (draft_entry state).mention_revision

let set_draft ?(replace_mention = false) text state =
  let key = route state.page in
  let draft = draft_entry state in
  let mention_revision = if replace_mention then draft.mention_revision + 1 else draft.mention_revision in
  {state with drafts = (key, {text; mention_revision}) :: List.remove_assoc key state.drafts}

let attachments_for state key = Option.value ~default:[] (List.assoc_opt key state.attachments)
let attachments state = attachments_for state (route state.page)
let set_attachments state key items =
  let drafts = List.remove_assoc key state.attachments in
  {state with attachments = if items = [] then drafts else (key, items) :: drafts}

let max_attachments = 4
let message_limit = 12_000
let attachment_limit_message = "You can attach up to four files."
let attachment_notice state = match state.attachment_notice with
  | Some (key, message) when key = route state.page -> message
  | _ -> ""

let set_task_mode state key enabled =
  let routes = List.filter ((<>) key) state.task_routes in
  {state with task_routes = if enabled then key :: routes else routes}

let editing_failed state =
  match state.editing_failure with
  | Some (key, failure, _, _, _) when key = route state.page -> Some failure
  | _ -> None

let leave_failed_editor state =
  match state.editing_failure with
  | Some (key, _, draft, files, was_task) when key = route state.page ->
    let restored = set_task_mode {state with editing_failure = None; active_mention = None; caret = None}
      key was_task in
    set_attachments (set_draft ~replace_mention:true draft.text restored) key files
  | _ -> state

let attachment_json attachment =
  `Assoc ["id", `String attachment.uuid; "name", `String attachment.title;
    "localPath", `String attachment.local_path; "payload", `String attachment.payload]

let draft_snapshot state key =
  let text, files, task = match state.editing_failure with
    | Some (route, _, draft, files, task) when route = key -> draft.text, files, task
    | _ ->
      let body = match List.assoc_opt key state.drafts with Some draft -> draft.text | None -> "" in
      body, attachments_for state key, List.mem key state.task_routes in
  if text = "" && files = [] && not task then `Null else
  let reference = match List.assoc_opt key state.bot_references with
    | Some (name, id) -> `List [`String name; `String id]
    | None -> `Null in
  `Assoc ["text", `String text; "files", `List (List.map attachment_json files);
    "task", `Bool task; "botReference", reference]

let restore_draft state key snapshot =
  if List.mem_assoc key state.drafts then state else
  let files = Data.list "files" snapshot |> List.map (fun file ->
    {uuid = Data.string "id" file; title = Data.string "name" file;
     local_path = Data.string "localPath" file; payload = Data.string "payload" file}) in
  let missing = Data.list "files" snapshot |> List.filter_map (fun file ->
    if Data.field "missing" file = `Bool true then Some (Data.string "id" file) else None) in
  let references = match Data.field "botReference" snapshot with
    | `List [`String name; `String id] -> (key, (name,id)) :: List.remove_assoc key state.bot_references
    | _ -> state.bot_references in
  let text = Data.string "text" snapshot in
  let state = set_task_mode state key (Data.field "task" snapshot = `Bool true) in
  let entry = {text; mention_revision = 1} in
  set_attachments {state with drafts = (key, entry) :: state.drafts; bot_references = references;
    missing_attachments = missing @ state.missing_attachments} key files

let labels = ["devin", "Devin"; "circle", "Circle"; "cursor", "Cursor"; "codex", "Codex"; "pi", "Pi"]
let label agent = Option.value ~default:agent (List.assoc_opt agent labels)
let selected_bot state = Data.field "bot" state.view
let session state = Data.field "session" state.view
let approval state = Data.field "approval" (Data.field "live" state.view)
let approval_suffix state = match state.page with
  | Main _ -> "/conversation/approval" | _ -> "/approval"
let task_mode state = List.mem (route state.page) state.task_routes
let conversation_id state = Data.string "id" (Data.field "conversation" state.view)
let conversation_runs state = Data.list "conversationRuns" state.view
let active_run run = List.mem (Data.string "state" run) ["queued"; "leased"; "working"; "poll"]
let control_pending state suffix =
  let path = route state.page ^ suffix in
  List.mem (`String path) (Data.list "pendingControls" state.view)

let control_write ~suffix ~method_ ~body state =
  let path = route state.page ^ suffix in
  let pending = Data.list "pendingControls" state.view in
  if List.mem (`String path) pending then state, None else
    let fields = Data.object_fields state.view in
    let view = `Assoc (("pendingControls", `List (`String path :: pending)) :: List.remove_assoc "pendingControls" fields) in
    {state with view}, request ~path ~method_ ~body state

let working session = List.mem (Data.string "status" session) ["queued"; "running"]

let has_reply preview messages =
  let run_id = Data.string "runId" preview in
  run_id <> "" && List.exists (fun message -> Data.string "in_reply_to" message = run_id) messages

let preview_older previous event =
  Data.string "runId" previous = Data.string "runId" event && Data.seq "revision" previous <> None
  && Data.seq "revision" event <= Data.seq "revision" previous

let session_matches ~needs ~query =
  let query = String.lowercase_ascii (String.trim query) in
  fun session ->
    (not needs || Data.string "status" session = "needs_input")
    && (query = "" ||
      Data.string "title" session |> String.trim |> String.lowercase_ascii |> String_kit.includes ~sub:query)

let configured_agents state =
  Data.list "agents" state.view
  |> List.filter_map (fun row ->
    let name = Data.string "name" row in
    if Data.field "available" row = `Bool true && List.mem_assoc name labels then Some name else None)

let is_configured state name = List.mem name (configured_agents state)
let bot_default state = Data.string "default_agent" (selected_bot state)

let automation_agent state =
  match Data.string "agent" state.proposal with "" -> bot_default state | agent -> agent


let agent_character = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | '\128' .. '\255' -> true
  | _ -> false

let space = function ' ' | '\t' | '\r' | '\n' -> true | _ -> false

let mention_boundary text start =
  start = 0 || space text.[start - 1] || List.mem text.[start - 1] ['('; '['; '{']

let mention_stop text start =
  let rec loop index =
    if index < String.length text && agent_character text.[index] then loop (index + 1)
    else index in
  loop (start + 1)

let mention_at text caret =
  let rec find_start index =
    if index < 0 then None
    else if agent_character text.[index] then find_start (index - 1)
    else if text.[index] = '@' && mention_boundary text index then Some index
    else None in
  Option.map (fun start ->
    {start; stop = caret;
     query = String.lowercase_ascii (String.sub text (start + 1) (caret - start - 1))})
    (find_start (caret - 1))

let edited_caret previous value =
  let old_length = String.length previous and length = String.length value in
  let rec prefix index =
    if index < min old_length length && previous.[index] = value.[index]
    then prefix (index + 1) else index in
  let start = prefix 0 in
  let rec suffix count =
    if count < min old_length length - start
       && previous.[old_length - count - 1] = value.[length - count - 1]
    then suffix (count + 1) else length - count in
  suffix 0

let mentionable_bots state =
  Data.list "mentionableBots" state.view
  |> List.map (fun bot -> Data.string "id" bot, Data.string "name" bot)

let mention_token text start =
  let quote = start + 1 in
  if quote < String.length text && text.[quote] = '"' then
    let rec closing index =
      if index >= String.length text then None
      else match text.[index] with
        | '"' -> Some (index + 1)
        | '\\' -> closing (index + 2)
        | _ -> closing (index + 1) in
    match closing (quote + 1) with
    | Some stop ->
      (try
         match J.from_string (String.sub text quote (stop - quote)) with
         | `String token -> stop, token, true
         | _ -> stop, "", true
       with Yojson.Json_error _ -> stop, "", true)
    | None -> quote + 1, "", true
  else
    let stop = mention_stop text start in
    stop, String.sub text quote (stop - quote), false

let bot_matches state token =
  List.filter (fun (_, name) -> String.lowercase_ascii name = token) (mentionable_bots state)

let find_bot state token =
  let matches = bot_matches state token in
  match List.assoc_opt (route state.page) state.bot_references, matches with
  | Some (name, id), _ when name = token && List.mem_assoc id matches -> Some id
  | _, [(id, _)] -> Some id
  | _ -> None

let tokens text =
  let rec scan from found =
    match String.index_from_opt text from '@' with
    | None -> List.rev found
    | Some start when mention_boundary text start ->
      let stop, token, quoted = mention_token text start in
      scan stop ((start, stop, String.lowercase_ascii token, quoted) :: found)
    | Some start -> scan (start + 1) found in
  scan 0 []

let remove_token value (start, stop) =
  let before = String.sub value 0 start and after = String.sub value stop (String.length value - stop) in
  let before = if after <> "" && space after.[0] && before <> ""
    && space before.[String.length before - 1] then String.sub before 0 (String.length before - 1)
    else before in
  before ^ after

type routing = {agents : string list; bot : string option; body : string; multiple_bots : bool}

let routing state =
  let value = draft state in
  let configured = configured_agents state in
  let agents, bots, ranges = List.fold_left (fun (agents, bots, ranges) (start, stop, token, quoted) ->
    if not quoted && List.mem token configured then
      (if List.mem token agents then agents else token :: agents), bots, (start, stop) :: ranges
    else match find_bot state token with
      | Some id -> agents, (if List.mem id bots then bots else id :: bots), (start, stop) :: ranges
      | None -> agents, bots, ranges) ([], [], []) (tokens value) in
  {agents = List.rev agents; bot = List.nth_opt (List.rev bots) 0;
   multiple_bots = List.length bots > 1;
   body = String.trim (List.fold_left remove_token value ranges)}

let recipients state =
  let route = routing state in
  route.agents, route.bot, route.body

let invalid_files state =
  List.exists (fun item -> List.mem item.uuid state.missing_attachments) (attachments state)

let schedule_candidate value =
  let value = String.trim (String.lowercase_ascii value) in
  List.exists (fun prefix -> String.starts_with ~prefix value)
    ["每周"; "每星期"; "帮我建"; "帮我设"; "请创建"; "创建自动化";
     "every "; "schedule "; "automate "; "please schedule "]

let needs_agent state route =
  match state.page with
  | Main _ when route.agents = [] && route.bot = None ->
    selected_bot state <> `Null && not (is_configured state (bot_default state)) &&
      (task_mode state || not (schedule_candidate route.body))
  | _ -> false

let can_send state route units =
  not state.composing && state.active_mention = None && not route.multiple_bots
  && (route.body <> "" || attachments state <> []) && not (needs_agent state route)
  && not (invalid_files state) && units <= message_limit

let mentions state =
  let agents, _, body = recipients state in
  List.nth_opt agents 0, body

let unsent state = Option.value ~default:[] (List.assoc_opt (route state.page) state.optimistic)

let latest_send state =
  match state.last_send with
  | Some (key, id) when key = route state.page -> Some id
  | _ -> None

let failed_messages state = Data.list "failedMessages" state.view

let failed_row request =
  `Assoc ["id", Data.field "id" request; "author", `String "user"; "is_mine", `Bool true;
    "body", Data.field "body" request; "failure", Data.field "failure" request;
    "clientAfter", Data.field "clientAfter" request;
    "requested_agent", Data.field "agent" request; "requested_agents", Data.field "agents" request;
    "attachments", `List (List.map (fun file -> `Assoc ["name", Data.field "name" file])
      (Data.list "attachments" request))]

let messages state =
  let saved = Data.list "messages" state.view in
  let queued = Data.list "pending" state.view in
  let failures = List.map failed_row (failed_messages state) in
  let saved = if failures = [] then saved else
    let anchored = Hashtbl.create (List.length failures) in
    List.iter (fun row ->
      let key = Data.string "clientAfter" row in
      Hashtbl.replace anchored key (row :: Option.value ~default:[] (Hashtbl.find_opt anchored key))) failures;
    let take key =
      let rows = Hashtbl.find_opt anchored key in
      Hashtbl.remove anchored key;
      Option.fold ~none:[] ~some:List.rev rows in
    let head = take "" in
    let body = List.concat_map (fun row -> row :: take (Data.string "id" row)) saved in
    head @ body @ List.filter (fun row -> Hashtbl.mem anchored (Data.string "clientAfter" row)) failures in
  match queued, unsent state with
  | [], [] -> saved
  | queued, local ->
    let seen = Hashtbl.create (List.length saved) in
    let add message =
      let id = Data.string "id" message in
      if Hashtbl.mem seen id then false
      else (Hashtbl.add seen id (); true) in
    List.iter (fun message -> ignore (add message)) saved;
    saved @ List.filter add (queued @ List.rev local)
let seq message = match Data.field "seq" message with
  | `String raw -> Int64.of_string_opt raw | `Int n -> Some (Int64.of_int n) | _ -> None

let merge_messages fresh prior =
  let seen = Hashtbl.create (List.length fresh + List.length prior) in
  List.iter (fun message -> Hashtbl.replace seen (Data.string "id" message) message) prior;
  List.iter (fun message -> Hashtbl.replace seen (Data.string "id" message) message) fresh;
  Hashtbl.to_seq_values seen |> List.of_seq |> List.sort (fun a b -> compare (seq a) (seq b))

let receive_session_page state json =
  let destination = match state.page with
    | Thread _ -> Option.value ~default:state.page state.thread_origin
    | page -> page in
  match destination with
      | Sessions (bot, needs) when Data.string "route" json = bot_path bot
          && Data.field "sessionQuery" json = `String (String.trim state.sessions_query)
          && Data.field "sessionNeeds" json = `Bool needs ->
        let query = String.trim state.sessions_query in
        let state = {state with sessions_searching = false; sessions_error = Data.string "sessionSearchError" json} in
        (match Data.field "sessionMatches" json with
         | `List rows ->
           let previous = match state.sessions_result with
             | Some (key, prior_needs, rows, _) when key = query && prior_needs = needs
                 && Data.field "sessionAppend" json = `Bool true -> rows
             | _ when Data.field "sessionAppend" json = `Bool true ->
               let view = if state.page = destination then state.view else
                 Option.value ~default:`Null (List.assoc_opt (route destination) state.covered_views) in
               Data.list "sessions" view |> List.filter (session_matches ~needs ~query)
             | _ -> [] in
           let seen = Hashtbl.create (List.length previous) in
           List.iter (fun row -> Hashtbl.replace seen (Data.string "id" row) ()) previous;
           let rows = previous @ List.filter (fun row -> not (Hashtbl.mem seen (Data.string "id" row))) rows in
           {state with sessions_result = Some (query, needs, rows, Data.field "sessionHasMore" json = `Bool true)}
         | _ -> state)
      | _ -> state

let receive state json =
  let state = receive_session_page state json in
  let key = Data.string "route" json in
  let state = match Data.field "composerDraft" json with
    | `Assoc _ as snapshot when key = route state.page
        && Data.field "unavailable" json <> `Bool true -> restore_draft state key snapshot
    | _ -> state in
  let acknowledged = Data.list "acknowledged" json in
  let state = match List.assoc_opt key state.optimistic with
    | None -> state
    | Some entries ->
      let settled = Hashtbl.create (List.length entries) in
      let settle message = Hashtbl.replace settled (Data.string "id" message) () in
      List.iter (fun key -> List.iter settle (Data.list key json)) ["messages"; "pending"; "rejected"];
      List.iter settle acknowledged;
      let pending = List.filter (fun message -> not (Hashtbl.mem settled (Data.string "id" message))) entries in
      if pending = entries then state else
        let routes = List.remove_assoc key state.optimistic in
        {state with optimistic = if pending = [] then routes else (key, pending) :: routes} in
  if key <> route state.page then state
  else
    let current = if Data.field "unavailable" json = `Bool true then `Null else state.view in
    let fields = match json with
      | `Assoc fields -> List.remove_assoc "composerDraft" (List.remove_assoc "acknowledged" fields)
      | _ -> [] in
    let prior = Data.list "messages" current in
    let fresh = Data.list "messages" json in
    let older = Data.field "older" json = `Bool true in
    let retains_history = match prior, fresh with
      | first :: _, new_first :: _ when seq first < seq new_first ->
        List.exists (fun message -> seq message >= seq new_first) prior
      | _ -> false in
    let more = match Data.field "more" json with
      | `Null -> Data.field "more" current
      | _ when retains_history && not older -> Data.field "more" current
      | value -> value in
    let merged = match Data.field "messages" json with
      | `List _ when older || retains_history -> merge_messages fresh prior
      | `List _ -> merge_messages acknowledged fresh
      | _ when acknowledged <> [] -> merge_messages acknowledged prior
      | _ -> prior in
    let previous = match current with `Assoc fields -> fields | _ -> [] in
    let keep = List.filter (fun (key, _) -> not (List.mem_assoc key fields)) previous in
    let failures = match Data.field "failedMessages" json with
      | `List failures -> failures
      | _ -> Data.list "failedMessages" current in
    let failures = List.fold_left (fun failures request ->
      let lookup = Data.string "id" request in
      let request = if Data.string "failure" request <> "" then request else
        let feedback = Data.string "feedback" json in
        `Assoc (("failure", `String (if feedback = "" then "Bots request rejected" else feedback)) ::
          List.remove_assoc "failure" (Data.object_fields request)) in
      if List.exists (fun failure -> Data.string "id" failure = lookup) failures then failures
      else failures @ [request]) failures (Data.list "rejected" json) in
    let fields = ("failedMessages", `List failures) :: List.remove_assoc "failedMessages" fields in
    let keep = List.remove_assoc "failedMessages" keep in
    let state = match state.page, state.automation_save with
      | Automation id, Some pending when pending = Data.string "automationSave" json ->
        let message = Data.string "automationError" json in
        if message <> "" then {state with automation_save = None; automation_error = message}
        else {state with page = (if state.automation_from_settings then Settings id else Main id);
          automation_save = None; automation_error = ""}
      | _ -> state in
    let graph_list field fallback = match Data.field field json with
      | `List graphs -> List.filter_map (function `String graph -> Some graph | _ -> None) graphs
      | _ -> fallback in
    let graph_ids = graph_list "graphIds" state.graph_ids in
    let view = `Assoc (["messages", `List merged; "more", more]
      @ List.remove_assoc "messages" (List.remove_assoc "more" (fields @ keep))) in
    let preview = if working (Data.field "session" view) && not (has_reply state.preview fresh)
      then state.preview else `Null in
    let runs = Data.list "conversationRuns" view in
    let conversation_previews = List.filter (fun (id, event) ->
      not (has_reply event merged) && not (List.exists (fun run ->
        Data.string "id" run = id && not (active_run run)) runs))
      state.conversation_previews in
    {state with graph_ids; view; preview; conversation_previews;
      shareable_graphs = graph_list "shareableGraphs" state.shareable_graphs}

let update ?selected_graph state action =
  let stay state = state, None in
  let open_page page =
    let previous_route = route state.page and next_route = route page in
    let same = previous_route = next_route in
    let state = if same then state else leave_failed_editor state in
    let thread_origin = match page, state.page with
      | Thread (id, _), Thread (previous, _) when id = previous -> state.thread_origin
      | Thread _, Thread _ -> None
      | Thread _, origin -> Some origin
      | _ -> None in
    let reset_sessions = match page, state.page with
      | Sessions _, Main _ -> true
      | _ -> false in
    let updated = {state with page; thread_origin; active_mention = None; composing = false; focus_request = false; caret = None} in
    let updated = if reset_sessions then {updated with sessions_query = ""; sessions_result = None;
      sessions_searching = false; sessions_error = ""; sessions_anchor = None} else updated in
    let updated = if same then updated else
      let views = if state.view = `Null then state.covered_views
        else (previous_route, state.view) :: List.remove_assoc previous_route state.covered_views in
      let view = Option.value ~default:`Null (List.assoc_opt next_route views) in
      (* Keep only the views still behind this page. Returning seeds the local refresh
         with the rows already loaded, including any earlier message pages. *)
      let ancestors = route Index :: List.map route (navigation_path updated) in
      let covered_views = List.filter (fun (key, _) -> key <> next_route && List.mem key ancestors) views in
      {updated with view; covered_views; preview = `Null; conversation_previews = []} in
    if same && page <> Index && state.view <> `Null then stay updated else updated, request updated in
  let select_mention state token =
    match state.active_mention with
    | None -> state
    | Some {start; stop; _} ->
      let value = draft state in
      let before = String.sub value 0 start and after = String.sub value stop (String.length value - stop) in
      let separator = if after = "" || not (space after.[0]) then " " else "" in
      set_draft ~replace_mention:true (before ^ "@" ^ token ^ separator ^ after)
        {state with active_mention = None; focus_request = not state.focus_request;
          caret = Some (String.length before + 1 + String.length token + String.length separator)} in
  let commit_draft value caret =
    let previous = draft state in
    let active_mention = if previous = value then state.active_mention else
      match state.page with Main _ | Thread _ -> mention_at value caret | _ -> None in
    let state = {state with active_mention; caret = Some caret; composing = false} in
    if previous = value then stay state else stay (set_draft value state) in
  match action with
  | Open Create ->
    let graph_id = selected_graph in
    let updated = {state with page = Create; name = ""; repository = ""; graph_id; shared_graph = None;
      graph_target = ""; default_agent = (match configured_agents state with
        | names when List.mem "devin" names -> "devin"
        | name :: _ -> name | [] -> ""); active_mention = None; focus_request = false} in
    updated, request updated
  | Open (Settings _ as page) when Data.field "canManage" state.view = `Bool true ->
    let bot = selected_bot state in
    let shared_graph = match Data.field "shared_graph_id" bot with `String id -> Some id | _ -> None in
    let graph_id = match Data.field "graph_id" bot with `String graph -> Some graph | _ -> None in
    stay {state with page; graph_id; shared_graph; default_agent = Data.string "default_agent" bot; active_mention = None; focus_request = false}
  | Open (Settings _) -> stay state
  | Open page -> open_page page
  | Back | Back_steps _ ->
    let count = match action with Back_steps count -> count | _ -> 1 in
    let rec target page count =
      if count <= 0 then page
      else match parent_page state page with
      | None -> page
      | Some parent -> target parent (count - 1) in
    open_page (target state.page count)
  | Reload before -> state, request ?before ~history_fetched:true state
  | Retry -> stay (receive state (`Assoc ["route", `String (route state.page); "feedback", `Null]))
  | Older ->
    (match List.find_map seq (Data.list "messages" state.view) with
    | Some cursor -> state, request ~before:cursor state
    | None -> stay state)
  | Receive json -> stay (receive state json)
  | Preview event ->
    let id = Data.string "runId" event in
    let conversation = Data.field "conversation" event = `Bool true in
    let messages = Data.list "messages" state.view in
    (match state.page with
     | Main bot when conversation && bot = Data.string "botId" event && Ref_text.is_uuid id
         && not (has_reply event messages) &&
         (List.exists (fun run -> Data.string "id" run = id && active_run run) (conversation_runs state)
          || List.exists (fun message -> Data.string "id" message = id) (unsent state @ messages)) ->
       let previous = List.assoc_opt id state.conversation_previews in
       if Option.fold ~none:false ~some:(fun previous -> previous = event || preview_older previous event) previous ||
          List.exists (fun run -> Data.string "id" run = id && not (active_run run)) (conversation_runs state)
       then stay state
       else stay {state with conversation_previews =
         List.take 8 ((id, event) :: List.remove_assoc id state.conversation_previews)}
     | Thread (bot, thread) when bot = Data.string "botId" event
         && not conversation && thread = Data.string "sessionId" event && Ref_text.is_uuid id
         && (working (session state) || unsent state <> []) && not (has_reply event messages)
         && state.preview <> event ->
       if preview_older state.preview event then stay state else stay {state with preview = event}
     | _ -> stay state)
  | Decide_permission (id, approved) ->
    (match state.page with
     | (Main _ | Thread _) when Ref_text.is_uuid id && id = Data.string "id" (approval state) ->
       let decision = if approved then "approve" else "deny" in
       let body = `Assoc ["permissionId", `String id; "decision", `String decision] in
       control_write ~suffix:(approval_suffix state) ~method_:"POST" ~body state
     | _ -> stay state)
  | Native_draft (_, offset) when offset < 0 ->
    stay {state with composing = true; active_mention = None}
  | Native_draft (value, offset) ->
    commit_draft value (String_kit.byte_index_of_utf16 value offset)
  | Draft value ->
    commit_draft value (edited_caret (draft state) value)
  | Caret caret ->
    let value = draft state in
    let caret = max 0 (min caret (String.length value)) in
    let active_mention = match state.active_mention, mention_at value caret with
      | Some before, Some next when next.start = before.start ->
        Some {next with stop = max before.stop next.stop}
      | _ -> None in
    if state.caret = Some caret && state.active_mention = active_mention then stay state
    else stay {state with caret = Some caret; active_mention}
  | Pick_agent when state.composing -> stay state
  | Pick_agent ->
    let value = draft state in
    let length = String.length value in
    let caret = Option.value ~default:length state.caret |> max 0 |> min length in
    let caret = let rec boundary i =
      if i > 0 && i < length && Char.code value.[i] land 0xc0 = 0x80 then boundary (i - 1) else i in
      boundary caret in
    let updated = {state with focus_request = not state.focus_request} in
    (match state.active_mention, mention_at value caret with
    | Some _, _ -> stay {state with active_mention = None}
    | None, Some mention -> stay {updated with active_mention = Some mention}
    | None, None ->
      let before = String.sub value 0 caret and after = String.sub value caret (length - caret) in
      let before = before ^ (if caret = 0 || space value.[caret - 1] then "@" else " @") in
      let stop = String.length before in
      let value = before ^ (if after = "" || space after.[0] then "" else " ") ^ after in
      stay (set_draft ~replace_mention:true value
        {updated with caret = Some stop; active_mention = mention_at value stop}))
  | Dismiss_mentions ->
    if state.active_mention = None then stay state else stay {state with active_mention = None}
  | Select_agent agent when not state.composing && is_configured state agent ->
    stay (select_mention state (label agent))
  | Select_agent _ -> stay state
  | Select_bot id ->
    (match List.assoc_opt id (mentionable_bots state), state.active_mention with
    | Some name, Some mention when not state.composing ->
      let key = route state.page and value = draft state in
      (* Keep the active token and remove any older Bot targets from the same message. *)
      let without_others, shift = List.fold_left (fun (value, shift) (start, stop, token, quoted) ->
        if start = mention.start || (not quoted && is_configured state token) || bot_matches state token = [] then value, shift
        else
          let updated = remove_token value (start, stop) in
          updated, if stop <= mention.start then shift + String.length value - String.length updated else shift)
        (value, 0) (List.rev (tokens value)) in
      let references = (key, (String.lowercase_ascii name, id)) :: List.remove_assoc key state.bot_references in
      let mention = {mention with start = mention.start - shift; stop = mention.stop - shift} in
      let state = set_draft without_others {state with bot_references = references; active_mention = Some mention} in
      stay (select_mention state (J.to_string (`String name)))
    | _ -> stay state)
  | Share_graph false -> stay {state with shared_graph = None}
  | Share_graph true when Option.fold ~none:false ~some:(fun graph -> List.mem graph state.shareable_graphs) state.graph_id ->
    stay {state with shared_graph = state.graph_id}
  | Share_graph _ -> stay state
  | Stage_attachment (key, attachment) ->
    let items = attachments_for state key in
    if List.exists (fun item -> item.uuid = attachment.uuid) items then stay state
    else if List.length items >= max_attachments then
      stay {state with attachment_notice = Some (key, attachment_limit_message)}
    else stay (set_attachments {state with attachment_notice = None} key (items @ [attachment]))
  | Attachment_limit ->
    stay {state with attachment_notice = Some (route state.page, attachment_limit_message)}
  | Remove_attachment uuid ->
    let state = {state with attachment_notice = None;
      missing_attachments = List.filter ((<>) uuid) state.missing_attachments} in
    stay (set_attachments state (route state.page) (List.filter (fun item -> item.uuid <> uuid) (attachments state)))
  | New_task ->
    (match state.page with Main _ ->
      stay (set_task_mode {state with focus_request = not state.focus_request} (route state.page) true)
    | _ -> stay state)
  | Cancel_task -> stay (set_task_mode state (route state.page) false)
  | Start_fresh ->
    (match state.page, conversation_id state with
     | Main _, context when Ref_text.is_uuid context ->
       control_write ~suffix:"/conversation/reset" ~method_:"POST"
         ~body:(`Assoc ["contextId", `String context]) state
     | _ -> stay state)
  | Cancel_failed_edit -> stay (leave_failed_editor state)
  | Send when (match state.page with Main _ | Thread _ -> true | _ -> false) ->
    let delivery = routing state in
    let agents, target, body = delivery.agents, delivery.bot, delivery.body in
    let agents = if task_mode state && agents = [] && target = None && is_configured state (bot_default state)
      then [bot_default state] else agents in
    let files = attachments state in
    if not (can_send state delivery (String_kit.utf16_length body)) ||
      (task_mode state && agents = [] && target = None) then stay state
    else
      let key = route state.page in
      let id = Session_types.fresh_squuid () in
      let agent = match agents with [] -> `Null | name :: _ -> `String name in
      let workflow = match agents with
        | _ :: _ :: _ -> `List (List.map (fun name -> `String name) agents)
        | _ -> `Null in
      let handoff = Option.fold ~none:`Null ~some:(fun name -> `Assoc ["target_name", `String name])
        (Option.bind target (fun id -> List.assoc_opt id (mentionable_bots state))) in
      let pending = `Assoc ["id", `String id; "author", `String "user"; "pending", `Bool true;
        "body", `String body; "handoff", handoff;
        "requested_agent", agent; "requested_agents", workflow;
        "attachments", `List (List.map (fun file -> `Assoc ["name", `String file.title]) files)] in
      let optimistic = (key, pending :: unsent state) :: List.remove_assoc key state.optimistic in
      let edited = editing_failed state in
      let state_before_send = state in
      let updated = set_task_mode {state with active_mention = None; attachment_notice = None;
        optimistic; last_send = Some (key, id);
        bot_references = List.remove_assoc key state.bot_references} key false in
      let updated = set_attachments (set_draft "" updated) key [] in
      let after = Data.list "messages" state.view |> List.rev |> List.find_map (fun row ->
        let id = Data.string "id" row in if id = "" then None else Some id) in
      let mode = match state.page with
        | Main _ -> ["mode", `String (if agents = [] && target = None then "conversation" else "task")]
        | _ -> [] in
      let updated = leave_failed_editor updated in
      let edited_fields = match edited with
        | Some failure -> ["retryFailure", Data.field "id" failure; "clientAfter", Data.field "clientAfter" failure]
        | None -> ["clientAfter", Option.fold ~none:`Null ~some:(fun id -> `String id) after] in
      let updated = match edited with
        | None -> updated
        | Some failure ->
          let failed = List.filter (fun row -> Data.string "id" row <> Data.string "id" failure)
            (failed_messages state_before_send) in
          {updated with view = `Assoc (("failedMessages", `List failed) ::
            List.remove_assoc "failedMessages" (Data.object_fields updated.view))} in
      let body = `Assoc (["id", `String id;
        "targetBotId", Option.fold ~none:`Null ~some:(fun id -> `String id) target;
        "body", `String body; "attachments", `List (List.map attachment_json files);
        "agent", agent; "agents", workflow; "timeZone", `String state.time_zone] @ mode @ edited_fields) in
      updated, request ~path:(key ^ "/messages") ~method_:"POST" ~body state
  | Send -> stay state
  | (Edit_failed id | Retry_failed id | Dismiss_failed id) as action ->
    (match List.find_opt (fun failure -> Data.string "id" failure = id) (failed_messages state) with
     | None -> stay state
     | Some failure ->
       let key = route state.page in
       let path = key ^ "/messages" in
       let fields = Data.object_fields failure in
       let view = `Assoc (("failedMessages", `List (List.filter
         (fun request -> Data.string "id" request <> id) (failed_messages state))) ::
         List.remove_assoc "failedMessages" (Data.object_fields state.view)) in
       match action with
       | Retry_failed _ ->
         let pending = `Assoc (("pending", `Bool true) :: List.remove_assoc "failure" (Data.object_fields (failed_row failure))) in
         let optimistic = (key, pending :: unsent state) :: List.remove_assoc key state.optimistic in
         let updated = {state with view; optimistic; last_send = Some (key, id)} in
         let body = `Assoc (("retryFailure", `String id) :: List.remove_assoc "failure" fields) in
         updated, request ~path ~method_:"POST" ~body updated
       | Edit_failed _ when editing_failed state = None ->
         let target = List.assoc_opt (Data.string "targetBotId" failure) (mentionable_bots state) in
         let bot = Option.fold ~none:"" ~some:(fun name -> "@" ^ J.to_string (`String name) ^ " ") target in
         let agents = match Data.list "agents" failure with
           | [] -> (match Data.string "agent" failure with "" -> [] | name -> [`String name])
           | names -> names in
         let prefix = List.filter_map (function `String agent -> Some ("@" ^ label agent ^ " ") | _ -> None) agents
           |> String.concat "" in
         let files = Data.list "attachments" failure |> List.map (fun file ->
           {uuid = Data.string "id" file; title = Data.string "name" file;
            local_path = Data.string "localPath" file; payload = Data.string "payload" file}) in
         let draft = draft_entry state in
         let editing = key, failure, draft, attachments state, task_mode state in
         let state = set_task_mode state key (Data.string "mode" failure = "task") in
         let updated = set_draft ~replace_mention:true (bot ^ prefix ^ Data.string "body" failure)
           {state with focus_request = not state.focus_request; editing_failure = Some editing;
             caret = None; active_mention = None} in
         stay (set_attachments updated key files)
       | Dismiss_failed _ ->
         let updated = {state with view} in
         updated, request ~path ~method_:"DISCARD" ~body:(`Assoc ["discardFailure", `String id]) updated
       | _ -> stay state)
  | Session_query value ->
    stay {state with sessions_query = value; sessions_searching = false; sessions_error = ""; sessions_anchor = None}
  | Search_sessions _ -> stay {state with sessions_searching = true; sessions_error = ""}
  | Session_anchor id -> stay {state with sessions_anchor = Some id}
  | Time_zone zone -> stay {state with time_zone = zone}
  | Rule_time _ | Rule_field _ when state.automation_save <> None -> stay state
  | Rule_time (hour, minute) ->
    let fields = Data.object_fields state.proposal in
    stay {state with proposal = `Assoc (["hour", `Int hour; "minute", `Int minute] @
      List.remove_assoc "hour" (List.remove_assoc "minute" fields)); automation_error = ""}
  | Name name -> stay {state with name}
  | Repository repository -> stay {state with repository}
  | Graph_target graph_target -> stay {state with graph_target}
  | Default_agent default_agent when default_agent = "" || is_configured state default_agent ->
    stay {state with default_agent}
  | Default_agent _ -> stay state
  | Save_bot ->
    let shared = "sharedGraphId", Option.fold ~none:`Null ~some:(fun id -> `String id) state.shared_graph in
    (match state.page, state.graph_id with
    | Create, Some graph when selected_graph = Some graph && String.trim state.name <> "" && List.mem graph state.graph_ids
        && (state.default_agent = "" || is_configured state state.default_agent) ->
      let graph_fields = match String.trim state.graph_target with
        | "" -> [] | target -> ["graphBlockId", `String target] in
      let body = `Assoc ([shared; "graphId", `String graph; "name", `String state.name; "repository", `String state.repository;
        "defaultAgent", `String state.default_agent] @ graph_fields) in
      let index = {state with page = Index} in
      index, request ~method_:"POST" ~body index
    | Settings id, _ when state.default_agent = "" || is_configured state state.default_agent ->
      let main = {state with page = Main id} in
      main, request ~method_:"PATCH" ~body:(`Assoc [shared; "defaultAgent", `String state.default_agent]) main
    | _ -> stay state)
  | Add_automation ->
    (match state.page with
     | Settings id when Data.field "canManage" state.view = `Bool true ->
       let proposal = `Assoc ["weekday", `Int 1; "hour", `Int 9; "minute", `Int 0;
         "timeZone", `String state.time_zone; "agent", `Null] in
       stay {state with page = Automation id; proposal; automation_from_settings = true;
         automation_save = None; automation_edit = None; automation_error = ""}
     | _ -> stay state)
  | Edit_automation proposal ->
    (match state.page with
     | (Main id | Settings id) when Data.field "canManage" state.view = `Bool true ->
       let from_settings = state.page = Settings id in
       let edit = if from_settings then Some (Data.string "id" proposal) else None in
       let proposal = if not from_settings then proposal else
         `Assoc (("timeZone", Data.field "time_zone" proposal) :: Data.object_fields proposal) in
       stay {state with page = Automation id; proposal; automation_from_settings = from_settings;
         automation_edit = edit; automation_save = None; automation_error = ""}
     | _ -> stay state)
  | Rule_field (key, value) ->
    (match state.proposal with `Assoc fields ->
      stay {state with proposal = `Assoc ((key, value) :: List.remove_assoc key fields); automation_error = ""}
    | _ -> stay state)
  | Save_automation ->
    (match state.page with
    | Automation id when state.automation_save = None && is_configured state (automation_agent state) ->
      let write_id = Session_types.fresh_squuid () in
      let path, method_ = match state.automation_edit with
        | Some rule -> bot_path id ^ "/automations/" ^ rule, "PATCH"
        | None -> bot_path id ^ "/automations", "POST" in
      let fields = Data.object_fields state.proposal in
      let rule_id = match Data.string "id" state.proposal with "" -> write_id | existing -> existing in
      let body = `Assoc (["id", `String write_id; "ruleId", `String rule_id] @
        List.remove_assoc "id" (List.remove_assoc "ruleId" fields)) in
      let updated = {state with automation_save = Some write_id; automation_error = ""} in
      updated, request ~path ~method_ ~body updated
    | _ -> stay state)
  | Toggle_automation (id, _) | Reuse_automation (id, _) | Run_automation id ->
    (match state.page with
     | Settings _ when Ref_text.is_uuid id ->
       let suffix = "/automations/" ^ id in
       let write option value = control_write ~suffix ~method_:"PATCH" ~body:(`Assoc [option, `Bool value]) state in
       (match action with
        | Toggle_automation (_, enabled) -> write "enabled" enabled
        | Reuse_automation (_, reuse) -> write "reuseThread" reuse
        | _ -> control_write ~suffix:(suffix ^ "/run") ~method_:"POST" ~body:`Null state)
     | _ -> stay state)
