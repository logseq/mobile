open Test_util

let bot_id = "25376367-2819-40cf-b976-f3188018c744"
let message_id = "62e2997c-b14f-4f7a-9a3a-80238f6cb675"
let route = "/bots/" ^ bot_id

let agents =
  `List (List.map (fun (name, available) -> `Assoc ["name", `String name; "available", `Bool available])
    ["devin", true; "codex", true; "pi", false])

let open_bot () =
  let main, _ = Bot_chat.update Bot_chat.empty (Bot_chat.Open (Bot_chat.Main bot_id)) in
  fst (Bot_chat.update main (Bot_chat.Receive (`Assoc ["route", `String route; "agents", agents])))


let config : Api.api_config =
  {base_url = "http://local.example"; graph_id = ""; graph_name = None;
   token = "x.eyJzdWIiOiJiMThmNDIwMy0xNmYwLTQzYjUtYWJjMC0zZWVhYzllYzczMmMifQ.x"}

let with_store test =
  let store = Filename.temp_file "logseq-bots" ".sqlite" in
  Fun.protect ~finally:(fun () -> Sys.remove store) (fun () -> test store)

let with_db store f =
  let db = Sqlite.open_session store in
  Fun.protect ~finally:(fun () -> Sqlite.close db) (fun () -> f db)

let command ?account ?before ?(method_ = "GET") ?path ?(body = `Null) db config route =
  let fields = ["route", `String route; "method", `String method_;
    "path", `String (Option.value ~default:route path); "body", body] in
  let fields = match before with None -> fields | Some cursor -> ("before", `String cursor) :: fields in
  match Bot_store.run ?account db ~config ~fresh_id:(fun () -> message_id) (`Assoc fields) with
  | Ok view -> view
  | Error error -> Alcotest.fail error

let sync db config reason send =
  let rec respond = function
    | Bot_store.Done result -> result
    | Bot_store.Send (request, _, resume) -> respond (resume (send request)) in
  respond (Bot_store.sync db ~config (Bot_store.scope config |> Option.get) reason ~changed:ignore)

