open Lui_protocol
open Lui_elements

let with_native_control_tint role (control : t) : t =
 custom (fun context parent ->
   match Lui_ui.profile context with
   | { profile_os = IOS; profile_host = SwiftUIHost } ->
     let tweak = Lui_ui.platform_tweak context "native-control-tint" in
     Lui_ui.extension_property context tweak "role" (StringValue role);
     ignore (mount context ~parent:tweak control);
     attach context parent tweak;
     tweak
   | _ -> mount context ?parent control)

let background_refresh_settings_rows context model_source =
  match Lui_ui.profile context with
  | { profile_os = IOS; profile_host = SwiftUIHost } ->
    let is state = Signal.map (fun current -> current.Model.background_refresh = state) model_source in
    let tr key = View_base.tr (Signal.sample model_source) key in
    let control ?settings ~dismiss message =
      custom (fun context parent ->
        let node = Lui_ui.extension context "background-refresh-control" in
        let set name key = Lui_ui.extension_property context node name (StringValue (tr key)) in
        set "label" "Background App Refresh";
        set "message" message;
        set "dismiss" dismiss;
        Option.iter (set "settings") settings;
        attach context parent node;
        node)
    in
    [
      if_ ~test:(is Model.RefreshDenied)
        (control ~settings:"Open system settings" ~dismiss:"Cancel"
           "Background sync may be delayed. In Settings → General → Background App Refresh, turn on both Background App Refresh and Logseq.");
      if_ ~test:(is Model.RefreshLowPower)
        (control ~dismiss:"OK"
           "Low Power Mode pauses Background App Refresh. You can turn it off in Settings → Battery.");
      if_ ~test:(is Model.RefreshRestricted)
        (toggle ~text:(tr "Background App Refresh (restricted)")
           ~accessibility_identifier:"switch.settings.background-app-refresh"
           ~disabled:true ~checked:false []);
    ]
  | _ -> []

let settings_language_choice_radio model_source
    (choice_source : Model.settings_language_choice Signal.signal) send :
    radio_el =
  let choice = Signal.sample choice_source in
  radio
    ~checked_signal:
      (Signal.map
         (fun (model : Model.logseq_model) ->
           Model.settings_language_choice_selected_ model choice)
         model_source)
    ~accessibility_identifier:
      (View_base.settings_language_choice_identifier choice)
    ~on_change:(fun _ ->
      ignore (send (Model.ChooseSettingsLanguage choice.id)))
    ~text:(View_base.settings_language_choice_title
             (Signal.sample model_source) choice) []

let settings_language_choice_menu_item model_source choice_source send : t =
  let choice = Signal.sample choice_source in
  menu_item
    ~text_signal:
      (Signal.map2 View_base.settings_language_choice_title model_source
         choice_source)
    ~accessibility_identifier:
      (View_base.settings_language_choice_identifier choice)
    ~on_press:(fun _ ->
      ignore (send (Model.ChooseSettingsLanguage choice.id)))
    []

let settings_language_control (context : Lui_ui.ui_context) model_source
    send : t =
  if Lui_ui.host context = KotlinHost then
    stack
      ~accessibility_identifier:"layout.settings.language-control"
      [
        select
          ~text_signal:
            (Signal.map View_base.settings_language_title model_source)
          ~label:(View_base.tr (Signal.sample model_source) "Language")
          ~accessibility_identifier:"picker.settings.language"
          ~on_press:(press send Model.OpenSettingsLanguageMenu)
          [];
        if_
          ~test:
            (Signal.map View_base.model_settings_language_menu_open_
               model_source)
          (dropdown_menu_view (dropdown_menu
             ~target:(Menu_anchor { side = `below; align = `end_; offset = 0. })
             ~min_width:220
             ~on_dismiss:(press send Model.CloseSettingsLanguageMenu)
             [
               keyed_dropdown_menu_item
                 ~source:
                   (Signal.map View_base.model_language_choices
                      model_source)
                 ~key:View_base.settings_language_choice_identifier
                 ~cmp:compare
                 ~mount:(fun choice_source ->
                   let choice = Signal.sample choice_source in
                   dropdown_menu_item
                     ~text_signal:
                       (Signal.map2
                          View_base.settings_language_choice_title
                          model_source choice_source)
                     ~selected_signal:
                       (Signal.map
                          (fun (model : Model.logseq_model) ->
                            Model.settings_language_choice_selected_
                              model choice)
                          model_source)
                     ~accessibility_identifier:
                       (View_base.settings_language_choice_identifier
                          choice)
                     ~on_press:(fun _ ->
                       ignore
                         (send (Model.ChooseSettingsLanguage choice.id)))
                     []);
             ]));
      ]
  else
    radio_group ~label:(View_base.tr (Signal.sample model_source) "Language") ~style_class:"menu"
      ~accessibility_identifier:"picker.settings.language"
      [
        keyed_radio
          ~source:(Signal.map View_base.model_language_choices model_source)
          ~key:View_base.settings_language_choice_identifier
          ~cmp:compare
          ~mount:(fun choice_source ->
            settings_language_choice_radio model_source choice_source send);
      ]
    |> with_native_control_tint "picker"

let settings_theme_picker ~id ~label ~choices ~selected ~menu_open
    ~open_menu ~close_menu ~choose context model_source send : t =
  let current = Signal.sample model_source in
  let label = View_base.tr current label in
  let picker_id = "picker.settings." ^ id in
  let option_id choice = picker_id ^ ".option." ^ choice in
  let selected_signal choice =
    Signal.map (fun model -> selected model = choice) model_source in
  if Lui_ui.host context = KotlinHost then
    stack ~accessibility_identifier:("layout.settings." ^ id ^ "-control")
      [
        select
          ~text_signal:(Signal.map (fun current ->
            match List.assoc_opt (selected current) choices with
            | Some title -> View_base.tr current title
            | None -> "") model_source)
          ~label ~accessibility_identifier:picker_id
          ~on_press:(press send open_menu) [];
        if_ ~test:(Signal.map menu_open model_source)
          (dropdown_menu_view (dropdown_menu
             ~target:(Menu_anchor { side = `below; align = `end_; offset = 0. })
             ~min_width:160 ~on_dismiss:(press send close_menu)
             (List.map (fun (choice, title) ->
               dropdown_menu_item ~text:(View_base.tr current title)
                 ~selected_signal:(selected_signal choice)
                 ~accessibility_identifier:(option_id choice)
                 ~on_press:(press send (choose choice)) []) choices)));
      ]
  else
    radio_group ~label ~style_class:"menu" ~accessibility_identifier:picker_id
      (List.map (fun (choice, title) ->
        radio ~text:(View_base.tr current title)
          ~checked_signal:(selected_signal choice)
          ~accessibility_identifier:(option_id choice)
          ~on_change:(fun _ -> ignore (send (choose choice))) []) choices)
    |> with_native_control_tint "picker"

