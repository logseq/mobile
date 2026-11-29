open Lui_elements

let attachment_picker_items ~audio item model_source context send =
  let items = [
      item ~icon:(`app "toolbar-attachment")
        ~accessibility_identifier:"button.attachment.files"
        ~text:(View_base.tr (Signal.sample model_source) "File")
        ~on_press:(fun _ ->
          ignore (send (Model.ChooseAttachment "files")))
        [];
      item ~icon:(`app "toolbar-camera")
        ~accessibility_identifier:"button.attachment.camera"
        ~text:(View_base.tr (Signal.sample model_source) "Camera")
        ~on_press:(fun _ ->
          ignore (send (Model.ChooseAttachment "camera")))
        [];
      item ~icon:(`app "composer-photo")
        ~accessibility_identifier:"button.attachment.photos"
        ~text:(View_base.tr (Signal.sample model_source) "Photo")
        ~on_press:(fun _ ->
          ignore (send (Model.ChooseAttachment "photos")))
        [];
    ] @ (if not audio then [] else [
      item ~icon:(`app "toolbar-audio")
        ~accessibility_identifier:"button.attachment.audio"
        ~text:(View_base.tr (Signal.sample model_source) "Audio recording")
        ~on_press:(fun _ ->
          ignore (send (Model.ChooseAttachment "audio")))
        [];
    ]) in
  if Lui_ui.host context = KotlinHost then items else List.rev items

let composer_default_action_foreground = "border"

let uses_ios_composer_controls context =
  Lui_ui.platform context = IOS && Lui_ui.host context = SwiftUIHost

let composer_action_foreground context =
  match Lui_ui.host context with
  | KotlinHost -> "muted-foreground"
  | SwiftUIHost when Lui_ui.platform context = IOS -> "muted-foreground"
  | _ -> composer_default_action_foreground

let composer_attachment_control ?(width = 32) ?(height = 44) ?size
    ?(foreground = composer_default_action_foreground) ?(identifier = "button.attachment") ?(audio = true)
    ?disabled_signal
    model_source (context : Lui_ui.ui_context) send : t =
  if Lui_ui.host context = KotlinHost then
    let item ~icon ~accessibility_identifier ~text ~on_press children =
      dropdown_menu_item ~icon ~accessibility_identifier ~text ~on_press children in
    menu_trigger ~icon:(`app "composer-add") ~foreground ?disabled_signal
      ~label:(View_base.tr (Signal.sample model_source) "Add attachment")
      ~accessibility_identifier:identifier
      (dropdown_menu (attachment_picker_items ~audio item model_source context send))
  else
    let item ~icon ~accessibility_identifier ~text ~on_press _ =
      context_menu_item ~icon ~accessibility_identifier ~text ~on_press () in
    icon_button ~icon:(`app "composer-add") ~variant:`ghost ~width ~height ~foreground ?disabled_signal
      ?size
      ~label:(View_base.tr (Signal.sample model_source) "Add attachment") ~accessibility_identifier:identifier
      [context_menu (attachment_picker_items ~audio item model_source context send)]

let composer_attachment_button model_source context send =
  composer_attachment_control ~foreground:(composer_action_foreground context)
    ?size:(if Lui_ui.platform context = IOS then Some `sm else None) model_source context send

let composer_asset_preview (context : Lui_ui.ui_context) asset_source : t =
  let asset = Signal.sample asset_source in
  let title = View_base.composer_asset_title asset in
  let path = View_base.composer_asset_path asset in
  if View_base.composer_asset_is_image context asset then
    file_image ~path ~max_pixel_size:384 ~fit:`fill ~width:128 ~height:128
      ~corner_radius:12 ~background:"secondary" ~label:title []
  else
    column ~width:128 ~height:128 ~main:`center ~cross:`center ~gap:4
      ~padding:4 ~background:"secondary" ~corner_radius:12
      [ icon ~name:(`app "composer-file") [];
        text ~value:title ~style_class:"caption line-clamp-3" [] ]