let reply view = Some (Api.response 200 (Yojson.Basic.to_string (`Assoc view)))

let bot = `Assoc ["id", `String bot_id; "name", `String "Logseq"]

let offline_send_survives_reopen () =
  with_store (fun store ->
    let other_server = {config with base_url = "https://api-staging.logseq.io"} in
    let draft = with_db store (fun db -> command ~method_:"POST" ~path:(route ^ "/messages")
      ~body:(`Assoc ["body", `String "Fix navigation"; "agent", `String "codex"]) db config route) in
    check_eq [message_id]
      (List.map (Bot_store.string "id") (Bot_store.list "pending" draft));
    with_db store (fun db ->
      check_eq [] (Bot_store.list "pending" (command db other_server route));
      ignore (sync db config Bot_store.Account (fun _ -> None));
      check_eq [message_id] (List.map (Bot_store.string "id") (Bot_store.list "pending" (command db config route))));
    let delivered = ref [] in
    let stored = `Assoc ["id", `String message_id; "bot_id", `String bot_id;
      "seq", `String "12"; "body", `String "Fix navigation"] in
    with_db store (fun db ->
      ignore (sync db config Bot_store.Account (fun (request : Api.api_request) ->
        match request.body with
        | Some json ->
          delivered := Bot_store.string "id" (Yojson.Basic.from_string json) :: !delivered;
          reply ["message", stored]
        | None when request.url = config.base_url ^ "/bots" -> reply ["bots", `List [bot]; "agents", agents]
        | None -> reply ["bot", bot; "messages", `List [stored]; "more", `Bool false; "agents", agents])));
    check_eq [message_id] !delivered;
    with_db store (fun db ->
      let cached = command db config route in
      check_eq [] (Bot_store.list "pending" cached);
      check_eq agents (Bot_store.field "agents" cached);
      check_eq [stored] (Bot_store.list "messages" cached);
      let offline = {config with token = ""} in
      let account = (Created_by.of_token config.token |> Option.get).uuid in
      check_eq [stored] (Bot_store.list "messages" (command ~account db offline route));
      let unrelated_account = "cea54979-0963-4697-beb2-747ddc18fa0e" in
      check_eq [] (Bot_store.list "messages" (command ~account:unrelated_account db offline route));
      check_eq `Null (Bot_store.field "agents" (command db other_server route))))

let account_sync_populates_unopened_routes () =
  let session_id = "aa3551f5-1a5f-4138-a52e-124a1fb59fce" in
  let thread = route ^ "/sessions/" ^ session_id in
  let session count = `Assoc ["id", `String session_id; "bot_id", `String bot_id;
    "root_message_id", `String message_id; "reply_count", `Int count] in
  let message id seq fields =
    `Assoc (["id", `String id; "bot_id", `String bot_id; "seq", `String seq] @ fields) in
  let root = message message_id "1" ["body", `String "Run the checks"] in
  let child seq = message seq seq ["session_id", `String session_id] in
  let assert_sync db reason responses =
    let remaining = ref responses in
    ignore (sync db config reason (fun (request : Api.api_request) ->
      match !remaining with
      | [] -> Alcotest.fail ("Unexpected request " ^ request.url)
      | (path, result) :: rest ->
        check_eq (config.base_url ^ path) request.url;
        remaining := rest;
        result));
    check_eq [] !remaining in
  with_store (fun store ->
    with_db store (fun db ->
      assert_sync db Bot_store.Account
        ["/bots", reply ["bots", `List [bot]; "agents", agents];
         route, reply ["bot", bot; "sessions", `List [session 1]; "messages", `List [root]];
         thread, reply ["session", session 1; "root", root; "messages", `List [child "4"]; "more", `Bool true]]);
    with_db store (fun db ->
      check_eq [bot] (Bot_store.list "bots" (command db config "/bots"));
      check_eq [session 1] (Bot_store.list "sessions" (command db config route));
      let cached = command db config thread in
      check_eq root (Bot_store.field "root" cached);
      check_eq [child "4"] (Bot_store.list "messages" cached);
      check_eq (`String "4") (Bot_store.field "fetchOlder" (command ~before:"4" db config thread));
      assert_sync db (Bot_store.History (thread, 4L))
        [thread ^ "?before=4", reply ["session", session 1; "root", root; "messages", `List [child "3"]]];
      check_eq [child "3"] (Bot_store.list "messages" (command ~before:"4" db config thread));
      assert_sync db Bot_store.Account
        ["/bots", reply ["bots", `List [bot]];
         route ^ "?after=1", reply ["bot", bot; "sessions", `List [session 1]; "messages", `List []]];
      assert_sync db (Bot_store.Changed (bot_id, Some session_id))
        ["/bots", reply ["bots", `List [bot]];
         route ^ "?after=1", reply ["bot", bot; "sessions", `List [session 2]; "messages", `List []];
         thread ^ "?after=4", reply ["session", session 2; "root", root; "messages", `List [child "5"]]];
      check_eq [child "3"; child "4"; child "5"] (Bot_store.list "messages" (command db config thread));
      assert_sync db Bot_store.Account ["/bots", reply ["bots", `List []]];
      check_eq [] (Bot_store.list "bots" (command db config "/bots"));
      check_eq [] (Bot_store.list "sessions" (command db config route));
      check_eq [] (Bot_store.list "messages" (command db config thread))))

let navigation_uses_only_local_effects () =
  let open Model in
  let initial = update (initial ()) (ApplyAuthentication ("signedIn", None)) in
  let syncing = update initial (SyncBots Bot_store.Account) in
  check_eq true (List.exists (function BotsSyncEffect _ -> true | _ -> false) syncing.pending_effects);
  let assert_local state =
    check_eq [`String "GET"] (List.filter_map (function
      | BotsEffect (_, payload) -> Some (Bot_store.field "method" (Yojson.Basic.from_string payload))
      | BotsSyncEffect _ -> Alcotest.fail "Navigation enqueued network sync"
      | _ -> None) state.pending_effects) in
  assert_local (update initial ShowBots);
  let cached_index = update initial (BotsAction (Bot_chat.Receive
    (`Assoc ["route", `String "/bots"; "bots", `List [bot]]))) in
  assert_local (update cached_index ShowBots);
  assert_local (update initial (BotsAction (Bot_chat.Open (Bot_chat.Main bot_id))));
  assert_local (update initial (BotsAction (Bot_chat.Open (Bot_chat.Thread (bot_id, message_id)))));
  let main = open_bot () in
  let _, request = Bot_chat.update main (Bot_chat.Open (Bot_chat.Sessions (bot_id, false))) in
  check_eq None request

let refresh_agents_preserves_the_bot_and_its_settings_draft () =
  let send request =
    check_eq (config.base_url ^ route ^ "?before=0") request.Api.url;
    check_eq "GET" request.method_;
    reply ["agents", agents] in
  with_store (fun store -> with_db store (fun db ->
    let main = open_bot () in
    let main = Bot_chat.receive main (`Assoc ["route", `String route; "bot", bot;
      "canManage", `Bool true]) in
    let settings = fst (Bot_chat.update main (Bot_chat.Open (Bot_chat.Settings bot_id))) in
    let settings = fst (Bot_chat.update settings (Bot_chat.Default_agent "devin")) in
    let result = sync db config (Bot_store.Agents route) send in
    let reports = Bot_store.list "reports" result in
    let updated = List.fold_left Bot_chat.receive settings reports in
    check_eq ["devin"; "codex"] (Bot_chat.configured_agents updated);
    check_eq "devin" updated.default_agent;
    check_eq bot (Bot_chat.selected_bot updated);
    let failed = sync db config (Bot_store.Agents route) (fun _ -> None) in
    let updated = List.fold_left Bot_chat.receive updated (Bot_store.list "reports" failed) in
    check_eq ["devin"; "codex"] (Bot_chat.configured_agents updated);
    check_eq "Could not refresh agents." (Bot_store.string "agentRefreshError" updated.view)))

let main_chat_and_tasks_use_distinct_routes () =
  let send state draft =
    let drafted, _ = Bot_chat.update state (Bot_chat.Draft draft) in
    match snd (Bot_chat.update drafted Bot_chat.Send) with
    | Some request -> Yojson.Basic.from_string request
    | None -> Alcotest.fail "Expected a chat request" in
  let main = open_bot () in
  let request = send main "Fix navigation" in
  check_eq `Null (Bot_store.field "agent" (Bot_store.field "body" request));
  check_eq "conversation" (Bot_store.string "mode" (Bot_store.field "body" request));
  let unconfigured = Bot_store.field "body" (send main "@Pi Fix navigation") in
  check_eq `Null (Bot_store.field "agent" unconfigured);
  check_eq "@Pi Fix navigation" (Bot_store.string "body" unconfigured);
  let request = send main "@Pi triage; @codex Fix navigation" in
  check_eq "@Pi triage; Fix navigation" (Bot_store.string "body" (Bot_store.field "body" request));
  check_eq "codex" (Bot_store.string "agent" (Bot_store.field "body" request));
  check_eq "task" (Bot_store.string "mode" (Bot_store.field "body" request));
  let task, _ = Bot_chat.update main Bot_chat.New_task in
  let task = Bot_chat.receive task (`Assoc ["route", `String route;
    "bot", `Assoc ["id", `String bot_id; "default_agent", `String "codex"]]) in
  let default_task = Bot_store.field "body" (send task "Run without an explicit mention") in
  check_eq "task" (Bot_store.string "mode" default_task);
  check_eq "codex" (Bot_store.string "agent" default_task);
  let workflow = Bot_store.field "body" (send main "@Codex @Devin @codex Review navigation") in
  check_eq [`String "codex"; `String "devin"] (Bot_store.list "agents" workflow);
  check_eq "Review navigation" (Bot_store.string "body" workflow);
  check_eq "codex" (Bot_store.string "agent" workflow);
  let thread, _ = Bot_chat.update main (Bot_chat.Open (Bot_chat.Thread (bot_id, message_id))) in
  let reply = send thread "Check Android as well" in
  check_eq (route ^ "/sessions/" ^ message_id ^ "/messages") (Bot_store.string "path" reply);
  check_eq `Null (Bot_store.field "agent" (Bot_store.field "body" reply));
  let thread_route = route ^ "/sessions/" ^ message_id in
  let thread, _ = Bot_chat.update thread (Bot_chat.Receive (`Assoc ["route", `String thread_route; "agents", agents])) in
  let forwarded = send thread "@Codex Review the earlier reply" in
  check_eq (thread_route ^ "/messages") (Bot_store.string "path" forwarded);
  check_eq "codex" (Bot_store.string "agent" (Bot_store.field "body" forwarded))


let mentions_complete_inside_the_draft () =
  let update state action = fst (Bot_chat.update state action) in
  let main = open_bot () in
  let typed = update main (Bot_chat.Draft "@") in
  check_eq (Some {Bot_chat.start = 0; stop = 1; query = ""}) typed.active_mention;
  let narrowed = update typed (Bot_chat.Draft "@Co") in
  check_eq (Some {Bot_chat.start = 0; stop = 3; query = "co"}) narrowed.active_mention;
  let selected = update narrowed (Bot_chat.Select_agent "codex") in
  check_eq "@Codex " (Bot_chat.draft selected);
  check_eq 0 (Bot_chat.mention_revision narrowed);
  check_eq 1 (Bot_chat.mention_revision selected);
  let thread = update selected (Bot_chat.Open (Bot_chat.Thread (bot_id, message_id))) in
  check_eq 0 (Bot_chat.mention_revision thread);
  check_eq 1 (Bot_chat.mention_revision (update thread Bot_chat.Back));
  check_eq None selected.active_mention;
  check_eq (Some "codex", "") (Bot_chat.mentions selected);
  let before = update main (Bot_chat.Draft "Fix the navigation") in
  let editing = update before (Bot_chat.Draft "Fix @dthe navigation") in
  let completed = update editing (Bot_chat.Select_agent "devin") in
  check_eq "Fix @Devin the navigation" (Bot_chat.draft completed);
  check_eq (Some "devin", "Fix the navigation") (Bot_chat.mentions completed);
  let inside_email = update main (Bot_chat.Draft "name@devin") in
  check_eq None inside_email.active_mention;
  check_eq (None, "name@devin") (Bot_chat.mentions inside_email);
  let dismissed = update narrowed Bot_chat.Dismiss_mentions in
  check_eq "@Co" (Bot_chat.draft dismissed);
  check_eq None dismissed.active_mention;
  let reopened = update dismissed Bot_chat.Pick_agent in
  check_eq narrowed.active_mention reopened.active_mention;
  check reopened.focus_request

let bot_handoff_and_attachment_are_bound_to_the_draft () =
  let main_route = route in
  let open Bot_chat in
  let apply state action = fst (update state action) in
  let target = "20926f2b-927d-4ce0-9885-77f09176c9c8" in
  let main = apply (open_bot ()) (Receive (`Assoc ["route", `String main_route;
    "mentionableBots", `List [`Assoc ["id", `String target; "name", `String "Logseq QA"]]])) in
  let main = apply (apply main (Draft "@Log")) (Select_bot target) in
  let main = apply main (Draft (draft main ^ "@codex Check this file")) in
  check_eq (["codex"], Some target, "Check this file") (recipients main);
  let thread_page = Thread (bot_id, message_id) in
  let file = {uuid = message_id; title = "demo.txt"; local_path = "/tmp/demo.txt"; payload = "{}"} in
  let thread = apply (apply main (Open thread_page)) (Stage_attachment (main_route, file)) in
  check_eq [] (attachments thread);
  let back = apply thread Back in
  check_eq [file] (attachments back)

let sending_is_visible_before_acknowledgement () =
  let main = open_bot () in
  let modeled, _ = Bot_chat.update main (Bot_chat.Draft "@Codex Check the layout") in
  let sent, wire = Bot_chat.update modeled Bot_chat.Send in
  let payload = Option.get wire |> Yojson.Basic.from_string |> Bot_store.field "body" in
  let id = Bot_store.string "id" payload in
  check (Ref_text.is_uuid id);
  check_eq (Some id) (Bot_chat.latest_send sent);
  check_eq "" (Bot_chat.draft sent);
  let optimistic = match Bot_chat.messages sent with [row] -> row | _ -> Alcotest.fail "Expected an immediate message" in
  check_eq id (Bot_store.string "id" optimistic);
  check_eq "Check the layout" (Bot_store.string "body" optimistic);
  check_eq (`Bool true) (Bot_store.field "pending" optimistic);
  let receive state fields =
    fst (Bot_chat.update state (Bot_chat.Receive (`Assoc (("route", `String route) :: fields)))) in
  let stale = receive sent ["pending", `List []; "messages", `List []] in
  check_eq [optimistic] (Bot_chat.messages stale);
  let persisted = receive stale ["pending", `List [optimistic]] in
  check_eq [optimistic] (Bot_chat.messages persisted);
  let confirmed = `Assoc ["id", `String id; "author", `String "user";
    "body", `String "Check the layout"; "seq", `String "91"] in
  let ack = receive persisted ["pending", `List [optimistic]; "acknowledged", `List [confirmed]] in
  check_eq [confirmed] (Bot_chat.messages ack);
  let thread, _ = Bot_chat.update sent (Bot_chat.Open (Bot_chat.Thread (bot_id, message_id))) in
  check_eq [] (Bot_chat.messages thread);
  check_eq None (Bot_chat.latest_send thread)

let sessions_filter_by_title_within_scope () =
  let session id status title = `Assoc ["id", `String id; "status", `String status;
    "title", `String title; "agent", `String "Reviewer"] in
  let sessions = [session "pending" "needs_input" "  Logseq [QA] 导航  ";
    session "completed" "completed" "Logseq [QA] 导航";
    session "other" "needs_input" "Graph 導航"] in
  let matches ~needs query =
    List.filter (Bot_chat.session_matches ~needs ~query) sessions |> List.map (Bot_store.string "id") in
  check_eq ["pending"; "completed"] (matches ~needs:false "  [qa] 导  ");
  check_eq ["pending"] (matches ~needs:true "  [qa] 导  ");
  check_eq ["other"] (matches ~needs:true "導航");
  check_eq [] (matches ~needs:true "Reviewer");
  check_eq [] (matches ~needs:true "[qa] 導");
  check_eq ["pending"; "other"] (matches ~needs:true " \t ")

let returning_reuses_the_loaded_bot_pages () =
  let open Bot_chat in
  let apply state action = fst (update state action) in
  let index = apply empty (Receive (`Assoc ["route", `String "/bots"; "bots", `List [bot]])) in
  let browse bot_page = apply index (Open bot_page) in
  let message seq = `Assoc ["id", `String (string_of_int seq); "seq", `Int seq] in
  let older = message 1 and latest = message 2 in
  let receive state messages = apply state (Receive (`Assoc [
    "route", `String (route (Main bot_id)); "bot", bot; "messages", `List messages; "more", `Bool false])) in
  let main = receive (browse (Main bot_id)) [older; latest] in
  let sessions = apply main (Open (Sessions (bot_id, false))) in
  let thread = apply sessions (Open (Thread (bot_id, message_id))) in
  let restored, refresh = update thread Back in
  check_eq sessions.page restored.page;
  check_eq sessions.view restored.view;
  check (refresh <> None);
  let refreshed = receive restored [latest] in
  check_eq [older; latest] (messages refreshed);
  let index_after_back = apply thread (Back_steps 3) in
  check_eq index.view index_after_back.view;
  check_eq [] index_after_back.covered_views;
  let reopened = apply index_after_back (Open (Thread (bot_id, message_id))) in
  check_eq `Null reopened.view

let bot_creation_uses_the_current_graph () =
  let open Bot_chat in
  let graph = "28934400-6a74-7d92-8b2d-06508fff7207" in
  let other = "28934400-6a75-7f11-9d01-0fc9b117c92c" in
  let index, _ = update empty (Receive (`Assoc ["route", `String "/bots";
    "graphIds", `List [`String graph; `String other]; "shareableGraphs", `List [`String graph]])) in
  let form, _ = update ~selected_graph:graph index (Open Create) in
  let form, _ = update form (Name "Mobile") in
  check_eq None (snd (update form Save_bot));
  check_eq None (snd (update ~selected_graph:other form Save_bot));
  let form, _ = update form (Share_graph true) in
  let request = snd (update ~selected_graph:graph form Save_bot) |> Option.get |> Yojson.Basic.from_string in
  let body = Bot_store.field "body" request in
  check_eq graph (Bot_store.string "graphId" body);
  check_eq graph (Bot_store.string "sharedGraphId" body)

let foreground_sync_only_follows_the_open_devin_thread () =
  let thread = Bot_store.thread_path bot_id message_id in
  let page = Bot_chat.Thread (bot_id, message_id) in
  let bots agent = {Bot_chat.empty with page;
    view = `Assoc ["session", `Assoc ["agent", `String agent]]} in
  let initial = {(Model.initial ()) with authentication_state = "signedIn";
    destination = Model.BotsDestination; bots = bots "devin"} in
  let action = Model.SyncBots (Bot_store.Foreground thread) in
  check_eq (Some thread) (Model.visible_devin_thread initial);
  let active = Model.update initial action in
  check_eq 1 (List.length active.pending_effects);
  check_eq [] (Model.update active action).bots.sync_queue;
  let back = Model.update initial (Model.BotsAction Bot_chat.Back) in
  check_eq back.pending_effects (Model.update back action).pending_effects;
  let cursor = {initial with bots = bots "cursor"} in
  check_eq [] (Model.update cursor action).pending_effects;
  with_store (fun store -> with_db store (fun db ->
    let session = `Assoc ["id", `String message_id; "bot_id", `String bot_id;
      "agent", `String "devin"; "status", `String "needs_input"] in
    let message = `Assoc ["id", `String message_id; "bot_id", `String bot_id;
      "session_id", `String message_id; "seq", `String "17"; "body", `String "Web follow-up"] in
    let get expected messages (request : Api.api_request) =
      check_eq (config.base_url ^ thread ^ expected) request.url;
      reply ["session", session; "messages", `List messages; "more", `Bool false] in
    ignore (sync db config (Bot_store.Foreground thread) (get "?follow=1" [message]));
    check_eq [message] (Bot_store.list "messages" (command db config thread));
    ignore (sync db config (Bot_store.Foreground thread) (get "?after=17&follow=1" []))))

let streaming_reply_stays_out_of_messages () =
  let open Bot_chat in
  let thread = Thread (bot_id, message_id) in
  let session = `Assoc ["status", `String "running"] in
  let state = {empty with page = thread; view = `Assoc ["session", session]} in
  let sent = `Assoc ["botId", `String bot_id; "sessionId", `String message_id;
    "runId", `String message_id; "agent", `String "pi"; "text", `String "Partial text"; "revision", `Int 2] in
  let state, command = update state (Preview sent) in
  check_eq None command;
  check_eq sent state.preview;
  let delayed = `Assoc (("revision", `Int 1) :: List.remove_assoc "revision" (Bot_store.object_fields sent)) in
  let still_current, _ = update state (Preview delayed) in
  check_eq sent still_current.preview;
  check_eq [] (messages state);
  let inactive, _ = update state Back in
  check_eq `Null inactive.preview;
  let final = `Assoc ["id", `String bot_id; "in_reply_to", `String message_id;
    "seq", `Int 1; "body", `String "Complete reply"] in
  let finished = receive state (`Assoc ["route", `String (route thread);
    "session", session; "messages", `List [final]]) in
  check_eq `Null finished.preview;
  check_eq [final] (messages finished);
  let late, _ = update finished (Preview sent) in
  check_eq `Null late.preview

let main_previews_and_automation_controls () =
  let open Bot_chat in
  let main = open_bot () in
  let route = route main.page in
  let conversation = `Assoc ["id", `String message_id] in
  let run state = `Assoc ["id", `String message_id; "state", `String state] in
  let view = `Assoc ["route", `String route; "canManage", `Bool true;
    "conversation", conversation; "conversationRuns", `List [run "working"]] in
  let main = receive main view in
  let event = `Assoc ["botId", `String bot_id; "runId", `String message_id; "conversation", `Bool true;
    "agent", `String "codex"; "parts", `List [`String "First"; `String "Second"]; "revision", `Int 2] in
  let streamed, _ = update main (Preview event) in
  check_eq [(message_id, event)] streamed.conversation_previews;
  check_eq [] (messages streamed);
  let completed = receive streamed (`Assoc ["route", `String route; "conversationRuns", `List [run "done"]]) in
  check_eq [] completed.conversation_previews;
  check_eq [] (fst (update completed (Preview event))).conversation_previews;
  let reset = snd (update main Start_fresh) |> Option.get |> Yojson.Basic.from_string in
  check_eq (route ^ "/conversation/reset") (Bot_store.string "path" reset);
  check_eq message_id (Bot_store.string "contextId" (Bot_store.field "body" reset));
  let settings, _ = update main (Open (Settings bot_id)) in
  let form, _ = update settings Add_automation in
  check_eq (Automation bot_id) form.page;
  check_eq (Some (Settings bot_id)) (parent_page form form.page);
  check_eq "UTC" (Bot_store.string "timeZone" form.proposal)

let rejected_send_survives_reopen_and_keeps_new_draft () =
  let open Bot_chat in
  let initial_draft, _ = update (open_bot ()) (Draft "First request") in
  let sent, wire_command = update initial_draft Send in
  let wire_command = Yojson.Basic.from_string (Option.get wire_command) in
  let next, _ = update sent (Draft "Keep typing") in
  let main_route = Bot_chat.route sent.page in
  with_store (fun store ->
    let request = Data.field "body" wire_command in
    let error = "Choose an available Default Agent" in
    let failure = with_db store (fun db ->
      ignore (Bot_store.run db ~config ~fresh_id:(fun () -> message_id) wire_command);
      let result = sync db config Data.Account (fun (request : Api.api_request) ->
        if request.method_ = "POST" then Some (Api.response 409 (Data.to_json (`Assoc ["error", `String error])))
        else None) in
      Data.list "reports" result |> List.find (fun report -> Data.list "rejected" report <> [])) in
    let failed = receive next failure in
    check_eq "Keep typing" (Bot_chat.draft failed);
    check_eq ["First request"] (List.map (Data.string "body") (messages failed));
    let id = Data.string "id" request in
    let editing = fst (update failed (Edit_failed id)) in
    check_eq "First request" (Bot_chat.draft editing);
    check_eq "Keep typing" (Bot_chat.draft (fst (update editing Cancel_failed_edit)));
    let edited, edit = update (fst (update editing (Draft "Edited first request"))) Send in
    let edited_request = Data.field "body" (Yojson.Basic.from_string (Option.get edit)) in
    check_eq "Edited first request" (Data.string "body" edited_request);
    check_eq id (Data.string "retryFailure" edited_request);
    check_eq "Keep typing" (Bot_chat.draft edited);
    with_db store (fun db ->
      let cached = command db config main_route in
      let id = Data.string "id" request in
      check_eq [id] (List.map (Data.string "id") (Data.list "failedMessages" cached));
      let retried, wire = update failed (Retry_failed id) in
      check_eq "Keep typing" (Bot_chat.draft retried);
      let wire = Yojson.Basic.from_string (Option.get wire) in
      let cache = Bot_store.run db ~config ~fresh_id:(fun () -> message_id) wire |> Result.get_ok in
      check_eq [] (Data.list "failedMessages" cache);
      check_eq [id] (List.map (Data.string "id") (Data.list "pending" cache))))

let automation_form_waits_for_confirmation () =
  let open Bot_chat in
  let state = open_bot () in
  let main_route = Bot_chat.route state.page in
  let state = receive state (`Assoc ["route", `String main_route; "canManage", `Bool true;
      "bot", `Assoc ["id", `String bot_id; "default_agent", `String "codex"]]) in
  let step state event = fst (update state event) in
  let form = step (step (step state (Time_zone "Asia/Shanghai")) (Open (Settings bot_id))) Add_automation in
  check_eq "Asia/Shanghai" (Data.string "timeZone" form.proposal);
  let pending = step (step form (Rule_field ("prompt", `String "Summarize new issues"))) Save_automation in
  check_eq (Automation bot_id) pending.page;
  let report error = `Assoc ["route", `String main_route;
    "automationSave", `String (Option.get pending.automation_save); "automationError", error] in
  let invalid = receive pending (report (`String "Invalid time zone")) in
  check_eq (Automation bot_id) invalid.page;
  check_eq "Invalid time zone" invalid.automation_error;
  check_eq (Settings bot_id) (receive pending (report `Null)).page

let composer_waits_for_ime_commit_and_tracks_the_caret () =
  let open Bot_chat in
  let step state action = fst (update state action) in
  let main = open_bot () in
  let committed = step main (Native_draft ("Check ", 6)) in
  let marked = step committed (Native_draft ("Check nihao", -1)) in
  check_eq "Check " (draft marked);
  check_eq None (snd (update marked Send));
  check_eq "Check " (draft (step marked Pick_agent));
  let complete = step marked (Native_draft ("Check 你好", 8)) in
  check_eq "Check 你好" (draft complete);
  check (snd (update complete Send) <> None);
  let text = "Check @co and send logs" in
  let middle = step complete (Native_draft (text, 9)) in
  check_eq (Some {start = 6; stop = 9; query = "co"}) middle.active_mention;
  let moved = step middle (Caret (String.length text)) in
  check_eq None moved.active_mention;
  check_eq text (draft (step moved (Select_agent "codex")));
  let oversized = step main (Draft (String.make (message_limit + 1) 'x')) in
  check_eq None (snd (update oversized Send))

let selecting_a_second_bot_replaces_the_first () =
  let open Bot_chat in
  let step state action = fst (update state action) in
  let first = bot_id and second = message_id in
  let name id title = `Assoc ["id", `String id; "name", `String title] in
  let main = open_bot () in
  let main = receive main (`Assoc ["route", `String (route main.page);
    "mentionableBots", `List [name first "Android QA"; name second "Release Notes"]]) in
  let pasted = step main (Draft {|Summarize @"Android QA" @"Release Notes"|}) in
  check (routing pasted).multiple_bots;
  check_eq None (snd (update pasted Send));
  let working = step (step main (Draft "Summarize @")) (Select_bot first) in
  let working = step (step working Pick_agent) (Select_bot second) in
  check_eq {agents = []; bot = Some second; multiple_bots = false; body = "Summarize"} (routing working);
  check_eq false (String_kit.includes ~sub:"Android QA" (draft working))

let composer_draft_is_local_and_cleared_with_the_outbox () =
  with_store (fun store ->
    let snapshot = `Assoc ["text", `String "Keep this draft"; "task", `Bool true;
      "files", `List [`Assoc ["id", `String message_id; "name", `String "missing.txt";
        "localPath", `String (store ^ ".missing")]]] in
    with_db store (fun db ->
      ignore (sync db config Bot_store.Account (fun (request : Api.api_request) ->
        if request.url = config.base_url ^ "/bots" then reply ["bots", `List [bot]]
        else reply ["bot", bot; "messages", `List []]));
      ignore (command db config route ~method_:"DRAFT" ~body:snapshot));
    with_db store (fun db ->
      let stored = command db config route in
      let state = Bot_chat.receive (open_bot ()) stored in
      check_eq "Keep this draft" (Bot_chat.draft state);
      check (Bot_chat.task_mode state);
      check (Bot_chat.invalid_files state);
      let foreign = {config with base_url = "http://other.example"} in
      check_eq `Null (Bot_store.field "composerDraft" (command db foreign route));
      let write = `Assoc ["route", `String route; "method", `String "POST"; "path", `String (route ^ "/messages");
        "body", `Assoc ["body", `String "Dispatched"]; "composerDraft", `Null] in
      ignore (Bot_store.run db ~config ~fresh_id:(fun () -> message_id) write |> Result.get_ok));
    with_db store (fun db ->
      let current = command db config route in
      check_eq `Null (Bot_store.field "composerDraft" current);
      check_eq ["Dispatched"] (List.map (Bot_store.string "body") (Bot_store.list "pending" current))))

let cases =
  [case "composer waits for IME commit and keeps the mention near the caret" composer_waits_for_ime_commit_and_tracks_the_caret;
   case "selecting a second Bot replaces the first" selecting_a_second_bot_replaces_the_first;
   case "composer draft is account scoped and clears with its outbox write" composer_draft_is_local_and_cleared_with_the_outbox;
   case "a rejected send survives reopen and preserves the next draft" rejected_send_survives_reopen_and_keeps_new_draft;
   case "automation creation keeps the draft until the server confirms" automation_form_waits_for_confirmation;
   case "offline send replays the same ID after reopening SQLite" offline_send_survives_reopen;
   case "account sync fills unopened routes and keeps earlier messages in SQLite" account_sync_populates_unopened_routes;
   case "Bot, Session and thread navigation uses local data" navigation_uses_only_local_effects;
   case "manual Agent refresh reads one Bot without changing its settings draft" refresh_agents_preserves_the_bot_and_its_settings_draft;
   case "foreground sync follows only the open Devin thread" foreground_sync_only_follows_the_open_devin_thread;
   case "plain chat, new tasks and thread replies use the intended routes" main_chat_and_tasks_use_distinct_routes;
   case "selecting an inline Agent replaces the query and preserves the rest of the draft" mentions_complete_inside_the_draft;
   case "handoffs and late attachment results stay in their own draft" bot_handoff_and_attachment_are_bound_to_the_draft;
   case "outgoing messages render immediately and reconcile with a stable ID" sending_is_visible_before_acknowledgement;
   case "streaming replies use transient state and late previews cannot replace a reply" streaming_reply_stays_out_of_messages;
   case "main chat previews stay transient and settings can open the automation form" main_previews_and_automation_controls;
   case "session title search preserves the selected scope" sessions_filter_by_title_within_scope;
   case "Back preserves the loaded Bot views and earlier message rows" returning_reuses_the_loaded_bot_pages;
   case "creating a Bot binds it to the current Graph" bot_creation_uses_the_current_graph]