let settings_appearance_control context model_source send =
  settings_theme_picker ~id:"appearance" ~label:"Theme"
    ~choices:[ "system", "System"; "light", "Light"; "dark", "Dark" ]
    ~selected:(fun (model : Model.logseq_model) ->
      match model.appearance with "light" | "dark" -> model.appearance | _ -> "system")
    ~menu_open:View_base.model_settings_appearance_menu_open_
    ~open_menu:Model.OpenSettingsAppearanceMenu
    ~close_menu:Model.CloseSettingsAppearanceMenu ~choose:(fun mode -> Model.ChangeAppearance mode)
    context model_source send

let settings_dark_theme_control context model_source send =
  settings_theme_picker ~id:"dark-theme" ~label:"Dark theme"
    ~choices:[ "black", "Black"; "solarized", "Solarized" ]
    ~selected:(fun (model : Model.logseq_model) -> model.dark_theme)
    ~menu_open:(fun model -> model.Model.settings_dark_theme_menu_open)
    ~open_menu:Model.OpenSettingsDarkThemeMenu
    ~close_menu:Model.CloseSettingsDarkThemeMenu ~choose:(fun theme -> Model.ChangeDarkTheme theme)
    context model_source send

let settings_community_link_row (context : Lui_ui.ui_context) model_source
    link_source send : t =
  let link = Signal.sample link_source in
  if Lui_ui.host context = KotlinHost then
    column ~gap:12
      [
        list_item
          ~text_signal:
            (Signal.map2 View_base.settings_community_link_title
               model_source link_source)
          ~icon:(`app "open-external") ~padding:0
          ~accessibility_identifier:
            (View_base.settings_community_link_identifier link)
          ~on_press:(fun _ ->
            ignore
              (send
                 (Model.OpenExternalURL
                    (Signal.sample link_source
                       : Model.settings_community_link).url)))
          [];
        if_
          ~test:
            (Signal.map2
               View_base.settings_community_link_needs_separator_
               model_source link_source)
          (separator []);
      ]
  else
    column ~gap:12
      [
        list_item
          ~text_signal:
            (Signal.map2 View_base.settings_community_link_title
               model_source link_source)
          ~padding:0
          ~accessibility_identifier:
            (View_base.settings_community_link_identifier link)
          ~on_press:(fun _ ->
            ignore
              (send
                 (Model.OpenExternalURL
                    (Signal.sample link_source
                       : Model.settings_community_link).url)))
          [];
        if_
          ~test:
            (Signal.map2
               View_base.settings_community_link_needs_separator_
               model_source link_source)
          (separator []);
      ]

let runtime_log_row record_source : t =
  column ~gap:3
    [
      row ~gap:6
        [
          if_
            ~test:(Signal.map View_base.runtime_log_error_ record_source)
            (text
               ~value:
                 (reactive View_base.runtime_log_level record_source)
               ~style_class:"caption semibold" ~foreground:"red" []);
          if_
            ~test:
              (Signal.map
                 (fun (record : Model.runtime_log_record) ->
                   not (View_base.runtime_log_error_ record))
                 record_source)
            (text
               ~value:
                 (reactive View_base.runtime_log_level record_source)
               ~style_class:"caption semibold" ~foreground:"secondary" []);
          text
            ~value:
              (reactive View_base.runtime_log_timestamp record_source)
            ~style_class:"caption" ~foreground:"secondary" [];
        ];
      text
        ~value:
          (reactive View_base.runtime_log_message record_source)
        ~style_class:"caption" [];
      separator [];
    ]

let runtime_log_toolbar (context : Lui_ui.ui_context) model_source send : t
    =
  let log_button text_of_model label identifier action : toolbar_el =
      Lui_elements.toolbar_button ~label ~text:(reactive text_of_model model_source) ~variant:`secondary
         ~accessibility_identifier:identifier
         ~on_press:(press send action)
         []
  in
  if Lui_ui.host context = KotlinHost then
    column ~gap:8 ~cross:`stretch
      [
        toolbar ~orientation:`horizontal ~toolbar_gap:8
          ~label:(View_base.tr (Signal.sample model_source) "Log filters")
          ~accessibility_identifier:"toolbar.log-filters.primary"
          [
            log_button
              View_base.runtime_log_errors_label
              "Toggle error filtering" "button.log-errors"
              Model.ToggleRuntimeLogErrors;
            log_button
              View_base.runtime_log_order_label
              "Toggle log ordering" "button.log-order"
              Model.ToggleRuntimeLogOrder;
          ];
        toolbar ~orientation:`horizontal ~toolbar_gap:8
          ~label:(View_base.tr (Signal.sample model_source) "Log filters")
          ~accessibility_identifier:"toolbar.log-filters.secondary"
          [
            log_button
              View_base.runtime_log_source_label
              "Toggle log source" "button.log-source"
              Model.ToggleRuntimeLogSource;
          ];
      ]
  else
    toolbar ~orientation:`horizontal ~style_class:"scroll" ~toolbar_gap:8
      ~label:(View_base.tr (Signal.sample model_source) "Log filters")
      [
        log_button
          View_base.runtime_log_errors_label
          "Toggle error filtering" "button.log-errors"
          Model.ToggleRuntimeLogErrors;
        log_button
          View_base.runtime_log_order_label
          "Toggle log ordering" "button.log-order"
          Model.ToggleRuntimeLogOrder;
        log_button
          View_base.runtime_log_source_label
          "Toggle log source" "button.log-source"
          Model.ToggleRuntimeLogSource;
      ]

let runtime_last_error model_source : t =
  keyed ~source:(Signal.map (fun (model : Model.logseq_model) ->
      Option.to_list model.runtime_log_last_error) model_source)
    ~key:View_base.runtime_log_record_identifier ~cmp:compare
    ~mount:(fun record ->
      column ~gap:6 ~accessibility_identifier:"log.last-error"
        [ heading ~level:`h5 ~value:(View_base.tr (Signal.sample model_source) "Last error") [];
          text ~style_class:"caption" ~foreground:"muted-foreground"
            ~value:(reactive (fun (value : Model.runtime_log_record) ->
              value.timestamp ^ " · " ^ String.uppercase_ascii value.source) record) [];
          text ~style_class:"caption" ~accessibility_identifier:"log.last-error.message"
            ~value:(reactive (Signal.map View_base.runtime_log_message record)) [];
          separator [] ])

let runtime_log_screen (context : Lui_ui.ui_context) model_source send : t =
  column ~gap:12 ~padding:16 ~grow:1.0
    ~accessibility_identifier:"screen.runtime-log" ~background:"background"
    [
      runtime_log_toolbar context model_source send;
      scroll ~grow:1.0
        [
          column ~gap:10
            [
              runtime_last_error model_source;
              if_
                ~test:(Signal.map View_base.runtime_log_empty_
                         model_source)
                (text ~foreground:"secondary" ~value:(View_base.tr (Signal.sample model_source) "No log entries") []);
              keyed
                ~source:(Signal.map View_base.runtime_log_records
                           model_source)
                ~key:View_base.runtime_log_record_identifier
                ~cmp:compare ~mount:runtime_log_row;
            ];
        ];
    ]

let settings_toggle_spell_check send enabled =
  ignore (send (Model.ToggleSpellCheck enabled))

let settings_toggle_auto_correction send enabled =
  ignore (send (Model.ToggleAutoCorrection enabled))

let settings_task_reminders_control context model_source send =
  let checked_signal = Signal.map (fun (current : Model.logseq_model) ->
    current.automatic_task_reminders) model_source in
  let accessibility_identifier = "switch.settings.automatic-task-reminders" in
  let on_toggle enabled = ignore (send (Model.ToggleAutomaticTaskReminders enabled)) in
  let label = View_base.tr (Signal.sample model_source) "Automatic task reminders" in
  let control = if Lui_ui.host context = KotlinHost then
    switch_ ~min_height:56 ~checked_signal ~accessibility_identifier ~on_toggle ~text:label []
  else with_native_control_tint "switch" (toggle ~checked_signal ~accessibility_identifier ~on_toggle ~text:label []) in
  let blocked = Signal.map (fun (model : Model.logseq_model) -> model.automatic_task_reminders && model.task_notifications_blocked) model_source in
  let tr = View_base.tr (Signal.sample model_source) in
  column ~cross:`stretch [
    control;
    if_ ~test:blocked (column ~padding_horizontal:16 ~gap:4 ~cross:`start [
      text ~value:(tr "System notifications are blocked") ~style_class:"footnote" ~foreground:"muted-foreground" [];
      button ~text:(tr "Open system settings") ~variant:`ghost
        ~on_press:(press send (Model.OpenExternalURL "app-settings:")) [];
    ]);
  ]

let android_settings_group ?gap ?padding ?padding_horizontal ?style_class ?accessibility_identifier children =
  column ?gap ?padding ?padding_horizontal ?style_class ?accessibility_identifier
    ~cross:`stretch ~background:"settings-group" ~border_color:"border" ~border_width:1 ~corner_radius:24 children

let settings_general_card (context : Lui_ui.ui_context) model_source send :
    t =
  if Lui_ui.host context = KotlinHost then
    android_settings_group ~gap:0 ~accessibility_identifier:"layout.settings.general-card"
      [
        settings_appearance_control context model_source send;
        settings_dark_theme_control context model_source send;
        settings_language_control context model_source send;
        list_item ~padding_horizontal:16 ~padding_vertical:12
          ~accessibility_identifier:"button.settings.editor-appearance"
          ~on_press:(press send (Model.OpenExternalURL "logseq://settings/editor"))
          [
            row ~grow:1.0 ~cross:`center ~main:`space_between
              [
                text ~value:(View_base.tr (Signal.sample model_source) "Text and cursor") [];
                icon ~name:(`app "chevron-right") ~width:24 ~height:24 ~foreground:"muted-foreground" [];
              ];
          ];
      ]
  else
    column ~gap:12 ~padding:16 ~background:"surface" ~corner_radius:14
      ~accessibility_identifier:"layout.settings.general-card"
      [
        row ~cross:`center
          [
            text ~value:(View_base.tr (Signal.sample model_source) "Theme") [];
            spacer [];
            settings_appearance_control context model_source send;
          ];
        separator [];
        row ~cross:`center
          [
            text ~value:(View_base.tr (Signal.sample model_source) "Dark theme") [];
            spacer [];
            settings_dark_theme_control context model_source send;
          ];
        separator [];
        row ~cross:`center
          [
            text ~value:(View_base.tr (Signal.sample model_source) "Language") [];
            spacer [];
            settings_language_control context model_source send;
          ];
      ]

let settings_editor_card model_source (context : Lui_ui.ui_context) spell_check_source
    auto_correction_source send : t =
  if Lui_ui.host context = KotlinHost then
    android_settings_group ~gap:0 ~padding_horizontal:16
      [
        switch_ ~min_height:56 ~checked_signal:spell_check_source
          ~accessibility_identifier:"switch.settings.spell-check"
          ~on_toggle:(settings_toggle_spell_check send)
          ~text:(View_base.tr (Signal.sample model_source) "Spell check") [];
        switch_ ~min_height:56 ~checked_signal:auto_correction_source
          ~accessibility_identifier:"switch.settings.auto-correction"
          ~on_toggle:(settings_toggle_auto_correction send)
          ~text:(View_base.tr (Signal.sample model_source) "Auto-correction") [];
      ]
  else
    column ~gap:12 ~padding:16 ~background:"surface" ~corner_radius:14
      [
        toggle ~checked_signal:spell_check_source
          ~on_toggle:(settings_toggle_spell_check send)
          ~text:(View_base.tr (Signal.sample model_source) "Spell check") [];
        separator [];
        toggle ~checked_signal:auto_correction_source
          ~on_toggle:(settings_toggle_auto_correction send)
          ~text:(View_base.tr (Signal.sample model_source) "Auto-correction") [];
      ]

let settings_push_controls context model_source send =
  let current = Signal.sample model_source in
  let disabled_signal = Signal.map Model.saving_push_preferences model_source in
  let setting id label value update =
    let checked_signal = Signal.map (fun model -> value model.Model.push_preferences) model_source in
    let on_toggle enabled =
      let current = (Signal.sample model_source).Model.push_preferences in
      ignore (send (Model.SetPushPreference (update current enabled))) in
    let accessibility_identifier = "switch.settings.push." ^ id in
    let text = View_base.tr current label in
    if Lui_ui.host context = KotlinHost then
      switch_ ~min_height:56 ~checked_signal ~disabled_signal ~accessibility_identifier
        ~on_toggle ~text []
    else
      with_native_control_tint "switch" (toggle ~checked_signal ~disabled_signal ~accessibility_identifier
        ~on_toggle ~text []) in
  [
    setting "enabled" "Enable system notifications" (fun p -> p.Model.enabled) (fun p enabled -> {p with Model.enabled});
    setting "comments" "Comments" (fun p -> p.Model.comments) (fun p comments -> {p with Model.comments});
    setting "reactions" "Reactions" (fun p -> p.Model.reactions) (fun p reactions -> {p with Model.reactions});
    if_ ~test:(Signal.map (fun model -> model.Model.push_error <> None) model_source)
      (text ~value:(reactive (Signal.map (fun model ->
        Option.fold ~none:"" ~some:(View_base.tr current) model.Model.push_error) model_source))
        ~foreground:"error-foreground" ~style_class:"caption" []);
  ]

let settings_export_row model_source (context : Lui_ui.ui_context) send : t =
  if Lui_ui.host context = KotlinHost then
    list_item ~icon:(`app "download") ~padding:0
      ~accessibility_identifier:"button.export-graph-database"
      ~on_press:(press send Model.ExportGraphDatabase)
      ~text:(View_base.tr (Signal.sample model_source) "Export Graph SQLite DB") []
  else
    list_item ~padding:0
      ~accessibility_identifier:"button.export-graph-database"
      ~on_press:(press send Model.ExportGraphDatabase)
      ~text:(View_base.tr (Signal.sample model_source) "Export Graph SQLite DB") []