let composer_asset_view model_source (context : Lui_ui.ui_context) asset_source send : t =
  let asset : Model.composer_asset = Signal.sample asset_source in
  let label = View_base.tr (Signal.sample model_source) "Remove attachment" in
  let remove () =
    ignore (send (Model.RemoveComposerAsset (Signal.sample asset_source).uuid)) in
  let preview = composer_asset_preview context asset_source in
  let contents =
    if uses_ios_composer_controls context then [
      custom (fun context parent ->
        let node = Lui_ui.extension context "composer-attachment-remove" in
        Lui_ui.extension_property context node "label" (StringValue label);
        Lui_ui.on_event context node (function
          | ExtensionEvent (_, _, "remove", _) -> remove ()
          | _ -> ());
        ignore (mount context ~parent:node preview);
        attach context parent node;
        node);
    ] else [
      preview;
      column ~width:128 ~height:128 ~padding:4 ~main:`start [
        row ~main:`end_ ~height:24 [
          icon_button ~icon:(`app "close") ~variant:`ghost ~size:`sm ~width:24
            ~height:24 ~corner_radius:12 ~background:"muted-foreground" ~foreground:"white" ~label
            ~accessibility_identifier:"composer.asset.remove" ~on_press:remove [];
        ];
        spacer ~grow:1.0 [];
      ];
    ] in
  stack ~width:128 ~height:128
    ~accessibility_identifier:(View_base.composer_asset_identifier asset)
    contents

let task_status_row model_source status_source send =
  let status = Signal.sample status_source in
  dropdown_menu_item
    ~text:(reactive View_base.task_status_title status_source)
    ~icon:(View_base.icon_of_wire_name (View_base.task_status_icon_name status))
    ~foreground:(View_base.task_status_foreground status)
    ~selected:(reactive (fun (current : Model.logseq_model) ->
      match current.selected_task_status with
      | Some selected -> selected.uuid = status.uuid
      | None -> false) model_source)
    ~accessibility_identifier:(View_base.task_status_identifier status)
    ~on_press:(fun _ ->
      ignore
        (send
           (Model.ChooseTaskStatus
              (Signal.sample status_source).uuid)))
    []

let task_status_context_row model_source status_source send =
  let status = Signal.sample status_source in
  context_menu_item
    ~text:(reactive View_base.task_status_title status_source)
    ~icon:(View_base.icon_of_wire_name (View_base.task_status_icon_name status))
    ~foreground:(View_base.task_status_foreground status)
    ~selected:(reactive (fun (current : Model.logseq_model) ->
      match current.selected_task_status with
      | Some selected -> selected.uuid = status.uuid
      | None -> false) model_source)
    ~accessibility_identifier:(View_base.task_status_identifier status)
    ~on_press:(fun () -> ignore (send (Model.ChooseTaskStatus (Signal.sample status_source).uuid))) ()

let composer_task_status_button (context : Lui_ui.ui_context) model_source send : t =
  let selected =
    Signal.map (fun (current : Model.logseq_model) -> current.selected_task_status <> None)
      model_source in
  let label = View_base.tr (Signal.sample model_source) "Task status" in
  if Lui_ui.host context = KotlinHost then
    custom (fun context parent ->
      let node = Lui_ui.extension context "composer-task-toggle" in
      Lui_ui.extension_property context node "label" (Lui_protocol.StringValue label);
      Lui_ui.extension_property_signal context node "selected"
        (Signal.map (fun value -> Lui_protocol.BoolValue value) selected);
      Lui_ui.on_event context node (function
        | Lui_protocol.ExtensionEvent (_, _, "press", _) -> ignore (send Model.ToggleComposerTodo)
        | _ -> ());
      attach context parent node;
      node)
  else
    let foreground (current : Model.logseq_model) =
      match current.selected_task_status with
      | Some _ when uses_ios_composer_controls context -> "link"
      | Some status -> View_base.task_status_foreground status
      | None -> composer_action_foreground context in
    icon_button ~icon:(`app "toolbar-task") ~variant:`ghost ~width:32 ~height:44
      ?size:(if Lui_ui.platform context = IOS then Some `sm else None)
      ~foreground:(reactive foreground model_source) ~selected_signal:selected ~label
      ~accessibility_identifier:"button.task-status"
      ~on_press:(press send Model.ToggleComposerTodo) []

let composer_task_date_button (context : Lui_ui.ui_context) model_source send field : t =
  let icon, label = if field = "scheduled" then "calendar", "Scheduled" else "deadline", "Deadline" in
  let foreground (current : Model.logseq_model) =
    if List.mem_assoc field current.composer_task_dates then "foreground"
    else if uses_ios_composer_controls context && View_base.task_status_selected_ current then "link"
    else composer_action_foreground context in
  icon_button ~icon:(`app icon) ~variant:`ghost
    ?size:(if Lui_ui.platform context = IOS then Some `sm else None)
    ~width:(if Lui_ui.host context = KotlinHost then 48 else 32) ~height:44
    ~foreground:(reactive foreground model_source)
    ~label:(View_base.tr (Signal.sample model_source) label)
    ~accessibility_identifier:("button.composer." ^ field)
    ~on_press:(fun _ -> ignore (send (Model.OpenComposerTaskDate field))) []

let composer_task_date_buttons context model_source send : t list =
  let visible = Signal.map View_base.task_status_selected_ model_source in
  let buttons = List.map (fun field ->
    stack [composer_task_date_button context model_source send field]) ["scheduled"; "deadline"] in
  if uses_ios_composer_controls context then List.map (if_ ~test:visible) buttons
  else [if_ ~test:visible (row ~gap:8 ~cross:`center buttons)]

let with_press handler (elem : t) : t =
 custom (fun context parent ->
  let node = mount context ?parent elem in
  enable context node Lui_protocol.PressEnabled;
  register_press context node handler;
  node)

let composer_send_button model_source context ?send_icon ?(touch_size = 36)
    ~identifier ~label send_disabled on_send : t =
  let label = View_base.tr (Signal.sample model_source) label in
  let android_icon = Option.value send_icon ~default:(`send : icon) in
  let apple_icon = Option.value send_icon ~default:(`arrow_up : icon) in
  if Lui_ui.platform context = Lui_protocol.AndroidOS then
    icon_button ~icon:android_icon ~variant:`primary ~size:`icon ~width:48 ~height:48
      ~label ~accessibility_identifier:identifier ?disabled_signal:send_disabled
      ~on_press:on_send []
  else
    icon_button ~icon:apple_icon ~variant:`ghost ~width:touch_size ~height:touch_size
      ~background:"black" ~foreground:"white" ~corner_radius:(touch_size / 2) ~label
      ~accessibility_identifier:identifier ?disabled_signal:send_disabled
      ~on_press:on_send []

let composer_tag_chips model_source send : t =
  if_ ~test:(Signal.map (fun (model : Model.logseq_model) -> model.composer_tags <> []) model_source)
    (scroll ~orientation:`horizontal ~height:40 [row ~gap:6 [
      keyed ~source:(Signal.map (fun (model : Model.logseq_model) -> model.composer_tags) model_source)
        ~key:(fun (tag : Model.sidebar_page) -> tag.uuid) ~cmp:String.compare
        ~mount:(fun source -> let tag = Signal.sample source in
          button ~text:(reactive (fun (tag : Model.sidebar_page) -> "#" ^ tag.title) source)
            ~icon:(`app "close") ~icon_placement:`trailing ~variant:`secondary ~corner_radius:16
            ~style_class:"caption single-line" ~min_height:32 ~padding_vertical:0 ~padding_horizontal:10
            ~foreground:"muted-foreground" ~label:("Remove tag " ^ tag.title)
            ~accessibility_identifier:("button.composer.tag.remove." ^ tag.uuid)
            ~on_press:(fun _ -> ignore (send (Model.RemoveComposerTag (Signal.sample source).uuid))) [])
    ]])

let composer_tag_picker model_source send : t =
  if_ ~test:(Signal.map (fun (model : Model.logseq_model) -> model.composer_tags_open && not model.composer_tags_loading) model_source)
    (custom (fun context parent ->
      let model : Model.logseq_model = Signal.sample model_source in
      let seen = Hashtbl.create 32 in
      let options = List.filter (fun (tag : Model.sidebar_page) ->
        if Hashtbl.mem seen tag.uuid then false else (Hashtbl.add seen tag.uuid (); true))
        (model.composer_tag_choices @ model.composer_tags) in
      let property = `Assoc ["attr", `String "block/tags"; "title", `String "Tags"; "kind", `String "class";
        "many", `Bool true; "ref", `Bool true; "editable", `Bool true; "closed", `Bool false;
        "canCreate", `Bool true; "textLayout", `Bool false;
        "filterValues", `List (List.map (fun (tag : Model.sidebar_page) ->
          `Assoc ["title", `String tag.title; "match", `List [`String tag.uuid]]) options);
        "raw", `Assoc ["type", `String "set"; "value", `List (List.map (fun (tag : Model.sidebar_page) ->
          `Assoc ["type", `String "ref-uuid"; "value", `String tag.uuid]) model.composer_tags)]] in
      mount context ?parent
        (View_query.property_editor ~id:"composer.tags" ~column:property model_source property
          (fun () -> ignore (send Model.CloseComposerTags))
          ~submit:(fun fields ->
            let strings name = match List.assoc_opt name fields with Some (`List values) ->
              List.filter_map (function `String value -> Some value | _ -> None) values | _ -> [] in
            let selected = List.filter_map (fun uuid -> List.find_opt (fun (tag : Model.sidebar_page) -> tag.uuid = uuid) options)
              (strings "selectedValues") in
            let created = List.map (fun title ->
              {Model.uuid = "new:" ^ Dev_query.Unicode.lowercase title; title; page_journal_day = None})
              (strings "newValues") in
            let seen = Hashtbl.create 8 in
            let tags = List.filter (fun (tag : Model.sidebar_page) ->
              let key = Dev_query.Unicode.lowercase tag.title in
              if Hashtbl.mem seen key then false else (Hashtbl.add seen key (); true)) (selected @ created) in
            ignore (send (Model.SetComposerTags tags))))))

