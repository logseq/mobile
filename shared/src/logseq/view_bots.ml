open Lui_elements
module Chat = Bot_chat
module Data = Bot_store

let dispatch send action = ignore (send (Model.BotsAction action))
let tr source value = View_base.tr (Signal.sample source) value
let chat source =
  Signal.map (fun (current : Model.logseq_model) -> current.bots) source |> Signal.cutoff (==)

let colors =
  let adaptive light dark = Lui_ui.Adaptive {light; dark} in
  let wall = adaptive "#FAFCFB" "#15191B" in
  [
    "background", wall;
    "surface", wall;
    "bots-wall", wall;
    "bots-panel", adaptive "#FFFFFF" "#22282B";
    "bots-chip", adaptive "#EDF3F2" "#292F32";
    "bots-ink", adaptive "#182524" "#EFF4F2";
    "bots-muted", adaptive "#586C68" "#A6B1AF";
    "bots-accent", adaptive "#236964" "#A5DAD0";
    "bots-action-ink", adaptive "#FFFFFF" "#162D2A";
    "bots-own", adaptive "#D9EFEC" "#214D4A";
    "bots-own-ink", adaptive "#173B36" "#F2FFFC";
    "bots-warning", adaptive "#91511C" "#F2B77D";
    "bots-avatar-teal", adaptive "#D7F0EA" "#345E57";
    "bots-avatar-blue", adaptive "#E0E8FC" "#414E76";
    "bots-avatar-plum", adaptive "#F3E5F5" "#684764";
    "bots-avatar-sand", adaptive "#F6EBD5" "#6D543C";
    "bots-avatar-ink", adaptive "#293D3A" "#F7FCFA";
  ]

let avatar size ~id name =
  let initials name =
    let first word = if word <> "" && Char.code word.[0] < 128 then
      Some (String.make 1 (Char.uppercase_ascii word.[0])) else None in
    match String.split_on_char ' ' name |> List.filter_map first with
    | first :: second :: _ -> first ^ second
    | [first] -> first
    | [] -> "B" in
  let tones = [|"bots-avatar-teal"; "bots-avatar-blue"; "bots-avatar-plum"; "bots-avatar-sand"|] in
  let role = String.lowercase_ascii name in
  let tone =
    if String.starts_with ~prefix:"qa " role then tones.(3)
    else if String.starts_with ~prefix:"technical " role then tones.(1)
    else if String.starts_with ~prefix:"product " role then tones.(2)
    else tones.(Hashtbl.hash id mod Array.length tones) in
  column ~width:size ~height:size ~corner_radius:(size * 3 / 10)
    ~background:tone ~main:`center ~cross:`center [
    text ~value:(initials name) ~font_size:(if size > 36 then "15" else "11")
      ~foreground:"bots-avatar-ink" ~letter_spacing:0.5 ~font_weight:700 [];
  ]

let icon_control source send image label id event =
  icon_button ~icon:(`app image) ~variant:`ghost ~width:44 ~height:44 ~padding:0
    ~background:"bots-chip" ~corner_radius:22 ~foreground:"bots-ink"
    ~label:(tr source label) ~accessibility_identifier:id
    ~on_press:(fun () -> dispatch send event) []

let action source send ?(variant = `outline) ?disabled_signal title id event =
  let label = tr source title in
  let width = max 48 (min 180 (String_kit.utf16_length label * 8 + 20)) in
  button ~text:label ~size:`sm ~variant ~foreground:"bots-ink" ~min_height:44 ~min_width:width
    ~padding_horizontal:8 ~accessibility_identifier:id ?disabled_signal
    ~on_press:(fun () -> dispatch send event) []

let heading ~back title =
  row ~cross:`center ~gap:12 ~padding_vertical:8 (back @ [
    text ~value:title ~grow:1.0 ~min_width:96 ~foreground:"bots-ink"
      ~font_size:"21" ~font_weight:700 ~truncate:true [];
  ])

let mention_row source send ?selected ?caption ~identifier ~id title event =
  button ~text:"" ~label:title ~variant:`ghost ~padding:0 ~min_height:47
    ?selected_signal:selected ~accessibility_identifier:identifier
    ~on_press:(fun () -> dispatch send event) [
    row ~grow:1.0 ~min_height:47 ~padding_horizontal:12 ~cross:`center ~gap:10 [
      avatar 28 ~id title;
      column ~grow:1.0 ~cross:`stretch [
        text ~value:title ~text_alignment:`start ~style_class:"body" ~foreground:"bots-ink" [];
      ];
      (match caption with None -> box [] | Some value ->
        text ~value ~font_size:"12" ~foreground:"bots-muted" []);
      (match selected with None -> box [] | Some test ->
        if_ ~test (icon ~name:(`app "selection-done") ~width:18 ~height:18 ~foreground:"bots-accent" []));
    ];
  ]

let agent_row source send ?selected ?caption name event =
  mention_row source send ?selected ?caption ~identifier:("bots.agent." ^ name) ~id:name (Chat.label name) event

let mention_picker source send bots =
  let title label = text ~value:(tr source label) ~padding_horizontal:12 ~padding_vertical:6
    ~font_size:"12" ~font_weight:650 ~foreground:"bots-muted" [] in
  let matching query name =
    String.lowercase_ascii name |> String.split_on_char ' ' |> List.exists (String.starts_with ~prefix:query) in
  let request = Signal.map (fun state ->
    Option.map (fun (mention : Chat.mention) ->
      let default = match state.Chat.page with Chat.Thread _ -> Data.string "agent" (Chat.session state)
        | _ -> Chat.bot_default state in
      let cramped = Chat.attachments state <> [] || String.length (Chat.draft state) > 100
        || List.length (String.split_on_char '\n' (Chat.draft state)) > 3 in
      mention.query, default, Chat.configured_agents state, Chat.mentionable_bots state, cramped) state.Chat.active_mention)
      bots |> Signal.cutoff (=) in
  let visible = Signal.map Option.is_some request in
  if_ ~test:visible (reactive (function
    | None -> box []
    | Some (query, default, agents, candidates, cramped) ->
      let names = List.filter (matching query) agents in
      let names = if List.mem default names then default :: List.filter ((<>) default) names else names in
      let bots = List.filter (fun (_, name) -> matching query name) candidates in
      let rows = (match names with [] -> [] | _ -> title "Agents" :: List.map (fun name ->
        agent_row source send ?caption:(if name = default then Some (tr source "Default") else None)
          name (Chat.Select_agent name)) names) @
        (match bots with [] -> [] | _ -> title "Bots" :: List.map (fun (id, name) ->
          mention_row source send ~identifier:("bots.mention." ^ id) ~id name (Chat.Select_bot id)) bots) in
      let rows = if rows = [] then
        [text ~value:(tr source "No matches") ~font_size:"14" ~padding:12 ~foreground:"bots-muted" []]
        else rows in
      let height = if cramped then 120 else 192 in
      column ~width:260 ~padding:5 ~corner_radius:20 ~background:"bots-panel"
        ~border_color:"bots-chip" ~border_width:1 ~accessibility_identifier:"bots.mention-picker"
        (if List.length rows * 47 <= height then rows else [scroll ~height [column rows]])) request)