let settings_graph_files_row context model_source send : t =
  if Lui_ui.host context = KotlinHost then
    list_item ~icon:(`app "download") ~padding:0
      ~accessibility_identifier:"button.settings.graph-files"
      ~on_press:(press send Model.PresentGraphFiles)
      ~text:(View_base.tr (Signal.sample model_source) "Backups and history") []
  else column []

let settings_runtime_log_row model_source (context : Lui_ui.ui_context) send : t =
  if Lui_ui.host context = KotlinHost then
    list_item ~icon:(`app "terminal") ~padding:0
      ~accessibility_identifier:"button.runtime-log"
      ~on_press:(press send Model.OpenRuntimeLog)
      ~text:(View_base.tr (Signal.sample model_source) "Check log") []
  else
    list_item ~padding:0 ~accessibility_identifier:"button.runtime-log"
      ~on_press:(press send Model.OpenRuntimeLog)
      ~text:(View_base.tr (Signal.sample model_source) "Check log") []

let settings_sign_out_row model_source (context : Lui_ui.ui_context) send : t =
  let label = View_base.tr (Signal.sample model_source) "Sign Out" in
  let id = "button.sign-out" in
  let on_press = press send Model.RequestSignOut in
  if Lui_ui.host context = KotlinHost then
    list_item ~padding:0 ~accessibility_identifier:id ~on_press
      [icon ~name:(`app "sign-out") ~width:24 ~height:24 ~foreground:"error-foreground" [];
       text ~value:label ~foreground:"error-foreground" []]
  else
    list_item ~foreground:"red" ~accessibility_identifier:id ~on_press ~text:label []

let sign_in_label ?(centered = false) model_source : t =
  custom (fun context parent ->
    let signing_in = Signal.map (fun current ->
      View_base.authentication_signing_in_ current
      && (Lui_ui.host context <> KotlinHost || not current.Model.authentication_form.opened)) model_source in
    mount context ?parent (row ~main:(if centered then `center else `start) ~gap:8 ~cross:`center [
      if_ ~test:signing_in
        (spinner ~width:16 ~height:16 ~accessibility_identifier:"sign-in.loading" []);
      text ~value:(reactive (fun busy -> if busy then "Signing in…" else "Sign in") signing_in) [];
    ]))