let composer_surface model_source ?key ?accessibility_identifier ?attachments ?tag_strip
    ?attachments_visible_signal ?(attachment_height = 140) ?(actions = []) ~placeholder ?placeholder_signal ?label ?text
    ?text_signal ?text_revision ?caret ?on_caret ?on_native_input ?(autofocus = false) ?autofocus_signal ?submit_on_enter
    ?send_icon ?touch_size ?send_disabled_signal ?on_input ?on_submit ?on_send ?on_press
    ?(field_identifier = "field.composer") ?(send_identifier = "button.send")
    ?(send_label = "Send") ?send_label_signal ?(compact = false) ()
    : t =
 custom (fun context parent ->
  (* A tap gesture around the whole capsule competes with its native menus.
     Only unused space should request focus; controls own their own touches. *)
  let focus_target ~height ~accessibility_identifier =
    match on_press with
    | None -> box ~height ~accessibility_identifier []
    | Some handler ->
      button ~text:"" ~variant:`ghost ~grow:1.0 ~height ~padding_horizontal:0
        ~label:(View_base.tr (Signal.sample model_source) "Focus capture") ~accessibility_identifier ~on_press:handler [] in
  let attachment_strip =
    match attachments with
    | None -> []
    | Some content ->
      let strip =
        scroll ~orientation:`horizontal ~height:attachment_height [ row ~gap:8 [ content ] ]
      in
      [
        (match attachments_visible_signal with
         | None -> strip
         | Some test -> if_ ~test strip);
      ]
  in
  let field =
    match text_revision, text_signal, autofocus_signal, on_native_input, caret, on_caret with
    | Some revision, Some text, Some focus, Some on_native_input, Some caret, Some on_caret
      when List.mem (Lui_ui.host context) [SwiftUIHost; KotlinHost] ->
      custom (fun context parent ->
        let open Lui_protocol in
        let node = Lui_ui.extension context "native-bot-composer" in
        let placeholder_signal = Option.value
          ~default:(Signal.constant context.ui_scheduler placeholder) placeholder_signal in
        Lui_ui.extension_property_signal context node "placeholder"
          (Signal.map View_base.string_wire_value placeholder_signal);
        Lui_ui.extension_property context node "label" (StringValue (Option.value ~default:placeholder label));
        Lui_ui.extension_property_signal context node "text" (Signal.map View_base.string_wire_value text);
        Lui_ui.extension_property_signal context node "caret" (Signal.map View_base.int_wire_value caret);
        Lui_ui.extension_property_signal context node "text-revision" (Signal.map View_base.int_wire_value revision);
        Lui_ui.extension_property_signal context node "focus-request" (Signal.map View_base.bool_wire_value focus);
        Lui_ui.on_event context node (function
          | ExtensionEvent (_, _, "change", values) ->
            (match String_map.find_opt "value" values, String_map.find_opt "offset" values with
             | Some (StringValue text), Some (IntValue offset) -> on_native_input text offset
             | _ -> ())
          | ExtensionEvent (_, _, "caret", values) ->
            (match String_map.find_opt "offset" values with Some (IntValue offset) -> on_caret offset | _ -> ())
          | _ -> ());
        attach context parent node;
        node)
    | _ ->
      let field = textarea ~min_height:36 ~style_class:"composer-input" ~placeholder ?placeholder_signal
        ~label:(Option.value ~default:placeholder label)
        ?text ?text_signal ~autofocus ?submit_on_enter
        ~accessibility_identifier:field_identifier ?on_input ?on_submit [] in
      match autofocus_signal with
      | None -> field
      | Some signal -> View_base.with_bool_prop_signal Lui_protocol.Autofocus signal field in
  let field = match tag_strip with None -> field | Some tags -> column ~gap:0 [field; tags] in
  let send_button = match on_send with
    | None -> []
    | Some on_send ->
      let button = composer_send_button model_source context ?send_icon ?touch_size ~identifier:send_identifier
        ~label:send_label send_disabled_signal on_send in
      [ match send_label_signal with
        | None -> button
        | Some signal_ -> View_base.with_label_signal signal_ button ] in
  let grow = if compact then None else Some 1.0 in
  let surface =
    if Lui_ui.host context = KotlinHost then
      column ?key ?accessibility_identifier ?grow ~gap:4 ~padding:8
        ~background:"surface-container-highest" ~corner_radius:28
        (attachment_strip
         @ [ field;
             row ~gap:8 ~height:48 ~cross:`center
               ~accessibility_identifier:"row.composer.controls"
               (actions
                @ [ spacer ~grow:1.0
                      ~accessibility_identifier:"spacer.composer.controls" [] ]
                @ send_button) ])
    else
    (* Keep the established Apple capsule and its unused-space focus targets. *)
    column ?key ?accessibility_identifier ?grow ~min_height:58 ~main:`end_
      ~gap:0
      ~padding_horizontal:16
      ~padding_vertical:8
      ~background:"glass"
      ~corner_radius:24
      ([ focus_target ~height:6 ~accessibility_identifier:"spacer.composer.top" ]
       @ attachment_strip
       @ [
           field;
           focus_target ~height:8
             ~accessibility_identifier:"spacer.composer.field-controls";
           row ~gap:8 ~height:44 ~cross:`center
             ~accessibility_identifier:"row.composer.controls"
             (actions
              @ [
                  (match on_press with
                   | None -> spacer ~grow:1.0 ~accessibility_identifier:"spacer.composer.controls" []
                   | Some _ -> focus_target ~height:44
                       ~accessibility_identifier:"spacer.composer.controls");
                ]
              @ send_button);
         ])
  in
  mount context ?parent surface)

let comment_input model_source ~autofocus ~text_signal ~disabled_signal ~on_input ~on_submit =
  let placeholder = View_base.tr (Signal.sample model_source) "Write a comment" in
  composer_surface model_source ~placeholder ~autofocus ~text_signal ~on_input
    ~field_identifier:"field.comment" ~accessibility_identifier:"surface.comment.composer"
    ~send_identifier:"button.comment.post" ~send_label:"Post comment"
    ~send_disabled_signal:disabled_signal ~on_send:(fun _ -> on_submit ())
    ~on_submit:(fun _ -> on_submit ()) ~compact:true ()

let bot_input model_source ~placeholder ~label ~actions ~assets ~send
    ~text_signal ~text_revision ~autofocus_signal ~send_label ~disabled_signal ~attachment_disabled
    ~missing_assets ~caret ~on_caret ~on_input ~on_send =
  custom (fun context parent ->
    let tr value = View_base.tr (Signal.sample model_source) value in
    let pick = function Model.ChooseAttachment kind -> send (Model.ChooseBotAttachment kind) | _ -> false in
    let attachment_button = composer_attachment_control ~audio:false ~width:44 ~disabled_signal:attachment_disabled
      ~foreground:(composer_action_foreground context) ~identifier:"bots.add-attachment" model_source context pick in
    let attachment_cards = keyed ~source:assets ~key:View_base.composer_asset_identifier ~cmp:String.compare
      ~mount:(fun asset ->
        let asset = Signal.sample asset in
        let id = asset.Bot_chat.uuid in
        let title = View_base.composer_asset_title asset and path = View_base.composer_asset_path asset in
        let missing = Signal.map (List.mem id) missing_assets |> Signal.cutoff Bool.equal in
        let image = View_base.composer_asset_is_image context asset in
        let preview =
          reactive (fun missing ->
            if image && not missing then file_image ~path ~width:36 ~height:36 ~max_pixel_size:108
              ~fit:`fill ~corner_radius:6 ~label:title []
            else icon ~name:(`app "composer-file") ~width:20 ~height:20 ~foreground:"muted-foreground" []) missing in
        let asset_label prefix =
          View_base.tr_named (Signal.sample model_source) prefix title in
        row ~gap:0 ~height:52 ~corner_radius:10 ~background:"secondary" ~cross:`center [
          button ~text:"" ~width:120 ~min_height:44 ~variant:`ghost ~padding_horizontal:6
            ~foreground:"bots-ink" ~label:(asset_label "Open attachment {1}") ~disabled_signal:missing
            ~accessibility_identifier:("bots.draft-attachment." ^ id)
            ~on_press:(fun () -> ignore (send (Model.ResolveAssetPreview (title, path)))) [
            row ~gap:6 ~cross:`center [
              preview;
              column ~grow:1.0 ~cross:`stretch [
                text ~value:title ~truncate:true ~font_size:"12" ~foreground:"bots-ink" [];
                if_ ~test:missing (text ~value:(tr "Missing file") ~font_size:"11" ~foreground:"bots-warning" []);
              ];
            ];
          ];
          icon_button ~icon:(`app "toolbar-unselect") ~variant:`ghost ~width:44 ~height:44 ~padding:0
            ~foreground:"bots-muted" ~label:(asset_label "Remove attachment {1}") ~accessibility_identifier:("bots.remove-attachment." ^ id)
            ~on_press:(fun () -> ignore (send (Model.BotsAction (Bot_chat.Remove_attachment id)))) [];
        ]) in
    composer_surface model_source ~placeholder:(Signal.sample placeholder)
      ~placeholder_signal:placeholder ~label ~actions:(attachment_button :: actions) ~text_signal ~text_revision ~autofocus_signal ~caret ~on_caret
      ~attachments:attachment_cards ~attachments_visible_signal:(Signal.map ((<>) []) assets)
      ~attachment_height:56 ~touch_size:44
      ~accessibility_identifier:"surface.bots.composer" ~field_identifier:"bots.composer"
      ~send_identifier:"bots.send" ~send_label_signal:send_label
      ~send_disabled_signal:disabled_signal ~on_native_input:on_input
      ~on_input:(fun draft -> on_input draft (String_kit.utf16_length draft)) ~on_send ~compact:true ()
    |> mount context ?parent)

let collapsed_composer model_source (context : Lui_ui.ui_context) send : t =
  if Lui_ui.host context = KotlinHost then
    row ~grow:1.0 ~height:56 ~gap:0 ~cross:`center
      ~padding_horizontal:4 ~background:"surface-container-low" ~corner_radius:28
      [ icon_button ~icon:(`app "toolbar-camera") ~variant:`ghost ~size:`icon
          ~width:48 ~height:48 ~foreground:"foreground" ~label:(View_base.tr (Signal.sample model_source) "Camera")
          ~accessibility_identifier:"button.composer.camera"
          ~on_press:(press send (Model.ChooseAttachment "camera")) [];
        button ~variant:`ghost ~grow:1.0 ~height:56 ~padding_horizontal:4
          ~foreground:"muted-foreground" ~text_alignment:`start ~style_class:"body"
          ~text:(View_base.tr (Signal.sample model_source) "Capture") ~label:(View_base.tr (Signal.sample model_source) "Capture")
          ~accessibility_identifier:"button.composer.expand"
          ~on_press:(press send Model.ExpandComposer) [] ]
  else
  let native_glass = Lui_ui.platform context = IOS && Lui_ui.host context = SwiftUIHost in
  let surface =
    row ~grow:1.0 ~height:58 ~gap:0 ~cross:`center ~corner_radius:999
    ?background:(if native_glass then None else Some "glass")
    [
      with_press (press send Model.ExpandComposer)
        (box ~width:8 ~height:58 []);
      composer_attachment_control ~width:44 ~height:58 ~foreground:"foreground"
        ~identifier:"button.composer.attachment" model_source context send;
      button ~variant:`ghost ~grow:1.0 ~height:58 ~padding_horizontal:0
        ~foreground:"muted-foreground" ~text_alignment:`start ~style_class:"body"
        ~label:(View_base.tr (Signal.sample model_source) "Capture") ~accessibility_identifier:"button.composer.expand"
        ~on_press:(press send Model.ExpandComposer) ~text:(View_base.tr (Signal.sample model_source) "Capture") [];
    ]
  in
  View_base.with_liquid_glass "bottom-capture" surface

let composer_view (context : Lui_ui.ui_context) model_source send : t =
  box ~accessibility_identifier:"surface.composer.root" ~grow:1.0
    ~min_height:58
    [
      if_
        ~test:(Signal.map View_base.composer_expanded_ model_source)
        (composer_surface model_source
           ~placeholder:(View_base.tr (Signal.sample model_source) "Capture") ~label:(View_base.tr (Signal.sample model_source) "Capture")
           ~text_signal:(reactive View_base.composer_draft model_source)
           ~autofocus_signal:
             (Signal.map View_base.composer_autofocus_ model_source)
           ~attachments:
             (keyed
                ~source:
                  (Signal.map View_base.model_composer_assets model_source)
                ~key:View_base.composer_asset_identifier ~cmp:compare
                ~mount:(fun asset_source ->
                  composer_asset_view model_source context asset_source send))
           ~attachments_visible_signal:
             (Signal.map View_base.composer_assets_present_ model_source)
           ~tag_strip:(composer_tag_chips model_source send)
           ~actions:
             ([
               stack [composer_attachment_button model_source context send];
               stack [composer_task_status_button context model_source send];
             ] @ composer_task_date_buttons context model_source send @ [
               stack [icon_button ~icon:(`app "toolbar-tag") ~variant:`ghost
                 ?size:(if Lui_ui.platform context = IOS then Some `sm else None)
                 ~foreground:(composer_action_foreground context)
                 ~width:(if Lui_ui.host context = KotlinHost then 48 else 32) ~height:44
                 ~label:(View_base.tr (Signal.sample model_source) "Add tags") ~accessibility_identifier:"button.composer.tags"
                 ~disabled_signal:(Signal.map (fun (model : Model.logseq_model) -> model.composer_tags_loading) model_source)
                 ~on_press:(press send Model.OpenComposerTags) []];
             ])
           ~send_icon:(if Lui_ui.host context = KotlinHost then `send
                       else `app "arrow-up")
           ~send_disabled_signal:
             (Signal.map View_base.composer_send_disabled_ model_source)
           ~on_input:(on_input send (fun text ->
                        Model.ChangeComposerDraft text))
           ~on_submit:(press send Model.SendComposer)
           ~on_send:(press send Model.SendComposer)
           ~on_press:(press send Model.FocusComposer)
           ());
      composer_tag_picker model_source send;
      if_
        ~test:(Signal.map View_base.composer_collapsed_ model_source)
        (collapsed_composer model_source context send);
    ]

let outliner_task_status_row row_source status_source send : dropdown_menu_item_el =
  let status = Signal.sample status_source in
  dropdown_menu_item
    ~text:(reactive View_base.task_status_title status_source)
    ~icon:(View_base.icon_of_wire_name (View_base.task_status_icon_name status))
    ~foreground:(View_base.task_status_foreground status)
    ~selected:(reactive (fun (row : Model.outline_row) ->
      Option.fold ~none:false
        ~some:(fun (selected : Model.task_status) -> selected.uuid = status.uuid)
        row.row_status) row_source)
    ~accessibility_identifier:
      (View_base.outliner_task_status_option_identifier status)
    ~on_press:(fun _ ->
      ignore
        (send
           (Model.SetOutlinerTaskStatus
              (View_base.outliner_row_uuid (Signal.sample row_source),
               (Signal.sample status_source).uuid))))
    []

let outliner_task_status_context_row row_source status_source send =
  let status = Signal.sample status_source in
  context_menu_item
    ~text:(reactive View_base.task_status_title status_source)
    ~icon:(View_base.icon_of_wire_name (View_base.task_status_icon_name status))
    ~foreground:(View_base.task_status_foreground status)
    ~selected:(reactive (fun (row : Model.outline_row) ->
      Option.fold ~none:false
        ~some:(fun (selected : Model.task_status) -> selected.uuid = status.uuid)
        row.row_status) row_source)
    ~accessibility_identifier:(View_base.outliner_task_status_option_identifier status)
    ~on_press:(fun () -> ignore (send (Model.SetOutlinerTaskStatus
      (View_base.outliner_row_uuid (Signal.sample row_source),
       (Signal.sample status_source).uuid)))) ()