let reply_markup ~id ~display nodes =
  let plain = text ~value:display ~font_size:"16" ~foreground:"bots-ink" ~text_alignment:`start [] in
  if List.for_all (function Markup.Markup_text _ -> true | _ -> false) nodes then plain
  else custom (fun context parent ->
    let content =
      match Lui_ui.host context with
      | Lui_protocol.SwiftUIHost | Lui_protocol.KotlinHost ->
        let markup = `List (List.map Markup.node_to_yojson nodes) in
        let row = Response_snapshot.related_row (`Assoc [
          "uuid", `String id; "title", `String display; "markup", markup]) in
        (match row with
         | Some row ->
           View_base.rich_block_content ~interaction:"read-only" ~show_code_language:false
             (Signal.constant context.Lui_ui.ui_scheduler row) ~on_event:(fun _ -> ())
         | None -> plain)
      | _ -> plain in
    mount context ?parent content)

let message_card source send bots ~thread message =
  let sender = Data.string "author" message in
  let outgoing = sender = "user" && Data.field "is_mine" message <> `Bool false in
  let id = Data.string "id" message in
  let failure = Data.string "failure" message in
  let handoff = Data.field "handoff" message in
  let format label name = View_base.tr_named (Signal.sample source) label name in
  let recipient = Data.string "requested_agent" message in
  let ordered_agents = List.filter_map (function
    | `String name -> Some (Chat.label name) | _ -> None) (Data.list "requested_agents" message) in
  let auto_handoff = sender = "bot" && recipient <> "" && Data.string "body" message = ""
    && Data.list "attachments" message = [] in
  let attribution =
    if Data.string "source_name" handoff <> "" then Some (format "From {1}" (Data.string "source_name" handoff))
    else if Data.string "target_name" handoff <> "" then Some (format "To {1}" (Data.string "target_name" handoff))
    else if ordered_agents <> [] then Some (String.concat " → " ordered_agents)
    else if auto_handoff then Some (format "To {1}" (Chat.label recipient))
    else if thread && outgoing && recipient <> "" then Some (format "To {1}" (Chat.label recipient))
    else if sender = "user" && not outgoing then
      let name = Data.string "actor_name" message and actor = Data.string "actor" message in
      Some (if name <> "" then name else
        (tr source "Graph member" ^ (if String.length actor >= 6 then " · " ^ String.sub actor 0 6 else "")))
    else if not outgoing && sender <> "bot" then Some (Chat.label sender)
    else None in
  let status =
    if Data.field "pending" message = `Bool true then
      Some (String.concat " · " (Option.to_list attribution @ [tr source "Pending"]))
    else attribution in
  let width = (Signal.sample source : Model.logseq_model).viewport_width in
  let width = if width <= 0 then 390 else width in
  let max_bubble = max 180 (min 500 ((width - 36) * 82 / 100)) in
  let body = Data.string "body" message in
  let attachments = Data.list "attachments" message in
  let files = List.map (Data.string "name") attachments in
  let nodes = if outgoing then [] else Markup.parse_message body in
  let display = if outgoing then body else Markup.plain_text nodes in
  let lines = if display = "" then files else display :: files in
  let units line =
    String.fold_left (fun total character ->
      match Char.code character with
      | byte when byte < 128 -> total + 9
      | byte when byte >= 192 -> total + 16
      | _ -> total) 0 line in
  let longest = List.fold_left (fun width line -> max width (units line)) 0
    (List.concat_map (String.split_on_char '\n') lines) in
  let bubble_width = min max_bubble (max 48 (longest + 26)) in
  if auto_handoff then row ~padding_vertical:8 ~padding_horizontal:8 [
    text ~value:(Option.value ~default:"" status) ~foreground:"bots-muted" ~font_size:"12" ~font_weight:600 [];
  ] else row ~main:(if outgoing then `end_ else `start) ~padding_vertical:3 [
    column ~cross:(if outgoing then `end_ else `start) ~gap:4 ~width:bubble_width [
      (match status with None -> box [] | Some label ->
        text ~value:label ~foreground:"bots-muted" ~font_size:"12" ~font_weight:600 ~padding_horizontal:6 []);
      box ~corner_radius:16 ~padding_horizontal:13 ~padding_vertical:9
        ~background:(if outgoing then "bots-own" else "bots-panel") [
        column ~cross:`stretch ~gap:4 (
          (if body = "" then [] else if outgoing then
             [text ~value:body ~font_size:"16" ~text_alignment:`start ~foreground:"bots-own-ink" []]
           else [reply_markup ~id ~display nodes]) @
          List.map (fun file ->
            let name = Data.string "name" file and key = Data.string "id" file in
            if not (Ref_text.is_uuid key) then text ~value:name ~font_size:"15" ~foreground:"bots-ink" []
            else button ~text:name ~label:(View_base.tr_named (Signal.sample source) "Open attachment {1}" name)
              ~icon:(`app "toolbar-attachment") ~variant:`ghost ~foreground:"bots-ink" ~min_height:44
              ~accessibility_identifier:("bots.attachment." ^ key)
              ~on_press:(fun () -> ignore (send (Model.OpenBotAttachment (key, name)))) []) attachments);
      ];
      (if failure = "" then box [] else
        text ~value:(tr source failure) ~font_size:"13" ~foreground:"bots-warning" []);
    ];
    (* Failed-message controls use the full row width, even for short messages. *)
  ] |> fun bubble ->
  if failure = "" then bubble
  else
    let editing = Signal.map (fun state -> Chat.editing_failed state <> None) bots
      |> Signal.cutoff Bool.equal in
    column ~cross:`stretch [bubble; row ~gap:6 ~main:`end_ [
      action source send ~variant:`ghost ~disabled_signal:editing "Edit" ("bots.failed.edit." ^ id) (Chat.Edit_failed id);
      action source send ~variant:`ghost ~disabled_signal:editing "Retry" ("bots.failed.retry." ^ id) (Chat.Retry_failed id);
      action source send ~variant:`ghost ~disabled_signal:editing "Discard" ("bots.failed.discard." ^ id) (Chat.Dismiss_failed id);
    ]]

let status session =
  match Data.string "status" session with
  | "queued" -> "Queued" | "running" -> "Working" | "completed" -> "Completed"
  | "failed" -> "Failed" | "needs_input" -> "Needs you" | "attention" -> "Check upstream session"
  | value -> value

let session_row ?(compact = false) source send bot_id session =
  let title = Data.string "title" session in
  let id = Data.string "id" session in
  let replies = match Data.field "reply_count" session with `Int count -> count | _ -> 0 in
  let replies = Printf.sprintf "%d %s" replies (tr source (if replies = 1 then "reply" else "replies")) in
  let detail = Printf.sprintf "%s · %s" (Chat.label (Data.string "agent" session)) (tr source (status session)) in
  let open_thread () = dispatch send (Chat.Open (Chat.Thread (bot_id, id))) in
  if compact then
    row ~main:`end_ [
      button ~text:(detail ^ " · " ^ replies) ~icon:(`app "bots-thread")
        ~variant:`ghost ~min_height:40 ~padding_horizontal:10 ~foreground:"bots-accent"
        ~label:(tr source "Open thread") ~accessibility_identifier:("bots.session." ^ id)
        ~on_press:open_thread [];
    ]
  else
    button ~text:"" ~variant:`ghost ~padding:0 ~accessibility_identifier:("bots.session." ^ id)
      ~label:title ~on_press:open_thread [
      row ~min_height:62 ~cross:`center ~gap:12 ~grow:1.0 [
        avatar 36 ~id:(Data.string "agent" session) (Chat.label (Data.string "agent" session));
        column ~gap:4 ~grow:1.0 ~cross:`stretch [
          text ~value:title ~font_size:"16" ~font_weight:650 ~foreground:"bots-ink" ~truncate:true [];
          text ~value:(detail ^ " · " ^ replies) ~font_size:"13" ~foreground:"bots-muted" ~truncate:true [];
        ];
        icon ~name:(`app "bots-next") ~width:14 ~height:14 ~foreground:"bots-muted" [];
      ];
    ]

let shortcut source send icon_name name id event =
  button ~text:name ~icon:(`app icon_name) ~variant:`ghost ~min_height:40 ~padding_horizontal:12
    ~foreground:"bots-ink" ~background:"bots-chip" ~corner_radius:20
    ~accessibility_identifier:id ~on_press:(fun () -> dispatch send event) []

let feedback source send bots =
  reactive (fun state ->
    match Data.string "feedback" state.Chat.view with
    | "" -> box []
    | message -> row ~gap:8 ~cross:`center [
        text ~value:(tr source message) ~grow:1.0 ~font_size:"13" ~foreground:"bots-warning" [];
        action source send "Retry" "bots.retry" Chat.Retry;
      ])
    (Signal.cutoff (fun a b -> Data.string "feedback" a.Chat.view = Data.string "feedback" b.Chat.view) bots)