let settings_account_row model_source send : t =
  let signed_out = Signal.map View_base.authentication_required_ model_source in
  column ~gap:8 [
    if_ ~test:signed_out
      (list_item ~accessibility_identifier:"button.sign-in"
         ~disabled_signal:(Signal.map View_base.authentication_signing_in_ model_source)
         ~on_press:(press send Model.SignIn) [sign_in_label model_source]);
    if_ ~test:(Signal.map not signed_out)
      (list_item ~padding:0 ~accessibility_identifier:"button.settings.account-profile"
        ~on_press:(press send Model.OpenAccountProfile)
        ~text:(View_base.tr (Signal.sample model_source) "Edit Profile") []);
  ]

let sign_out_dialog model_source send : t =
  dialog ~text:(View_base.tr (Signal.sample model_source) "Sign out?") ~style_class:"alert"
    ~accessibility_identifier:"dialog.sign-out"
    ~on_dismiss:(press send Model.CancelSignOut)
    [
      text
        ~value:
          "Sync will pause. Downloaded graphs remain available on this device."
        [];
      button ~style_class:"cancellation-action"
        ~accessibility_identifier:"button.sign-out.cancel"
        ~on_press:(press send Model.CancelSignOut)
        ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
      button ~variant:`destructive
        ~accessibility_identifier:"button.sign-out.confirm"
        ~on_press:(press send Model.SignOut)
        ~text:(View_base.tr (Signal.sample model_source) "Sign Out") [];
    ]

let settings_kotlin_sections (context : Lui_ui.ui_context) model_source
    send : t * t =
  let cloud_enabled =
    Signal.map (fun current -> not (View_base.local_only_mode_ current)) model_source
  in
  let primary =
    column ~gap:20 ~cross:`stretch
      [
        if_ ~test:cloud_enabled
          (column ~gap:8 ~cross:`stretch
             [
               text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
                 ~accessibility_identifier:"label.settings.account"
                 ~value:(View_base.tr (Signal.sample model_source) "Account") [];
               android_settings_group ~padding_horizontal:16
                 [settings_account_row model_source send];
             ]);
        column ~gap:8 ~cross:`stretch
          [
            text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
              ~accessibility_identifier:"label.settings.general"
              ~value:(View_base.tr (Signal.sample model_source) "General") [];
            settings_general_card context model_source send;
          ];
        column ~gap:8 ~cross:`stretch
          [
            text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
              ~accessibility_identifier:"label.settings.editor"
              ~value:(View_base.tr (Signal.sample model_source) "Editor") [];
            settings_editor_card model_source context
              (Signal.map View_base.settings_spell_check model_source)
              (Signal.map View_base.settings_auto_correction model_source)
              send;
          ];
      ]
  in
  let secondary =
    column ~gap:20 ~cross:`stretch
      [
        column ~gap:8 ~cross:`stretch
          [
            text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
              ~accessibility_identifier:"label.settings.push"
              ~value:(View_base.tr (Signal.sample model_source) "System notifications") [];
            android_settings_group ~padding_horizontal:16
              [
                settings_task_reminders_control context model_source send;
                if_ ~test:cloud_enabled
                  (column ~gap:0 ~cross:`stretch
                     (settings_push_controls context model_source send));
              ];
          ];
        if_ ~test:cloud_enabled
          (column ~gap:8 ~cross:`stretch
             [
               text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
                 ~accessibility_identifier:"label.settings.sync-server"
                 ~value:(View_base.tr (Signal.sample model_source) "Sync server") [];
               android_settings_group ~gap:8 ~padding:16 ~style_class:"form"
                 [
                   text_field
                     ~text_signal:
                       (Signal.map View_base.settings_base_url model_source)
                     ~placeholder:(View_base.tr (Signal.sample model_source) "Server URL") ~label:(View_base.tr (Signal.sample model_source) "Server URL")
                     ~accessibility_identifier:"field.base-url"
                     ~on_input:
                       (on_input send (fun text -> Model.ChangeBaseURL text))
                     [];
                   if_
                     ~test:
                       (Signal.map View_base.settings_base_url_invalid_
                          model_source)
                     (text ~foreground:"error-foreground"
                        ~value:(View_base.tr (Signal.sample model_source) "Enter a valid HTTP or HTTPS URL.") []);
                 ];
             ]);
        android_settings_group ~padding:16
          [ settings_graph_files_row context model_source send ];
        if_
          ~test:(Signal.map View_base.selected_graph_local_ model_source)
          (column ~gap:8 ~cross:`stretch
             [
               text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
                 ~accessibility_identifier:"label.settings.advanced"
                 ~value:(View_base.tr (Signal.sample model_source) "Advanced") [];
               android_settings_group ~padding:16
                 [ settings_export_row model_source context send ];
             ]);
        column ~gap:8 ~cross:`stretch
          [
            text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
              ~accessibility_identifier:"label.settings.about"
              ~value:(View_base.tr (Signal.sample model_source) "About") [];
            android_settings_group ~gap:12 ~padding:16
              [
                row
                  [
                    text ~value:(View_base.tr (Signal.sample model_source) "Version") [];
                    spacer [];
                    text
                      ~value:
                        (reactive (Signal.map View_base.settings_version model_source))
                      ~foreground:"secondary" [];
                  ];
                row
                  [
                    text ~value:(View_base.tr (Signal.sample model_source) "Revision") [];
                    spacer [];
                    text
                      ~value:
                        (reactive (Signal.map View_base.settings_revision model_source))
                      ~foreground:"secondary" [];
                  ];
                settings_runtime_log_row model_source context send;
              ];
          ];
        if_ ~test:cloud_enabled
          (column ~gap:8 ~cross:`stretch
             [
               text ~style_class:"subheadline semibold" ~padding_horizontal:16 ~foreground:"primary"
                 ~accessibility_identifier:"label.settings.community"
                 ~value:(View_base.tr (Signal.sample model_source) "Community") [];
               android_settings_group ~gap:12 ~padding:16
                 [
                   keyed
                     ~source:
                       (Signal.map View_base.model_community_links
                          model_source)
                     ~key:View_base.settings_community_link_identifier
                     ~cmp:compare
                     ~mount:(fun link_source ->
                       settings_community_link_row context model_source
                         link_source send);
                 ];
             ]);
        if_ ~test:cloud_enabled
          (android_settings_group ~padding:16
             [
               list_item ~icon:(`app "open-external") ~padding:0
                 ~accessibility_identifier:"link.settings.account-deletion"
                 ~on_press:(press send (Model.OpenExternalURL "https://logseq.com/account-deletion"))
                 ~text:(View_base.tr (Signal.sample model_source) "Request account deletion") [];
               list_item ~icon:(`app "open-external") ~padding:0
                 ~accessibility_identifier:"link.settings.privacy-policy"
                 ~on_press:(press send (Model.OpenExternalURL "https://logseq.com/privacy-policy"))
                 ~text:(View_base.tr (Signal.sample model_source) "Privacy Policy") [];
             ]);
        if_ ~test:(Signal.map (fun current -> not (View_base.authentication_required_ current || View_base.local_only_mode_ current)) model_source)
          (android_settings_group ~padding_horizontal:16 [settings_sign_out_row model_source context send]);
      ]
  in
  (primary, secondary)

let settings_kotlin_screen (context : Lui_ui.ui_context) model_source
    send : t =
  let primary, secondary = settings_kotlin_sections context model_source send in
  column ~gap:20 ~padding_horizontal:8 ~padding_vertical:16 ~cross:`stretch
    ~accessibility_identifier:"screen.settings"
    [ primary; secondary ]

(* Native grouped-settings form: a `form`-styled content column whose
   children are `heading` section delimiters and row nodes — the Apple
   backend renders it as a grouped Form (white section cards, system
   separators, Logseq accent toggles). *)
let settings_form_screen (context : Lui_ui.ui_context) model_source send
    : t =
  let can_sign_out = Signal.map (fun current -> not (View_base.authentication_required_ current || View_base.local_only_mode_ current)) model_source in
  let version_row label value_signal identifier : t =
    row ~cross:`center ~accessibility_identifier:identifier
      [
        text ~value:(View_base.tr (Signal.sample model_source) label) [];
        spacer [];
        text ~value:(reactive value_signal) ~foreground:"secondary" [];
      ]
  in
  column ~style_class:"form"
    ~accessibility_identifier:"screen.settings"
    ([
      heading ~value:(View_base.tr (Signal.sample model_source) "Account") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.account" [];
      settings_account_row model_source send;
      heading ~value:(View_base.tr (Signal.sample model_source) "General") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.general" [];
      settings_appearance_control context model_source send;
      settings_dark_theme_control context model_source send;
      settings_language_control context model_source send;
    ] @ background_refresh_settings_rows context model_source @ [
      heading ~value:(View_base.tr (Signal.sample model_source) "Editor") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.editor" [];
      with_native_control_tint "switch" (toggle
        ~checked_signal:
          (Signal.map View_base.settings_spell_check model_source)
        ~accessibility_identifier:"switch.settings.spell-check"
        ~on_toggle:(settings_toggle_spell_check send)
        ~text:(View_base.tr (Signal.sample model_source) "Spell check") []);
      with_native_control_tint "switch" (toggle
        ~checked_signal:
          (Signal.map View_base.settings_auto_correction model_source)
        ~accessibility_identifier:"switch.settings.auto-correction"
        ~on_toggle:(settings_toggle_auto_correction send)
        ~text:(View_base.tr (Signal.sample model_source) "Auto-correction") []);
      heading ~value:(View_base.tr (Signal.sample model_source) "System notifications") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.push" [];
      settings_task_reminders_control context model_source send;
      if_ ~test:(Signal.map (fun (current : Model.logseq_model) -> current.selected_graph_id <> None) model_source)
        (list_item ~accessibility_identifier:"button.settings.apple-reminders"
          ~on_press:(press send (Model.OpenAppleReminders None))
          ~text:(View_base.tr (Signal.sample model_source) "Apple Reminders") []);
    ] @ settings_push_controls context model_source send @ [
      heading ~value:(View_base.tr (Signal.sample model_source) "Sync server") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.sync-server" [];
      text_field
        ~text_signal:(Signal.map View_base.settings_base_url model_source)
        ~placeholder:(View_base.tr (Signal.sample model_source) "Server URL") ~label:(View_base.tr (Signal.sample model_source) "Server URL")
        ~accessibility_identifier:"field.base-url"
        ~on_input:(on_input send (fun text -> Model.ChangeBaseURL text))
        [];
      if_
        ~test:
          (Signal.map View_base.settings_base_url_invalid_ model_source)
        (text ~foreground:"error-foreground"
           ~value:(View_base.tr (Signal.sample model_source) "Enter a valid HTTP or HTTPS URL.") []);
      if_
        ~test:(Signal.map View_base.selected_graph_local_ model_source)
        (heading ~value:(View_base.tr (Signal.sample model_source) "Advanced") ~foreground:"muted-foreground"
           ~accessibility_identifier:"label.settings.advanced" []);
      if_
        ~test:(Signal.map View_base.selected_graph_local_ model_source)
        (list_item ~padding:0
           ~accessibility_identifier:"button.export-graph-database"
           ~on_press:(press send Model.ExportGraphDatabase)
           ~text:(View_base.tr (Signal.sample model_source) "Export Graph SQLite DB") []);
      heading ~value:(View_base.tr (Signal.sample model_source) "About") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.about" [];
      version_row "Version"
        (Signal.map View_base.settings_version model_source)
        "row.settings.version";
      version_row "Revision"
        (Signal.map View_base.settings_revision model_source)
        "row.settings.revision";
      list_item ~accessibility_identifier:"button.runtime-log"
        ~on_press:(press send Model.OpenRuntimeLog)
        ~text:(View_base.tr (Signal.sample model_source) "Check log") [];
      heading ~value:(View_base.tr (Signal.sample model_source) "Community") ~foreground:"muted-foreground"
        ~accessibility_identifier:"label.settings.community" [];
      keyed
        ~source:(Signal.map View_base.model_community_links model_source)
        ~key:View_base.settings_community_link_identifier
        ~cmp:compare
        ~mount:(fun link_source ->
          list_item
            ~text_signal:
              (Signal.map2 View_base.settings_community_link_title
                 model_source link_source)
            ~accessibility_identifier:
              (View_base.settings_community_link_identifier
                 (Signal.sample link_source))
            ~on_press:(fun _ ->
              ignore
                (send
                   (Model.OpenExternalURL
                      (Signal.sample link_source
                         : Model.settings_community_link)
                        .url)))
            []);
      if_ ~test:can_sign_out (heading ~value:"" []);
      if_ ~test:can_sign_out (settings_sign_out_row model_source context send);
    ])