let older source send bots =
  if_ ~test:(Signal.map (fun state -> Data.field "more" state.Chat.view = `Bool true) bots)
    (row ~main:`center [
      shortcut source send "bots-history" (tr source "Earlier messages") "bots.older" Chat.Older;
    ])

let coalesced_view bots =
  Signal.cutoff (fun a b -> a.Chat.view = b.Chat.view) bots

let message_view bots =
  Signal.cutoff (fun a b -> a.Chat.view = b.Chat.view && Chat.unsent a = Chat.unsent b
    && a.Chat.conversation_previews = b.Chat.conversation_previews) bots

let preview_messages event =
  let run = Data.string "runId" event in
  let parts = match Data.list "parts" event with
    | [] -> [Data.field "text" event]
    | parts -> parts in
  List.filter_map Fun.id (List.mapi (fun index -> function
    | `String body when String.trim body <> "" ->
      Some (`Assoc ["id", `String ("preview-" ^ run ^ "-" ^ string_of_int index);
        "in_reply_to", `String run; "reply_part", `Int index; "author", Data.field "agent" event;
        "body", `String body; "streaming", `Bool true])
    | _ -> None) parts)

let anchored_messages messages previews =
  let roots = Hashtbl.create (List.length messages) in
  List.iter (fun message -> Hashtbl.replace roots (Data.string "id" message) ()) messages;
  let grouped = Hashtbl.create 16 in
  let anchored message =
    let root = Data.string "in_reply_to" message in
    root <> "" && Hashtbl.mem roots root && Data.field "reply_part" message <> `Null in
  List.iter (fun message -> if anchored message then (
    let root = Data.string "in_reply_to" message in
    Hashtbl.replace grouped root (message :: Option.value ~default:[] (Hashtbl.find_opt grouped root)))) (messages @ previews);
  List.concat_map (fun message ->
    if anchored message then [] else
    message :: List.rev (Option.value ~default:[] (Hashtbl.find_opt grouped (Data.string "id" message))))
    (messages @ previews)

let message_list source bots ~active rows render =
  let message_id (message, _) =
    match Data.string "in_reply_to" message, Data.field "reply_part" message with
    | run, `Int index when run <> "" -> "reply-" ^ run ^ "-" ^ string_of_int index
    | _ -> Data.string "id" message in
  let marker ((message, _) as row) =
    let length = if Data.field "streaming" message = `Bool true then String.length (Data.string "body" message) else 0 in
    message_id row, length in
  let rows = Signal.cutoff (=) rows in
  let sent = Signal.map Chat.latest_send bots |> Signal.cutoff (=) in
  custom (fun context parent ->
    let tail = "bots.tail" in
    let native = Lui_ui.host context = Lui_protocol.SwiftUIHost in
    let at_end = ref true and last_send = ref None and following = ref None in
    let away = Signal.state context.Lui_ui.ui_scheduler false in
    let positioned = Signal.state context.ui_scheduler (not native) in
    let jump = Signal.state context.Lui_ui.ui_scheduler 0 in
    let own signal = Signal.own_signal context.Lui_ui.ui_scope signal in
    let newest = own (Signal.map2 (fun rows sent ->
      if sent <> !last_send && Option.fold ~none:false
          ~some:(fun id -> List.exists (fun row -> message_id row = id) rows) sent then (
        last_send := sent;
        at_end := true;
        Signal.set away false);
      if !at_end || !following = None then (
        let last, stream = List.fold_left (fun (_, stream) row ->
          let _, length as mark = marker row in
          Some mark, (if length > 0 then Some mark else stream)) (None, None) rows in
        following := Option.map (fun last -> last, stream) last);
      !following) rows sent) |> Signal.cutoff (=) |> own in
    let target = own (Signal.map (Option.map (fun _ -> tail)) newest) in
    let revision = own (Signal.map2 (fun newest jump -> newest, jump) newest (Signal.value jump)) in
    let token = ref 0 in
    let revision = own (Signal.map (fun _ -> incr token; !token) revision) in
    let items = own (Signal.map (fun rows -> if rows = [] then [] else List.map Option.some rows @ [None]) rows) in
    let row_id = Option.fold ~none:tail ~some:message_id in
    let window = View_rows.windowed_keyed ~active ~scroll_target:target ~scroll_revision:revision ~native_scroll_anchor:`bottom
      ?scroll_animated:(if native then Some false else None)
      ?on_scroll_completed:(if native then Some (fun result ->
        if result.outcome = "succeeded" then Signal.set positioned true) else None)
      ~identifier:"bots.messages" ~item_extent:80 ~style:`plain
      ~on_visible_range:(fun first last ->
        if first >= 0 && last >= first then (
          let count = List.length (Signal.sample rows) in
          if last >= count then Signal.set positioned true;
          if Signal.get_state positioned then (
            at_end := count = 0 || last >= count;
            Signal.set away (not !at_end))))
      ~source:items ~key:row_id ~cmp:String.compare
      ~mount:(fun item ->
        let key = row_id (Signal.sample item) in
        if key = tail then list_item ~key ~height:1 ~padding:0 ~separator:`hidden [box ~height:1 []]
        else list_item ~key ~padding:0 ~separator:`hidden
          [reactive (function Some row -> render row | None -> box []) item]) () in
    let list = match Lui_ui.host context with
      | KotlinHost -> virtual_list ~grow:1.0 ~accessibility_identifier:"bots.message-scroll" [window]
      | _ -> column ~grow:1.0 ~cross:`stretch
          ~opacity_signal:(Signal.map (fun visible -> if visible then 1.0 else 0.0) (Signal.value positioned))
          [window] in
    overlay ~grow:1.0 ~alignment:`bottom_trailing [
      list;
      if_ ~test:(Signal.value away)
        (icon_button ~icon:(`app "chevron-down") ~label:(tr source "Jump to latest")
          ~variant:`ghost ~width:44 ~height:44 ~padding:0 ~margin:6 ~corner_radius:22
          ~background:"bots-chip" ~foreground:"bots-ink" ~accessibility_identifier:"bots.jump-latest"
          ~on_press:(fun () ->
            at_end := true;
            Signal.set away false;
            Signal.set jump (Signal.sample (Signal.value jump) + 1)) []);
    ] |> mount context ?parent)

let waiting source bots ~thread =
  let label = Signal.map (fun state ->
    let busy = if thread then Chat.working (Chat.session state) && Chat.approval state = `Null
      else if List.exists Chat.active_run (Chat.conversation_runs state) then Chat.approval state = `Null
      else
        match Chat.latest_send state with
        | None -> false
        | Some id -> List.exists (fun session ->
            Data.string "root_message_id" session = id && Chat.working session)
          (Data.list "sessions" state.Chat.view) in
    let queued = if thread then Data.string "status" (Chat.session state) = "queued"
      else List.exists (fun run -> Data.string "state" run = "queued") (Chat.conversation_runs state)
        && not (List.exists (fun run -> List.mem (Data.string "state" run) ["leased"; "working"; "poll"]) (Chat.conversation_runs state)) in
    let sending = Chat.unsent state <> [] || Data.list "pending" state.view <> [] in
    if not busy && not sending then None
    else
      let preview = if thread then state.Chat.preview else
        Option.bind (Chat.latest_send state) (fun id -> List.assoc_opt id state.Chat.conversation_previews)
        |> Option.value ~default:`Null in
      Some (match Data.string "activity" preview with
      | "tool" -> "Running a tool…"
      | "responding" -> "Writing reply…"
      | "thinking" -> "Thinking…"
      | _ when sending && Data.string "feedback" state.view = "Waiting for connection" -> "Waiting for connection"
      | _ when sending -> "Sending…"
      | _ when queued -> "Task queued"
      | _ -> "Waiting for reply…")) bots |> Signal.cutoff (=) in
  reactive (function
    | None -> box []
    | Some label -> row ~gap:8 ~padding_horizontal:8 ~padding_vertical:4 ~cross:`center
        ~accessibility_identifier:"bots.waiting" [
        spinner ~width:14 ~height:14 ~foreground:"bots-muted" [];
        text ~value:(tr source label) ~font_size:"13" ~foreground:"bots-muted" [];
      ]) label

let permission_card source send bots =
  let permission = Signal.map Chat.approval bots |> Signal.cutoff (=) in
  let disabled_signal = Signal.map (fun state -> Chat.control_pending state (Chat.approval_suffix state)) bots |> Signal.cutoff (=) in
  reactive (fun value ->
    let id = Data.string "id" value in
    if id = "" then box [] else
      column ~gap:8 ~padding:12 ~corner_radius:16 ~background:"bots-panel"
        ~accessibility_identifier:"bots.permission" [
        text ~value:(tr source "Approval required") ~font_size:"14" ~font_weight:700 ~foreground:"bots-warning" [];
        text ~value:(Data.string "title" value) ~font_size:"14" ~foreground:"bots-ink" [];
        row ~gap:8 ~main:`end_ [
          action source send ~variant:`ghost ~disabled_signal "Deny" "bots.permission.deny"
            (Chat.Decide_permission (id, false));
          action source send ~disabled_signal "Allow once" "bots.permission.allow"
            (Chat.Decide_permission (id, true));
        ];
      ]) permission

let composer source send bots ~thread =
  let input = Signal.map (fun state ->
    let route = Chat.routing state in
    state, route, String_kit.utf16_length route.body) bots in
  let recipient state (route : Chat.routing) =
    let agents = route.agents |> List.map Chat.label |> String.concat " → " in
    let agent = if agents <> "" then agents else
      let name = if thread then Data.string "agent" (Chat.session state) else Chat.bot_default state in
      Chat.label name in
    match Option.bind route.bot (fun id -> List.assoc_opt id (Chat.mentionable_bots state)) with
    | Some name ->
      let text = View_base.tr_named (Signal.sample source) "Send to {1}" name in
      if agents = "" then text else text ^ " · " ^ agents
    | None ->
      let mode = if thread then "Reply" else if Chat.task_mode state || route.agents <> [] then "New task" else "Chat" in
      let mode = tr source mode in
      if agent = "" then mode else mode ^ " · " ^ agent in
  let delivery = Signal.map (fun (state, route, _) ->
    if route.Chat.multiple_bots ||
      (Chat.draft state = "" && Chat.attachments state = [] && not (Chat.task_mode state)) then "", false
    else recipient state route, Chat.task_mode state) input |> Signal.cutoff (=) in
  let send_title = Signal.map (fun (state, route, _) ->
    let detail = recipient state route in
    if thread || route.Chat.bot <> None then detail
    else tr source "Send" ^ " · " ^ detail) input |> Signal.cutoff String.equal in
  let placeholder = Signal.cutoff String.equal (Signal.map (fun state ->
    if thread then tr source "Reply in thread"
    else if Chat.task_mode state then tr source "Describe the task"
    else match Data.string "name" (Chat.selected_bot state) with
      | "" -> tr source "Message Bot"
      | name -> View_base.tr_named (Signal.sample source) "Message {1}" name) bots) in
  let composing = Signal.map (fun state -> state.Chat.composing) bots |> Signal.cutoff Bool.equal in
  let actions = [
    button ~text:"@" ~variant:`ghost ~width:44 ~height:44 ~padding:0
      ~disabled_signal:composing ~foreground:"muted-foreground" ~label:(tr source "Mention a Bot or Agent")
      ~accessibility_identifier:"bots.pick-agent" ~on_press:(fun () -> dispatch send Chat.Pick_agent) [];
  ] in
  let disabled = Signal.map (fun (state, route, units) -> not (Chat.can_send state route units)) input
    |> Signal.cutoff Bool.equal in
  let assets = Signal.map Chat.attachments bots |> Signal.cutoff (=) in
  let attachment_status = Signal.map (fun state -> List.length (Chat.attachments state), Chat.attachment_notice state) bots
    |> Signal.cutoff (=) in
  let full = Signal.map (fun (count, _) -> count >= Chat.max_attachments) attachment_status in
  let attachment_disabled = Signal.map2 ( || ) full composing |> Signal.cutoff Bool.equal in
  let validation = Signal.map (fun (state, route, units) ->
    if route.Chat.multiple_bots then "Choose one Bot per message.", true
    else if Chat.invalid_files state then "Remove or reattach the missing files.", true
    else if units > Chat.message_limit then
      Printf.sprintf "%s · %d / %d" (tr source "Message is too long.") units Chat.message_limit, true
    else if units >= Chat.message_limit - 1000 then Printf.sprintf "%d / %d" units Chat.message_limit, false
    else "", false) input |> Signal.cutoff (=) in
  column ~cross:`stretch ~gap:4 [
    if_ ~test:(Signal.map (fun state -> Chat.editing_failed state <> None) bots)
      (row ~gap:8 ~cross:`center [
        text ~value:(tr source "Editing failed message") ~grow:1.0 ~font_size:"13" ~foreground:"bots-muted" [];
        action source send ~variant:`ghost "Cancel" "bots.failed.cancel-edit" Chat.Cancel_failed_edit;
      ]);
    reactive (function "", false -> box [] | (recipient, task) ->
      row ~gap:6 ~cross:`center [
        text ~value:recipient ~grow:1.0 ~padding_horizontal:8 ~font_size:"13" ~font_weight:600
          ~text_alignment:`start ~foreground:"bots-accent" ~truncate:true ~accessibility_identifier:"bots.delivery" [];
        if task then action source send ~variant:`ghost "Cancel" "bots.cancel-task" Chat.Cancel_task else box [];
      ]) delivery;
    reactive (function "", _ -> box [] | (message, warning) ->
      text ~value:(tr source message) ~font_size:"13" ~padding_horizontal:8
        ~foreground:(if warning then "bots-warning" else "bots-muted") []) validation;
    reactive (fun (count, notice) ->
      if notice = "" && count = 0 then box [] else
      let format key value = View_base.tr_named (Signal.sample source) key (string_of_int value) in
      let label = if notice <> "" then tr source notice
        else if count = Chat.max_attachments then tr source Chat.attachment_limit_message
        else if count = Chat.max_attachments - 1 then tr source "1 attachment slot left"
        else format "{1} attachment slots left" (Chat.max_attachments - count) in
      text ~value:label ~padding_horizontal:8 ~font_size:"12" ~foreground:"bots-muted"
        ~accessibility_identifier:"bots.attachment-status" []) attachment_status;
    if_ ~test:(Signal.map (fun (state, route, _) -> Chat.needs_agent state route) input |> Signal.cutoff Bool.equal)
      (reactive (fun state ->
        row ~gap:8 ~cross:`center [
          text ~value:(tr source "Choose an Agent to send a message.") ~grow:1.0 ~font_size:"13" ~foreground:"bots-muted" [];
          if Data.field "canManage" state.Chat.view = `Bool true then
            action source send ~variant:`ghost "Bot settings" "bots.choose-default"
              (Chat.Open (Chat.Settings (Data.string "id" (Chat.selected_bot state))))
          else action source send ~variant:`ghost "Choose Agent" "bots.choose-agent" Chat.Pick_agent;
        ]) (coalesced_view bots));
    mention_picker source send bots;
    View_composer.bot_input source ~placeholder ~label:(tr source (if thread then "Reply" else "Message Bot"))
      ~actions ~assets ~send ~text_signal:(Signal.map Chat.draft bots) ~send_label:send_title ~disabled_signal:disabled
      ~attachment_disabled ~missing_assets:(Signal.map (fun state -> state.Chat.missing_attachments) bots |> Signal.cutoff (=))
      ~text_revision:(Signal.map Chat.mention_revision bots |> Signal.cutoff Int.equal)
      ~autofocus_signal:(Signal.map (fun state -> state.Chat.focus_request) bots)
      ~caret:(Signal.map (fun state -> Option.fold ~none:(Chat.draft state |> String_kit.utf16_length)
        ~some:(fun offset -> String_kit.utf16_length (String.sub (Chat.draft state) 0
          (min (String.length (Chat.draft state)) (max 0 offset)))) state.Chat.caret) bots |> Signal.cutoff Int.equal)
      ~on_caret:(fun offset ->
        let draft = Chat.draft (Signal.sample bots) in
        dispatch send (Chat.Caret (String_kit.byte_index_of_utf16 draft offset)))
      ~on_input:(fun value offset -> dispatch send (Chat.Native_draft (value, offset)))
      ~on_send:(fun () -> dispatch send Chat.Send);
  ]

let bot_list source send bots =
  let rows = Signal.map (fun state -> Data.list "bots" state.Chat.view) (coalesced_view bots)
    |> Signal.cutoff (=) in
  let empty = Signal.map2 (fun rows state ->
    if rows = [] then Some (state.Chat.view = `Null) else None) rows bots |> Signal.cutoff (=) in
  column ~grow:1.0 ~gap:12 [
    row ~cross:`center ~main:`space_between ~padding_vertical:8 [
      text ~value:(tr source "Bots") ~font_size:"29" ~font_weight:750 ~foreground:"bots-ink" [];
      icon_control source send "add" "New Bot" "bots.new" (Chat.Open Chat.Create);
    ];
    scroll ~grow:1.0 ~accessibility_identifier:"bots.list.scroll" [column ~gap:4 [
      reactive (function
      | None -> box []
      | Some loading -> column ~gap:8 ~padding_vertical:36 ~cross:`center [
          text ~value:(tr source (if loading then "Loading Bots…" else "No Bots yet"))
            ~font_size:"16" ~foreground:"bots-muted" [];
          (if loading then box [] else
            shortcut source send "add" (tr source "New Bot") "bots.empty.new" (Chat.Open Chat.Create));
        ]) empty;
      keyed ~source:rows ~key:(Data.string "id") ~cmp:String.compare ~mount:(fun bot ->
        reactive (fun bot ->
          let name = Data.string "name" bot and id = Data.string "id" bot in
          button ~text:"" ~label:name ~variant:`ghost ~padding:0 ~accessibility_identifier:("bots.bot." ^ id)
            ~on_press:(fun () -> dispatch send (Chat.Open (Chat.Main id))) [
            row ~cross:`center ~gap:13 ~grow:1.0 ~min_height:64 [
              avatar 46 ~id name;
              column ~grow:1.0 ~gap:4 ~cross:`stretch [
                text ~value:name ~font_size:"17" ~font_weight:650 ~foreground:"bots-ink" ~truncate:true [];
                (let graph_id = Data.string "graph_id" bot in
                 let graph = (Signal.sample source : Model.logseq_model).graphs |> List.find_map (fun (graph : Model.graph) ->
                   if graph.id = graph_id then Some graph.name else None) in
                 let preview = Data.string "preview" bot in
                 text ~value:(String.concat " · " (Option.to_list graph @ (if preview = "" then [] else [preview])))
                   ~font_size:"14" ~foreground:"bots-muted" ~truncate:true []);
              ];
              (match Data.field "attentionCount" bot with
               | `Int count when count > 0 -> text ~value:(string_of_int count) ~padding:6
                   ~background:"bots-chip" ~corner_radius:10 ~foreground:"bots-warning" []
               | _ -> box []);
            ];
          ]) bot);
    ]];
  ]

let bot_name bots =
  Signal.map (fun state -> Data.string "name" (Chat.selected_bot state)) bots |> Signal.cutoff String.equal

let can_manage bots =
  Signal.map (fun state -> Data.field "canManage" state.Chat.view = `Bool true) bots

let needs_you bots =
  Signal.map (fun state ->
    let tasks = match Data.field "attentionCount" state.Chat.view with
      | `Int count -> count
      | _ -> List.fold_left (fun count session ->
        count + (if Data.string "status" session = "needs_input" then 1 else 0))
        0 (Data.list "sessions" state.Chat.view) in
    tasks + (if Chat.approval state = `Null then 0 else 1)) (coalesced_view bots) |> Signal.cutoff Int.equal

let conversation ~native_header ~active ~back source send bots bot_id =
  let rows = Signal.map (fun state ->
    let sessions = Data.list "sessions" state.Chat.view in
    let by_root = Hashtbl.create (List.length sessions) in
    List.iter (fun session -> Hashtbl.replace by_root (Data.string "root_message_id" session) session) sessions;
    let messages = Chat.messages state in
    let replies = Hashtbl.create (List.length messages) in
    List.iter (fun message -> Hashtbl.replace replies (Data.string "in_reply_to" message) ()) messages;
    let interrupted = Chat.conversation_runs state |> List.filter (fun run ->
      Data.string "state" run = "attention" && not (Hashtbl.mem replies (Data.string "id" run))) in
    let previews = List.concat_map (fun (_, event) -> preview_messages event) state.Chat.conversation_previews in
    anchored_messages messages previews |> List.map (fun message ->
      let id = Data.string "id" message in
      let session = Hashtbl.find_opt by_root id in
      let needs_review = List.exists (fun run -> Data.string "id" run = id) interrupted in
      message, (session, needs_review))) (message_view bots) in
  let can_reset = Signal.map (fun state -> Chat.conversation_id state <> ""
    && not (Chat.control_pending state "/conversation/reset")) bots |> Signal.cutoff Bool.equal in
  let default_agent = Signal.map (fun state -> Chat.label (Chat.bot_default state)) bots |> Signal.cutoff String.equal in
  column ~grow:1.0 ~gap:8 [
    (if native_header then box [] else row ~gap:10 ~cross:`center ~padding_vertical:6 (back @ [
      reactive (fun name ->
        column ~grow:1.0 ~gap:6 ~cross:`center [
          avatar 40 ~id:bot_id name;
          text ~value:(if name = "" then tr source "Bot" else name) ~font_size:"17"
            ~font_weight:700 ~foreground:"bots-ink" ~truncate:true [];
          reactive (function "" -> box [] | name ->
            text ~value:name ~font_size:"13" ~foreground:"bots-muted" []) default_agent;
        ]) (bot_name bots);
      icon_control source send "bots-new-task" "New task" "bots.new-task" Chat.New_task;
      menu ~icon:(`app "more-horiz") ~label:(tr source "More") ~accessibility_identifier:"bots.more" [
        if_dropdown_menu_item ~test:can_reset
          (dropdown_menu_item ~text:(tr source "Start fresh") ~accessibility_identifier:"bots.start-fresh"
            ~on_press:(fun () -> dispatch send Chat.Start_fresh) []);
        if_dropdown_menu_item ~test:(can_manage bots)
          (dropdown_menu_item ~text:(tr source "Bot settings") ~accessibility_identifier:"bots.settings"
            ~on_press:(fun () -> dispatch send (Chat.Open (Chat.Settings bot_id))) []);
      ];
    ]));
    column ~grow:1.0 ~gap:8 [
        older source send bots;
        message_list source bots ~active rows (fun (message, (session, needs_review)) ->
          let automation_thread = Data.string "automation_session_id" message in
          column [
            message_card source send bots ~thread:false message;
            (match session with None -> box [] | Some row -> session_row ~compact:true source send bot_id row);
            (if Ref_text.is_uuid automation_thread then
               shortcut source send "bots-thread" (tr source "Open thread") ("bots.automation.thread." ^ automation_thread)
                 (Chat.Open (Chat.Thread (bot_id, automation_thread)))
             else box []);
            (if needs_review then text ~value:(tr source "Check upstream session")
              ~foreground:"bots-warning" ~font_size:"13" ~padding_horizontal:8 [] else box []);
            (match Data.field "proposal" message with
            | `Assoc fields ->
              let proposal = `Assoc (("id", Data.field "id" message) :: fields) in
              row [
                shortcut source send "bots-history" (tr source "Review automation")
                  "bots.automation.review" (Chat.Edit_automation proposal);
              ]
            | _ -> box []);
          ]);
        (if native_header then box [] else row ~gap:8 [
          reactive (fun count -> if count = 0 then box [] else
            shortcut source send "bots-attention" (Printf.sprintf "%d · %s" count (tr source "Needs you"))
              "bots.needs-you" (Chat.Open (Chat.Sessions (bot_id, true)))) (needs_you bots);
          shortcut source send "bots-sessions" (tr source "Sessions") "bots.sessions"
            (Chat.Open (Chat.Sessions (bot_id, false)));
        ]);
    ];
    permission_card source send bots;
    waiting source bots ~thread:false;
    composer source send bots ~thread:false;
  ]

let thread_details source bots =
  Signal.map (fun state ->
    let session = Chat.session state in
    let names = List.filter_map (function `String agent -> Some (Chat.label agent) | _ -> None)
      (Data.list "participants" state.Chat.view) in
    let agent = match names with [] -> Chat.label (Data.string "agent" session) | names -> String.concat ", " names in
    let subtitle = if agent = "" then "" else agent ^ " · " ^ tr source (status session) in
    let url = Data.string "provider_url" session in
    let title = Data.string "title" session in
    (if title = "" then tr source "Thread" else title), subtitle,
    (if String.starts_with ~prefix:"https://" url then Some url else None))
    (coalesced_view bots) |> Signal.cutoff (=)

let thread ~native_header ~active ~back source send bots =
  let rows = Signal.map (fun state ->
    let root = Data.field "root" state.Chat.view in
    let entries = if root = `Null then Chat.messages state else root :: Chat.messages state in
    let entries = anchored_messages entries (preview_messages state.Chat.preview) in
    List.map (fun message -> message, ()) entries)
    (Signal.cutoff (fun a b ->
       a.Chat.preview = b.Chat.preview && a.Chat.view = b.Chat.view && Chat.unsent a = Chat.unsent b) bots) in
  column ~grow:1.0 ~gap:8 [
    (if native_header then box [] else reactive (fun (title, subtitle, url) ->
      row ~gap:12 ~cross:`center ~padding_vertical:8 (back @ [
        column ~grow:1.0 ~gap:3 [
          text ~value:title ~font_size:"21" ~truncate:true ~font_weight:700 ~foreground:"bots-ink" [];
          (if subtitle = "" then box [] else text ~value:subtitle
            ~font_size:"13" ~foreground:"bots-muted" []);
        ];
        (match url with Some url ->
          icon_button ~icon:(`app "bots-external") ~variant:`ghost ~width:44 ~height:44 ~padding:0
            ~background:"bots-chip" ~foreground:"bots-ink" ~corner_radius:22 ~label:(tr source "Open run")
            ~accessibility_identifier:"bots.thread.open-run"
            ~on_press:(fun () -> ignore (send (Model.OpenExternalURL url))) []
         | None -> box []);
      ])) (thread_details source bots));
    column ~grow:1.0 ~gap:8 [
        older source send bots;
        message_list source bots ~active rows (fun (message, ()) -> message_card source send bots ~thread:true message);
    ];
    permission_card source send bots;
    waiting source bots ~thread:true;
    composer source send bots ~thread:true;
  ]

let form_label value =
  text ~value ~font_size:"13" ~font_weight:600 ~foreground:"bots-muted" []

let form_section ?trailing title content =
  let heading = text ~value:title ~font_size:"15" ~font_weight:700 ~padding_horizontal:4
    ~foreground:"bots-ink" [] in
  column ~gap:7 ~cross:`stretch [
    (match trailing with None -> heading | Some control ->
      row ~main:`space_between ~cross:`center [heading; control]);
    column ~gap:2 ~cross:`stretch ~corner_radius:16 ~background:"bots-panel" content;
  ]

let form_field source ~bots ?placeholder id label get change =
  let label = tr source label in
  let placeholder = Option.value ~default:label placeholder in
  column ~grow:1.0 ~gap:4 ~padding_horizontal:12 ~padding_vertical:6 ~cross:`stretch [
    form_label label;
    text_field ~text_signal:(Signal.map get bots) ~label ~placeholder ~min_height:44
      ~accessibility_identifier:id ~on_input:change [];
  ]

let form_footer source send ~disabled label id event =
  let label = tr source label in
  row ~corner_radius:14
    ~background_signal:(Signal.map (fun value -> if value then "bots-chip" else "bots-accent") disabled) [
    button ~text:"" ~label ~variant:`ghost ~min_height:50 ~grow:1.0 ~accessibility_identifier:id
      ~disabled_signal:disabled ~on_press:(fun () -> dispatch send event) [
      text ~value:label ~grow:1.0 ~text_alignment:`center ~style_class:"headline"
        ~foreground_signal:(Signal.map (fun value -> if value then "bots-muted" else "bots-action-ink") disabled) [];
    ];
  ]

let agent_list source send bots ~selected choose =
  let agents = Signal.map Chat.configured_agents bots |> Signal.cutoff (=) in
  reactive (function
    | [] -> text ~value:(tr source "No configured agents") ~padding:14 ~foreground:"bots-muted" []
    | names -> column ~cross:`stretch (List.map (fun name ->
        agent_row source send ~selected:(Signal.map (String.equal name) selected) name (choose name)) names)) agents

let weekdays = [|"Sunday"; "Monday"; "Tuesday"; "Wednesday"; "Thursday"; "Friday"; "Saturday"|]
let weekday source index =
  if index >= 0 && index < Array.length weekdays then tr source weekdays.(index) else ""

let number_field name json =
  match Data.field name json with `Int number -> Some number
  | `String value -> int_of_string_opt value | _ -> None

let schedule_description source rule =
  match number_field "weekday" rule, number_field "hour" rule, number_field "minute" rule with
  | Some day, Some hour, Some minute ->
    let recurrence = View_base.tr_named (Signal.sample source) "Every {1}" (weekday source day) in
    Printf.sprintf "%s · %02d:%02d · %s" recurrence hour minute (Data.string "time_zone" rule)
  | _ -> ""

let automation_list source send bots =
  let add = icon_control source send "add" "Add automation" "bots.automation.add" Chat.Add_automation in
  let rules = Signal.map (fun state -> Data.string "id" (Chat.selected_bot state),
    Data.list "automations" state.Chat.view) bots |> Signal.cutoff (=) in
  let timestamp key value =
    match Data.seq key value with
    | Some millis -> View_collaboration.notification_datetime ~now:(Unix.time ())
        (Signal.sample source) (Int64.to_int millis)
    | None -> "" in
  let run_status item = match Data.string "status" item with
    | "done" -> "Completed" | "working" | "leased" | "poll" -> "Working"
    | "queued" -> "Queued" | "needs_input" -> "Needs you" | "attention" -> "Check upstream session"
    | "failed" -> "Failed" | _ -> "Skipped" in
  reactive (function
    | _, [] -> form_section ~trailing:add (tr source "Automations") [
        text ~value:(tr source "No automations yet") ~padding:14 ~foreground:"bots-muted" [];
      ]
    | bot, rules ->
      form_section ~trailing:add (tr source "Automations") (List.map (fun rule ->
        let enabled = Data.field "enabled" rule = `Bool true in
        let id = Data.string "id" rule in
        let suffix = "/automations/" ^ id in
        let disable suffix = Signal.map (fun state -> Chat.control_pending state suffix) bots |> Signal.cutoff (=) in
        let saving = disable suffix and running = disable (suffix ^ "/run") in
        let agent = match Data.string "agent" rule with
          | "" -> tr source "Follow Bot default" | name -> Chat.label name in
        let reuse = Data.field "reuse_thread" rule = `Bool true in
        let detail value = text ~value ~font_size:"13" ~foreground:"bots-muted" [] in
        let history = Data.list "history" rule in
        let run item =
          let time = timestamp "started_at_ms" item in
          let kind = tr source (if Data.string "trigger" item = "manual" then "Manual" else "Scheduled") in
          let title = String.concat " · " [time; kind; tr source (run_status item)] in
          match Data.string "session_id" item with
          | session when Ref_text.is_uuid session ->
            button ~text:"" ~label:title ~variant:`ghost ~padding:0 ~min_height:40
              ~accessibility_identifier:("bots.rule.run." ^ Data.string "id" item)
              ~on_press:(fun () -> dispatch send (Chat.Open (Chat.Thread (bot, session)))) [
                row ~grow:1.0 ~cross:`center ~main:`space_between [
                  detail title;
                  icon ~name:(`app "bots-next") ~width:13 ~height:13 ~foreground:"bots-muted" [];
                ];
              ]
          | _ -> detail title in
        column ~gap:8 ~padding:12 ~cross:`stretch [
          row ~gap:10 ~cross:`center [
            icon ~name:(`app "calendar") ~width:20 ~height:20 ~foreground:"bots-accent" [];
            text ~value:(Data.string "prompt" rule) ~grow:1.0 ~font_size:"15" ~font_weight:600 ~foreground:"bots-ink" [];
            action source send ~variant:`ghost "Edit" ("bots.rule.edit." ^ id) (Chat.Edit_automation rule);
          ];
          detail (schedule_description source rule ^ " · " ^ agent);
          detail (if enabled then View_base.tr_named (Signal.sample source) "Next run {1}" (timestamp "next_at_ms" rule)
            else tr source "Paused");
          custom (fun context parent ->
            let title = tr source "Reuse the same thread" in
            let on_toggle checked = dispatch send (Chat.Reuse_automation (id, checked)) in
            let control = if Lui_ui.host context = KotlinHost
              then switch_ ~text:title ~checked:reuse ~on_toggle ~min_height:44 []
              else toggle ~text:title ~checked:reuse ~on_toggle ~min_height:44 [] in
            mount context ?parent control);
          row ~gap:8 [
            action source send ~disabled_signal:running "Run now" ("bots.rule.run-now." ^ id) (Chat.Run_automation id);
            action source send ~variant:`ghost ~disabled_signal:saving
              (if enabled then "Pause automation" else "Resume automation") ("bots.rule." ^ id)
              (Chat.Toggle_automation (id, not enabled));
          ];
          (match history with [] -> box [] | _ ->
            column ~gap:3 ~cross:`stretch [form_label (tr source "Recent runs");
              column ~cross:`stretch (List.map run history)]);
        ]) rules)) rules

let share_bot source send bots =
  let enabled = Signal.map (fun state -> state.Chat.shared_graph <> None) bots in
  let can_share = Signal.map (fun state ->
    state.Chat.shared_graph <> None ||
    Option.fold ~none:false ~some:(fun id -> List.mem id state.Chat.shareable_graphs) state.Chat.graph_id) bots in
  if_ ~test:can_share (form_section (tr source "Sharing") [
    custom (fun context parent ->
      let text = tr source "Share with the Graph team" in
      let on_toggle checked = dispatch send (Chat.Share_graph checked) in
      let id = "bots.share" in
      let control = if Lui_ui.host context = KotlinHost
        then switch_ ~text ~checked_signal:enabled ~on_toggle ~accessibility_identifier:id ~min_height:48 []
        else toggle ~text ~checked_signal:enabled ~on_toggle ~accessibility_identifier:id ~min_height:48 [] in
      mount context ?parent (column ~padding_horizontal:12 [control]));
    text ~value:(tr source "Graph members can see this Bot and its conversations.")
      ~font_size:"13" ~padding_horizontal:12 ~padding_vertical:8 ~foreground:"bots-muted" [];
  ])

let settings ~native_header ~back source send bots ~creating =
  let form ?placeholder id label get action_ =
    form_field source ~bots ?placeholder id label get (fun value -> dispatch send (action_ value)) in
  let graphs = Signal.map (fun (model : Model.logseq_model) -> model.graphs) source |> Signal.cutoff (=) in
  let selected = Signal.map (fun state -> state.Chat.graph_id) bots |> Signal.cutoff (=) in
  let graph_title = Signal.map2 (fun graphs id ->
    Option.bind id (fun id -> List.find_opt (fun (graph : Model.graph) -> graph.id = id) graphs)
    |> Option.map (fun (graph : Model.graph) -> graph.name)) graphs selected |> Signal.cutoff (=) in
  let eligible = Signal.map (fun state ->
    Option.fold ~none:false ~some:(fun id -> List.mem id state.Chat.graph_ids) state.Chat.graph_id) bots in
  let graph_control = reactive (function
    | _, false when creating -> text ~value:(tr source "Open a synced Graph to create a Bot.")
        ~font_size:"14" ~padding:12 ~foreground:"bots-muted" []
    | Some value, _ -> text ~value ~padding:12 ~font_size:"15" ~foreground:"bots-ink" []
    | None, _ -> box []) (Signal.map2 (fun title eligible -> title, eligible) graph_title eligible) in
  let disabled = Signal.map (fun state ->
    (creating && (String.trim state.Chat.name = "" ||
      not (Option.fold ~none:false ~some:(fun id -> List.mem id state.Chat.graph_ids) state.Chat.graph_id)))
    || (state.Chat.default_agent <> "" && not (Chat.is_configured state state.Chat.default_agent))) bots in
  let route = Chat.route (Signal.sample bots).Chat.page in
  let refresh = Data.Agents route in
  let refreshing = Signal.map (fun (current : Model.logseq_model) ->
    let active = function Model.BotsSyncEffect (_, reason) -> reason = refresh | _ -> false in
    List.mem refresh current.bots.sync_queue || List.exists active current.pending_effects
    || List.exists active current.in_flight_effects) source |> Signal.cutoff Bool.equal in
  let refresh_button = button ~text:"" ~label:(tr source "Refresh agents") ~variant:`ghost
    ~width:44 ~height:44 ~padding:0 ~disabled_signal:refreshing
    ~accessibility_identifier:"bots.agents.refresh" ~on_press:(fun () -> ignore (send (Model.SyncBots refresh))) [
      reactive (function
        | true -> spinner ~width:16 ~height:16 ~foreground:"bots-muted" []
        | false -> icon ~name:(`app "refresh") ~width:18 ~height:18 ~foreground:"bots-muted" []) refreshing;
    ] in
  let refresh_error = Signal.map2 (fun refreshing state ->
    if refreshing then "" else Data.string "agentRefreshError" state.Chat.view) refreshing bots
    |> Signal.cutoff String.equal in
  column ~grow:1.0 ~gap:10 ~cross:`stretch [
    (if native_header then box [] else heading ~back (tr source (if creating then "New Bot" else "Bot Settings")));
    scroll ~grow:1.0 [column ~gap:20 ~cross:`stretch [
      (if creating then form_section (tr source "Bot") [
         form "bots.name" "Name" (fun state -> state.Chat.name) (fun name -> Chat.Name name);
         form ~placeholder:"owner/repo" "bots.repository" "GitHub repository" (fun state -> state.Chat.repository)
           (fun repository -> Chat.Repository repository);
       ] else box []);
      form_section (tr source "Graph") [graph_control;
        (if creating then if_ ~test:eligible
          (form "bots.graph-target" "Result block UUID (optional)"
            (fun state -> state.Chat.graph_target) (fun target -> Chat.Graph_target target))
         else box [])];
      form_section ?trailing:(if creating then None else Some refresh_button) (tr source "Default Agent") [
        button ~text:(tr source "None") ~variant:`ghost ~min_height:44
          ~selected_signal:(Signal.map (fun state -> state.Chat.default_agent = "") bots)
          ~on_press:(fun () -> dispatch send (Chat.Default_agent "")) [];
        agent_list source send bots ~selected:(Signal.map (fun state -> state.Chat.default_agent) bots)
          (fun agent -> Chat.Default_agent agent);
        reactive (function "" -> box [] | error ->
          text ~value:(tr source error) ~font_size:"13" ~padding:12 ~foreground:"bots-warning" []) refresh_error;
      ];
      share_bot source send bots;
      (if creating then box [] else automation_list source send bots);
    ]];
    form_footer source send ~disabled (if creating then "Create Bot" else "Save")
      "bots.save" Chat.Save_bot;
  ]

let rule_time_picker source send bots =
  custom (fun context parent ->
    let open Lui_protocol in
    let node = Lui_ui.extension context "bot-time-picker" in
    let prop key value = Lui_ui.extension_property context node key (StringValue (tr source value)) in
    prop "label" "Time";
    prop "preview-label" "Next run";
    List.iter (fun key ->
      let value = Signal.map (fun state -> Option.value ~default:0 (number_field key state.Chat.proposal)) bots in
      Lui_ui.extension_property_signal context node key (Signal.map View_base.int_wire_value value))
      ["hour"; "minute"; "weekday"];
    Lui_ui.extension_property_signal context node "zone" (Signal.map (fun state ->
      StringValue (Data.string "timeZone" state.Chat.proposal)) bots);
    Lui_ui.extension_property_signal context node "disabled" (Signal.map (fun state ->
      BoolValue (state.Chat.automation_save <> None)) bots);
    Lui_ui.on_event context node (function
      | ExtensionEvent (_, _, "choose", values) ->
        dispatch send (Chat.Rule_time (View_base.extension_int values "hour", View_base.extension_int values "minute"))
      | _ -> ());
    attach context parent node;
    node)

let rule_form ~native_header ~back source send bots =
  let rule state = state.Chat.proposal in
  let string key state = Data.string key (rule state) in
  let edit id label get key wrap =
    form_field source ~bots id label get (fun value -> dispatch send (Chat.Rule_field (key, wrap value))) in
  let day = Signal.map (fun state -> number_field "weekday" (rule state)) bots in
  let day_text = Signal.map (fun index -> Option.fold ~none:(tr source "Choose day") ~some:(weekday source) index) day in
  let selected = Signal.map (string "agent") bots in
  let follow_default = Signal.map (String.equal "") selected in
  let disabled = Signal.map (fun state ->
    let valid key max = match number_field key (rule state) with Some n -> n >= 0 && n <= max | None -> false in
    state.Chat.automation_save <> None || String.trim (string "prompt" state) = "" || String.trim (string "timeZone" state) = ""
    || not (Chat.is_configured state (Chat.automation_agent state))
    || not (valid "weekday" 6 && valid "hour" 23 && valid "minute" 59)) bots in
  column ~grow:1.0 ~gap:10 ~cross:`stretch [
    (if native_header then box [] else heading ~back (tr source
      (if (Signal.sample bots).Chat.automation_edit = None then "New Automation" else "Edit Automation")));
    scroll ~grow:1.0 [column ~gap:20 ~cross:`stretch [
      form_section (tr source "Task") [
        textarea ~text_signal:(Signal.map (string "prompt") bots) ~label:(tr source "Task")
          ~min_height:64 ~padding:12 ~foreground:"bots-ink" ~style_class:"composer-input"
          ~accessibility_identifier:"bots.rule.prompt"
          ~on_input:(fun value -> dispatch send (Chat.Rule_field ("prompt", `String value))) [];
      ];
      form_section (tr source "Schedule") [
        row ~min_height:44 ~gap:8 ~padding_horizontal:12 ~cross:`center [
          column ~grow:1.0 ~cross:`stretch [
            text ~value:(tr source "Repeats weekly on") ~font_size:"14" ~text_alignment:`start ~foreground:"bots-ink" [];
          ];
          row ~width:132 ~main:`end_ [
            menu ~text_signal:day_text ~label:(tr source "Day of the week") ~foreground:"bots-accent"
              ~accessibility_identifier:"bots.rule.weekday"
              (Array.to_list (Array.mapi (fun index _ ->
                dropdown_menu_item ~text:(weekday source index) ~selected:(reactive (fun day -> day = Some index) day)
                  ~on_press:(fun () -> dispatch send (Chat.Rule_field ("weekday", `Int index))) []) weekdays));
          ];
        ];
        box ~padding_horizontal:12 [rule_time_picker source send bots];
        edit "bots.rule.zone" "Time zone" (string "timeZone") "timeZone" (fun value -> `String value);
        reactive (fun error ->
          if error = "Invalid automation time zone or occurrence" then
            text ~value:(tr source error) ~foreground:"bots-warning" ~padding_horizontal:12 []
          else box []) (Signal.map (fun state -> state.Chat.automation_error) bots |> Signal.cutoff String.equal);
      ];
      form_section (tr source "Agent") [
        if_ ~test:(Signal.map (fun state -> Chat.is_configured state (Chat.bot_default state)) bots)
        (button ~text:"" ~label:(tr source "Follow Bot default") ~variant:`ghost ~padding:0 ~min_height:47
          ~selected_signal:follow_default ~accessibility_identifier:"bots.rule.default"
          ~on_press:(fun () -> dispatch send (Chat.Rule_field ("agent", `Null))) [
          row ~grow:1.0 ~min_height:47 ~padding_horizontal:12 ~cross:`center ~gap:10 [
            icon ~name:(`app "tab-bots") ~width:28 ~height:18 ~foreground:"bots-accent" [];
            column ~grow:1.0 ~cross:`stretch [
              text ~value:(tr source "Follow Bot default") ~text_alignment:`start
                ~style_class:"body" ~foreground:"bots-ink" [];
            ];
            if_ ~test:follow_default
              (icon ~name:(`app "selection-done") ~width:18 ~height:18 ~foreground:"bots-accent" []);
          ];
        ]);
        agent_list source send bots ~selected (fun agent -> Chat.Rule_field ("agent", `String agent));
      ];
    ]];
    reactive (function "" | "Invalid automation time zone or occurrence" -> box [] | message ->
      text ~value:(tr source message) ~foreground:"bots-warning" ~padding_horizontal:8 [])
      (Signal.map (fun state -> state.Chat.automation_error) bots |> Signal.cutoff String.equal);
    if_ ~test:(Signal.map (fun state -> state.Chat.automation_save <> None) bots)
      (row ~gap:8 ~cross:`center [spinner ~width:16 ~height:16 [];
        text ~value:(tr source "Saving…") ~foreground:"bots-muted" []]);
    form_footer source send ~disabled
      (if (Signal.sample bots).Chat.automation_edit = None then "Create automation" else "Save")
      "bots.rule.save" Chat.Save_automation;
  ]

let sessions ~native_header ~back source send bots bot_id ~needs =
  custom (fun context parent ->
    let own signal = Signal.own_signal context.Lui_ui.ui_scope signal in
    let query = own (Signal.map (fun state -> state.Chat.sessions_query) bots |> Signal.cutoff String.equal) in
    let searching = own (Signal.map (fun state -> state.Chat.sessions_searching) bots |> Signal.cutoff Bool.equal) in
    let results = own (Signal.map (fun state ->
      let query = String.trim state.Chat.sessions_query in
      match state.Chat.sessions_result with
      | Some (key, filter, rows, more) when key = query && filter = needs -> rows, more, state.Chat.sessions_error
      | _ ->
        let rows = Data.list "sessions" state.Chat.view in
        List.filter (Chat.session_matches ~needs ~query) rows, query = "" && (List.length rows = 100 || needs),
        state.Chat.sessions_error) bots |> Signal.cutoff (=)) in
    let rows = own (Signal.map (fun (rows, _, _) -> rows) results |> Signal.cutoff (=)) in
    let search_label = tr source "Search by title" in
    let session_list = match Lui_ui.host context with
      | KotlinHost ->
        let restored = Signal.constant context.ui_scheduler (Signal.sample bots).Chat.sessions_anchor in
        let previous = ref (Signal.sample restored) in
        let anchor first _ =
          match (if first < 0 then None else List.nth_opt (Signal.sample rows) first) with
          | Some row ->
            let id = Data.string "id" row in
            if Some id <> !previous then (previous := Some id; dispatch send (Chat.Session_anchor id))
          | _ -> () in
        virtual_list ~grow:1.0 ~accessibility_identifier:"bots.sessions.scroll" [
          View_rows.windowed_keyed ~scroll_target:restored ~on_visible_range:anchor ~identifier:"bots.sessions.rows"
            ~source:rows ~key:(Data.string "id") ~cmp:String.compare ~item_extent:62 ~style:`plain
            ~mount:(fun session -> list_item ~padding:0 ~separator:`hidden
              [reactive (session_row source send bot_id) session]) ()]
      | _ -> scroll ~grow:1.0 ~accessibility_identifier:"bots.sessions.scroll" [column ~gap:4 [
          keyed ~source:rows ~key:(Data.string "id") ~cmp:String.compare ~mount:(fun session ->
            reactive (session_row source send bot_id) session);
        ]] in
    column ~gap:8 ~grow:1.0 ~cross:`stretch [
      (if native_header then box [] else heading ~back (tr source (if needs then "Needs you" else "Sessions")));
      row ~gap:8 ~cross:`center [
        View_base.filter_search_field ~model_source:source ~grow:1.0 ~text_signal:query
          ~placeholder:search_label ~label:search_label ~accessibility_identifier:"bots.sessions.search"
          ~on_input:(fun value -> dispatch send (Chat.Session_query value)) ();
        action source send ~variant:`ghost ~disabled_signal:searching "Search all" "bots.sessions.search-all"
          (Chat.Search_sessions false);
      ];
      reactive (fun (rows, _, error) ->
        if error <> "" then text ~value:(tr source error) ~foreground:"bots-warning" []
        else if rows = [] then text ~value:(tr source (if Signal.sample query = "" then "No sessions yet" else "No matching sessions"))
          ~foreground:"bots-muted" ~padding_vertical:12 []
        else box []) results;
      session_list;
      if_ ~test:(own (Signal.map (fun (_, more, _) -> more) results))
        (action source send ~variant:`ghost ~disabled_signal:searching "Load more" "bots.sessions.more" (Chat.Search_sessions true));
      if_ ~test:searching (spinner ~width:16 ~height:16 []);
    ] |> mount context ?parent)

let toolbar_button source icon label id on_press =
  icon_button ~icon:(`app icon) ~variant:`ghost ~size:`icon
    ~style_class:"system-toolbar-icon" ~width:44 ~height:44 ~padding:0
    ~label:(tr source label) ~accessibility_identifier:id ~on_press []

let native_destination source send bots page body =
  custom (fun context parent ->
    let node = Lui_ui.platform_tweak context "native-navigation-title" in
    let text = Signal.constant context.ui_scheduler in
    let title, subtitle, actions = match page with
      | Chat.Main id ->
        let sessions needs = dispatch send (Chat.Open (Chat.Sessions (id, needs))) in
        let count = Signal.map2 (fun total state ->
          total - (if Chat.approval state = `Null then 0 else 1)) (needs_you bots) bots |> Signal.cutoff Int.equal in
        let attention = Signal.map (fun count -> count > 0) count |> Signal.cutoff Bool.equal in
        let manage = can_manage bots in
        let fresh = Signal.map (fun state -> Chat.conversation_id state <> ""
          && not (Chat.control_pending state "/conversation/reset")) bots in
        let overflow = if_ ~test:(Signal.map2 ( || ) fresh (Signal.map2 ( || ) manage attention))
          (box ~width:44 ~height:44 [
            menu ~icon:(`app "more-horiz") ~label:(tr source "More")
              ~accessibility_identifier:"bots.more" [
                if_dropdown_menu_item ~test:attention
                  (dropdown_menu_item ~text:(tr source "Sessions")
                    ~accessibility_identifier:"bots.sessions" ~on_press:(fun () -> sessions false) []);
                if_dropdown_menu_item ~test:fresh
                  (dropdown_menu_item ~text:(tr source "Start fresh") ~accessibility_identifier:"bots.start-fresh"
                    ~on_press:(fun () -> dispatch send Chat.Start_fresh) []);
                if_dropdown_menu_item ~test:manage
                  (dropdown_menu_item ~text:(tr source "Bot settings") ~accessibility_identifier:"bots.settings"
                    ~on_press:(fun () -> dispatch send (Chat.Open (Chat.Settings id))) []);
              ];
          ]) in
        Signal.map (fun name -> if name = "" then tr source "Bot" else name) (bot_name bots),
        Signal.map (fun state -> Chat.label (Chat.bot_default state)) bots |> Signal.cutoff String.equal,
        [toolbar_button source "bots-new-task" "New task" "bots.new-task" (fun () -> dispatch send Chat.New_task);
         if_ ~test:(Signal.map not attention)
           (toolbar_button source "bots-sessions" "Sessions" "bots.sessions" (fun () -> sessions false));
         if_ ~test:attention (toolbar_button source "bots-attention" "Needs you" "bots.needs-you-header" (fun () -> sessions true));
         overflow]
      | Thread _ ->
        let details = thread_details source bots in
        let url = Signal.map (fun (_, _, url) -> url) details in
        let run = if_ ~test:(Signal.map Option.is_some url)
          (toolbar_button source "bots-external" "Open run" "bots.thread.open-run" (fun () ->
            Option.iter (fun url -> ignore (send (Model.OpenExternalURL url))) (Signal.sample url))) in
        Signal.map (fun (title, _, _) -> title) details, Signal.map (fun (_, subtitle, _) -> subtitle) details, [run]
      | Sessions (_, needs) -> text (tr source (if needs then "Needs you" else "Sessions")), text "", []
      | Create -> text (tr source "New Bot"), text "", []
      | Settings _ -> text (tr source "Bot Settings"), text "", []
      | Automation _ -> Signal.map (fun state ->
          tr source (if state.Chat.automation_edit = None then "New Automation" else "Edit Automation")) bots, text "", []
      | Index -> assert false in
    Lui_ui.extension_property_signal context node "title" (Signal.map View_base.string_wire_value title);
    Lui_ui.extension_property_signal context node "subtitle" (Signal.map View_base.string_wire_value subtitle);
    (* The tweak owns one container with the body followed by native toolbar actions. *)
    ignore (mount context ~parent:node (box (body :: actions)));
    attach context parent node;
    node)

let screen ?page ~bottom_spacing source send =
  custom (fun context parent ->
    let bots = chat source in
    let render_page ~native_header ~active ~back bots = function
      | Chat.Index -> bot_list source send bots
      | Create -> settings ~native_header ~back source send bots ~creating:true
      | Main id -> conversation ~native_header ~active ~back source send bots id
      | Thread _ -> thread ~native_header ~active ~back source send bots
      | Settings _ -> settings ~native_header ~back source send bots ~creating:false
      | Automation _ -> rule_form ~native_header ~back source send bots
      | Sessions (id, needs) -> sessions ~native_header ~back source send bots id ~needs in
    let spacing page = if Chat.is_bot_page page then 8 else bottom_spacing in
    let content pages bots screen =
      themed ~tokens:colors (column ~grow:1.0 ~background:"bots-wall" ~accessibility_identifier:"bots.screen" [
        View_base.with_int_prop_signal Lui_protocol.MarginBottom (Signal.map spacing pages)
        (column ~grow:1.0 ~gap:8 ~padding_horizontal:18 ~margin_top:6 [
          screen; feedback source send bots;
        ]);
      ]) in
    let body = match page with
      | None ->
        let pages = Signal.cutoff (=) (Signal.map (fun state -> state.Chat.page) bots) in
        let back = [icon_control source send "navigation-back" "Back" "bots.back" Chat.Back] in
        let active = Signal.constant context.ui_scheduler true in
        content pages bots (dyn (render_page ~native_header:false ~active ~back bots) pages)
      | Some page ->
        (* Keep each covered native destination on its own content during transitions. *)
        let initial = Signal.sample bots in
        let retained = Signal.state context.ui_scheduler
          (if initial.Chat.page = page then initial else {Chat.empty with page}) in
        ignore (Signal.own context.ui_scope (Signal.subscribe ~emit_initial:false bots (fun state ->
          if state.Chat.page = page then Signal.set retained state
          else
            let cached = Signal.get_state retained in
            if cached.active_mention <> None || cached.focus_request then
              Signal.set retained {cached with active_mention = None; focus_request = false})));
        let retained = Signal.value retained in
        let native_header = page <> Chat.Index in
        let active = Signal.map (fun state -> state.Chat.page = page) bots |> Signal.cutoff Bool.equal in
        let body = content (Signal.constant context.ui_scheduler page) retained
          (render_page ~native_header ~active ~back:[] retained page) in
        if native_header then native_destination source send retained page body else body in
    mount context ?parent body)