let settings_screen (context : Lui_ui.ui_context) model_source send : t =
  if Lui_ui.host context = KotlinHost then
    settings_kotlin_screen context model_source send
  else settings_form_screen context model_source send

let runtime_log_actions model_source (context : Lui_ui.ui_context) send : t =
  if Lui_ui.host context = KotlinHost then
    row ~gap:12 ~padding_horizontal:16 ~padding_vertical:12
      ~background:"background"
      ~accessibility_identifier:"toolbar.settings.actions"
      [
        button ~variant:`secondary ~grow:1.0
          ~accessibility_identifier:"button.log-refresh"
          ~on_press:(press send Model.RefreshRuntimeLog)
          ~text:(View_base.tr (Signal.sample model_source) "Refresh") [];
        button ~variant:`primary ~grow:1.0
          ~accessibility_identifier:"button.log-share"
          ~on_press:(press send Model.ShareRuntimeLog)
          ~text:(View_base.tr (Signal.sample model_source) "Share") [];
      ]
  else
    toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Log actions")
      ~style_class:"navigation-actions"
      ~accessibility_identifier:"toolbar.settings.actions"
      [
        Lui_elements.toolbar_button ~style_class:"cancellation-action" ~foreground:"foreground"
          ~accessibility_identifier:"button.log-refresh"
          ~on_press:(press send Model.RefreshRuntimeLog)
          ~text:(View_base.tr (Signal.sample model_source) "Refresh") [];
        Lui_elements.toolbar_button ~style_class:"confirmation-action" ~foreground:"foreground"
          ~accessibility_identifier:"button.log-share"
          ~on_press:(press send Model.ShareRuntimeLog)
          ~text:(View_base.tr (Signal.sample model_source) "Share") [];
      ]

let android_native_settings_host ~model_source ~title_key ~layout_tag ?body_tag
    ?height ?style_class ~scroll_body ~on_dismiss mount_sheet : t =
  custom (fun context parent ->
    let node = Lui_ui.extension context "native-settings-host" in
    attach context parent node;
    Lui_ui.extension_property_signal context node "title"
      (Signal.map (fun current -> StringValue (View_base.tr current title_key)) model_source);
    Lui_ui.extension_property context node "layout-tag" (StringValue layout_tag);
    Option.iter (fun tag ->
      Lui_ui.extension_property context node "body-tag" (StringValue tag)) body_tag;
    Lui_ui.extension_property context node "scroll-body" (BoolValue scroll_body);
    Lui_ui.on_event context node (function
      | ExtensionEvent (_, _, "dismiss", _) -> on_dismiss ()
      | _ -> ());
    let capture key elem = custom (fun context parent ->
      let id = mount context ?parent elem in
      Lui_ui.extension_property context node key (IntValue id);
      id) in
    let sheet_node =
      View_base.sheet ~model_source
        ~title:(View_base.tr (Signal.sample model_source) title_key)
        ?height ?style_class ~accessibility_identifier:"sheet.settings"
        ~on_dismiss
        [ mount_sheet capture ]
    in
    ignore (mount context ~parent:node sheet_node);
    node)

let runtime_log_sheet (context : Lui_ui.ui_context) model_source send : t =
  if Lui_ui.host context = KotlinHost then
    android_native_settings_host ~model_source ~title_key:"Log"
      ~layout_tag:"layout.runtime-log.sheet" ~style_class:"navigation-content"
      ~scroll_body:false ~on_dismiss:(press send Model.DismissRuntimeLog)
      (fun capture ->
        column ~grow:1.0 ~gap:12
          ~accessibility_identifier:"layout.runtime-log.sheet"
          [
            capture "primary-id" (runtime_log_screen context model_source send);
            capture "actions-id" (runtime_log_actions model_source context send);
          ])
  else
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Log") ~style_class:"navigation-content"
      ~accessibility_identifier:"sheet.settings.log"
      ~on_dismiss:(press send Model.DismissRuntimeLog)
      [
        runtime_log_screen context model_source send;
        runtime_log_actions model_source context send;
      ]

let android_settings_actions model_source send : t =
  let compact = Signal.map (fun model -> model.Model.viewport_width < 600) model_source in
  let buttons () = [
    button ~variant:`ghost ~accessibility_identifier:"button.connection.cancel"
      ~text_alignment:`start
      ~on_press:(press send Model.DismissSettings)
      ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
    button ~variant:`primary ~accessibility_identifier:"button.connection.apply"
      ~text_alignment:`start
      ~disabled_signal:(Signal.map View_base.settings_apply_disabled_ model_source)
      ~on_press:(press send Model.ApplySettings)
      ~text:(View_base.tr (Signal.sample model_source) "Apply") [];
  ] in
  stack ~padding_horizontal:24 ~padding_vertical:16 ~background:"background" [
      if_ ~test:compact
        (column ~gap:8 ~cross:`stretch ~background:"background"
          ~accessibility_identifier:"toolbar.settings.actions" (buttons ()));
      if_ ~test:(Signal.map not compact)
        (row ~gap:12 ~main:`end_ ~background:"background"
          ~accessibility_identifier:"toolbar.settings.actions"
          (spacer ~grow:1.0 [] :: buttons ()));
    ]

let settings_main_sheet (context : Lui_ui.ui_context) model_source send :
    t =
  if Lui_ui.host context = KotlinHost then
    let primary, secondary = settings_kotlin_sections context model_source send in
    android_native_settings_host ~model_source ~title_key:"Settings"
      ~layout_tag:"layout.settings.sheet" ~body_tag:"screen.settings"
      ~height:640 ~scroll_body:true ~on_dismiss:(press send Model.DismissSettings)
      (fun capture ->
        column ~grow:1.0 ~gap:12
          ~accessibility_identifier:"layout.settings.sheet"
          [
            scroll ~grow:1.0
              [
                column ~gap:20 ~padding_horizontal:8 ~padding_vertical:16 ~cross:`stretch
                  ~accessibility_identifier:"screen.settings"
                  [
                    capture "primary-id" primary;
                    capture "secondary-id" secondary;
                  ];
              ];
            capture "actions-id" (android_settings_actions model_source send);
          ])
  else
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Settings") ~style_class:"navigation-form navigation-inline-title"
      ~accessibility_identifier:"sheet.settings"
      ~on_dismiss:(press send Model.DismissSettings)
      [
        settings_screen context model_source send;
        if_
          ~test:(Signal.map View_base.runtime_log_visible_ model_source)
          (runtime_log_sheet context model_source send);
        toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Settings actions")
          ~style_class:"navigation-actions"
          ~accessibility_identifier:"toolbar.settings.actions"
          [
            Lui_elements.toolbar_button ~style_class:"cancellation-action" ~foreground:"foreground"
              ~accessibility_identifier:"button.connection.cancel"
              ~on_press:(press send Model.DismissSettings)
              ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
            Lui_elements.toolbar_button ~style_class:"confirmation-action" ~foreground:"foreground"
              ~accessibility_identifier:"button.connection.apply"
              ~disabled_signal:
                (Signal.map View_base.settings_apply_disabled_
                   model_source)
              ~on_press:(press send Model.ApplySettings)
              ~text:(View_base.tr (Signal.sample model_source) "Apply") [];
          ];
      ]

let settings_sheet (context : Lui_ui.ui_context) model_source send : t =
  if Lui_ui.host context = KotlinHost then
    custom (fun context parent ->
      let node = Lui_ui.platform_tweak context "settings-material-surface" in
      ignore (mount context ~parent:node (stack [
        if_ ~test:(Signal.map View_base.settings_main_visible_ model_source)
          (settings_main_sheet context model_source send);
        if_ ~test:(Signal.map View_base.runtime_log_visible_ model_source)
          (runtime_log_sheet context model_source send);
      ]));
      attach context parent node;
      node)
  else settings_main_sheet context model_source send

let confirm_node_delete_dialog model_source send : t =
  let label page block = Signal.map (fun (model : Model.logseq_model) ->
    View_base.tr model (match model.pending_node_deletion with
      | Some (Model.BlockToDelete _) -> block | _ -> page)) model_source in
  let title = label "Delete page?" "Delete block?" in
  let description = label "The page will be moved to Recycle." "The block and its children will be deleted." in
  dialog ~text_signal:title ~style_class:"alert"
    ~accessibility_identifier:"dialog.page-delete"
    ~on_dismiss:(press send Model.CancelDeleteActiveNode)
    [
      text ~value:(reactive description) [];
      button ~style_class:"cancellation-action"
        ~accessibility_identifier:"button.page-delete.cancel"
        ~on_press:(press send Model.CancelDeleteActiveNode)
        ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
      button ~variant:`destructive
        ~accessibility_identifier:"button.page-delete.confirm"
        ~on_press:(press send Model.ConfirmDeleteActiveNode)
        ~text:(View_base.tr (Signal.sample model_source) "Delete") [];
    ]

let page_delete_dialog model_source send : t =
  let warning = Signal.map (fun (model : Model.logseq_model) ->
    match model.pending_node_deletion with
    | Some (Model.PageDeletionWarning message) -> Some (View_base.tr model message)
    | _ -> None) model_source in
  stack [
    if_ ~test:(Signal.map Option.is_none warning)
      (confirm_node_delete_dialog model_source send);
    if_ ~test:(Signal.map Option.is_some warning)
      (dialog ~style_class:"alert"
         ~text:(View_base.tr (Signal.sample model_source) "Could not delete page")
         ~accessibility_identifier:"dialog.page-delete.warning"
         ~on_dismiss:(press send Model.CancelDeleteActiveNode)
         [
           text ~value:(reactive (Signal.map (Option.value ~default:"") warning)) [];
           button ~style_class:"cancellation-action"
             ~accessibility_identifier:"button.page-delete.warning.dismiss"
             ~on_press:(press send Model.CancelDeleteActiveNode)
             ~text:(View_base.tr (Signal.sample model_source) "OK") [];
         ]);
  ]

let sync_status_sheet (context : Lui_ui.ui_context) model_source send : t =
  let sync_now ?variant () =
    if_ ~test:(Signal.map (fun current -> not (View_base.sync_indicator_synced current)) model_source)
      (button ?variant ~accessibility_identifier:"button.sync-now"
         ~on_press:(press send Model.SyncNow)
         ~text:(View_base.tr (Signal.sample model_source) "Sync now") [])
  in
  let sync_row identifier label value_signal : t =
    list_item ~accessibility_identifier:identifier
      [
        row ~grow:1.0 ~cross:`center ~main:`space_between
          [
            text ~value:(View_base.tr (Signal.sample model_source) label) [];
            text ~value:(reactive value_signal) ~foreground:"secondary"
              ~text_alignment:`end_ [];
          ];
      ]
  in
  if Lui_ui.host context = KotlinHost then
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Sync status") ~height:480
      ~accessibility_identifier:"sheet.sync-status"
      ~on_dismiss:(press send Model.CloseSyncDetails)
      [
        column ~gap:0 ~cross:`stretch ~grow:1.0
          ~accessibility_identifier:"form.sync-status"
          [
            scroll ~grow:1.0
              [ column ~gap:12 ~cross:`stretch ~padding_horizontal:24 ~padding_vertical:16
                  [
                    sync_row "row.sync.status" "Status"
                      (Signal.map View_base.sync_label model_source);
                    sync_row "row.sync.graph" "Graph"
                      (Signal.map View_base.graph_label model_source);
                    sync_row "row.sync.connection" "Connection"
                      (Signal.map View_base.sync_connection_label model_source);
                    list_item ~accessibility_identifier:"row.sync.pending"
                      [
                        row ~grow:1.0 ~cross:`center ~main:`space_between
                          [
                            text ~value:(View_base.tr (Signal.sample model_source) "Local changes") [];
                            text
                              ~value:
                                (reactive (Signal.map View_base.sync_pending_label
                                   model_source))
                              ~foreground:"secondary" ~text_alignment:`end_
                              ~accessibility_identifier:"sync.pending" [];
                  ];
              ];
            list_item ~accessibility_identifier:"row.sync.cursor"
              [
                row ~grow:1.0 ~cross:`center ~main:`space_between
                  [
                    text ~value:(View_base.tr (Signal.sample model_source) "Remote tx") [];
                    text
                      ~value:
                        (reactive (Signal.map View_base.sync_cursor_label
                           model_source))
                      ~foreground:"secondary" ~text_alignment:`end_
                      ~accessibility_identifier:"sync.cursor" [];
                  ];
              ];
                    if_ ~test:(Signal.map View_base.sync_error_present_ model_source)
                      (box ~padding:12 ~background:"muted"
                        [text ~accessibility_identifier:"sync.error"
                           ~foreground:"destructive"
                           ~value:(reactive (Signal.map View_base.sync_error_message model_source)) []]);
                  ];
              ];
            row ~gap:12 ~main:`end_ ~padding_horizontal:24 ~padding_vertical:16
              ~background:"surface-container-low"
              ~accessibility_identifier:"toolbar.sync.actions"
              [
                spacer ~grow:1.0 [];
                button ~variant:`ghost
                  ~accessibility_identifier:"button.sync.done"
                  ~on_press:(press send Model.CloseSyncDetails)
                  ~text:(View_base.tr (Signal.sample model_source) "Done") [];
                sync_now ~variant:`primary ();
              ];
          ];
      ]
  else
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Sync status") ~style_class:"navigation-form navigation-inline-title" ~detents:"medium"
      ~accessibility_identifier:"sheet.sync-status"
      ~on_dismiss:(press send Model.CloseSyncDetails)
      [
        column ~style_class:"form"
          ~accessibility_identifier:"form.sync-status"
          [
            sync_row "row.sync.status" "Status"
              (Signal.map View_base.sync_label model_source);
          sync_row "row.sync.graph" "Graph"
            (Signal.map View_base.graph_label model_source);
          sync_row "row.sync.connection" "Connection"
            (Signal.map View_base.sync_connection_label model_source);
          list_item ~accessibility_identifier:"row.sync.pending"
            [
              row ~grow:1.0 ~cross:`center ~main:`space_between
                [
                  text ~value:(View_base.tr (Signal.sample model_source) "Local changes") [];
                  text
                    ~value:
                      (reactive (Signal.map View_base.sync_pending_label
                         model_source))
                    ~foreground:"secondary" ~text_alignment:`end_
                    ~accessibility_identifier:"sync.pending" [];
                ];
            ];
          list_item ~accessibility_identifier:"row.sync.cursor"
            [
              row ~grow:1.0 ~cross:`center ~main:`space_between
                [
                  text ~value:(View_base.tr (Signal.sample model_source) "Remote tx") [];
                  text
                    ~value:
                      (reactive (Signal.map View_base.sync_cursor_label model_source))
                    ~foreground:"secondary" ~text_alignment:`end_
                    ~accessibility_identifier:"sync.cursor" [];
                ];
            ];


          sync_now ();
        ];
      toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Sync status actions")
        ~style_class:"navigation-actions"
        ~accessibility_identifier:"toolbar.sync.actions"
        [
          Lui_elements.toolbar_button ~style_class:"confirmation-action" ~foreground:"foreground"
            ~accessibility_identifier:"button.sync.done"
            ~on_press:(press send Model.CloseSyncDetails)
            ~text:(View_base.tr (Signal.sample model_source) "Done") [];
        ];
    ]
