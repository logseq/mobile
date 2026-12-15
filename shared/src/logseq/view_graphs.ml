open Lui_protocol
open Lui_elements

let graph_row (_context : Lui_ui.ui_context) model_source graph_source
    _local send : t =
  let graph = (Signal.sample graph_source : Model.graph) in
  let graph_id = graph.id in
  list_item
    ~accessibility_identifier:(View_base.graph_identifier graph)
    ~padding_horizontal:12 ~padding_vertical:10 ~min_height:44
    ~disabled_signal:
      (Signal.map2 View_base.graph_row_disabled_ model_source
         graph_source)
    ~on_press:(fun _ ->
      ignore
        (send
           (Model.RequestOpenGraph
              graph.id)))
    [
      column ~gap:4 ~grow:1.0
        [
          text ~style_class:"semibold" ~white_space:`nowrap ~text_overflow:`ellipsis
            ~value:(reactive View_base.graph_title graph_source)
            [];
          if_
            ~test:(Signal.map View_base.graph_status_visible_ graph_source)
            (text
               ~value:
                 (reactive (Signal.map2 (fun model graph ->
                    View_base.tr model (View_base.graph_status_title graph))
                    model_source graph_source))
               ~style_class:"caption" ~foreground:"muted-foreground"
               ~accessibility_identifier:
                 (View_base.graph_status_identifier graph)
               []);
        ];
      context_menu
        ~accessibility_identifier:(View_base.graph_delete_identifier graph)
        [
          if_context_menu_item
            ~test:
              (Signal.map2 View_base.graph_row_local_ model_source
                 graph_source)
            (context_menu_item ~variant:`destructive ~icon:(`app "trash")
               ~disabled_signal:
                 (Signal.map2 View_base.graph_delete_active_ model_source
                    graph_source)
               ~text:(View_base.tr (Signal.sample model_source) "Delete local graph")
               ~on_press:(fun _ ->
                 ignore (send (Model.RequestDeleteGraph graph_id)))
               ());
        ];
    ]

let graph_list_row (context : Lui_ui.ui_context) model_source graph_source
    local send : t =
  let graph = (Signal.sample graph_source : Model.graph) in
  let graph_id = graph.id in
  View_base.with_string_prop_signal InlineIconName
    (Signal.map
       (fun (current_graph : Model.graph) ->
         if
           Lui_ui.host context <> KotlinHost
           && (not local) && current_graph.is_encrypted
         then "app:graph-locked"
         else View_base.graph_icon_name local current_graph)
       graph_source)
    (list_item
       ~min_height:(if Lui_ui.host context = KotlinHost then 56 else 44)
       ~style_class:"context-menu-only"
       ~accessibility_identifier:(View_base.graph_identifier graph)
       ~disabled_signal:
         (if local then
            Signal.map2 View_base.graph_delete_active_ model_source
              graph_source
          else
            Signal.map2 View_base.graph_row_disabled_ model_source
              graph_source)
       ~on_press:(fun _ ->
         ignore
           (send
              (Model.RequestOpenGraph
                 graph.id)))
       [
         column ~gap:4
           [
             text ~white_space:`nowrap ~text_overflow:`ellipsis
               ~value:
                 (reactive View_base.graph_title graph_source)
               [];
             if_ ~test:(reactive View_base.graph_delete_active_ model_source graph_source)
               (row ~gap:8 ~cross:`center
                 [ spinner ~accessibility_identifier:"graph-delete.loading" [];
                   text ~value:(View_base.tr (Signal.sample model_source) "Deleting graph…") ~style_class:"caption"
                     ~foreground:"muted-foreground" [] ]);
             if_
               ~test:
                 (Signal.map View_base.graph_not_ready_ graph_source)
               (text ~style_class:"caption" ~foreground:"muted-foreground"
                  ~accessibility_identifier:
                    (View_base.graph_status_identifier graph)
                  ~value:(View_base.tr (Signal.sample model_source) "Preparing") []);
             if_
               ~test:
                 (Signal.map
                    (fun (current_graph : Model.graph) ->
                      Lui_ui.host context = KotlinHost
                      && current_graph.is_encrypted)
                    graph_source)
               (text ~style_class:"caption"
                  ~foreground:"muted-foreground" ~value:(View_base.tr (Signal.sample model_source) "Encrypted") []);
           ];
         context_menu
           ~accessibility_identifier:
             (View_base.graph_delete_identifier graph)
           [
             if_context_menu_item
               ~test:
                 (Signal.map2 View_base.graph_row_local_ model_source
                    graph_source)
               (context_menu_item ~variant:`destructive
                  ~disabled_signal:
                    (Signal.map2 View_base.graph_delete_active_
                       model_source graph_source)
                  ~text:(View_base.tr (Signal.sample model_source) "Delete local graph")
                  ~on_press:(fun _ ->
                    ignore (send (Model.RequestDeleteGraph graph_id)))
                  ());
           ];
       ])

let graph_encryption_setup_fields model_source send =
  if_ ~test:(Signal.map (fun (current : Model.logseq_model) ->
    current.new_graph_encrypted && current.new_graph_password_required) model_source)
    (column ~gap:12 [
      text ~style_class:"footnote" ~foreground:"muted-foreground"
        ~value:(View_base.tr (Signal.sample model_source) "Choose an E2EE password for your encrypted graphs. Keep it safe; you will need it on other devices.") [];
      secure_field ~label:(View_base.tr (Signal.sample model_source) "E2EE password") ~placeholder:(View_base.tr (Signal.sample model_source) "E2EE password")
        ~text_signal:(Signal.map (fun (current : Model.logseq_model) -> current.new_graph_password) model_source)
        ~accessibility_identifier:"field.graph-create.password"
        ~on_input:(on_input send (fun value -> Model.ChangeNewGraphPassword value)) [];
      secure_field ~label:(View_base.tr (Signal.sample model_source) "Confirm E2EE password") ~placeholder:(View_base.tr (Signal.sample model_source) "Confirm E2EE password")
        ~text_signal:(Signal.map (fun (current : Model.logseq_model) -> current.new_graph_password_confirmation) model_source)
        ~accessibility_identifier:"field.graph-create.password-confirmation"
        ~on_input:(on_input send (fun value -> Model.ChangeNewGraphPasswordConfirmation value)) [];
    ])

let graph_creation_progress model_source : t =
  if_ ~test:(reactive Model.graph_create_active_ model_source)
    (row ~gap:8 ~cross:`center
      [ spinner ~accessibility_identifier:"graph-create.loading" [];
        text ~value:(View_base.tr (Signal.sample model_source) "Creating graph…") ~foreground:"muted-foreground" [] ])

let graph_create_sheet (context : Lui_ui.ui_context) model_source send : t =
  let cloud_enabled =
    Signal.map (fun current -> not (View_base.local_only_mode_ current)) model_source
  in
  let title_for current =
    View_base.tr current
      (if View_base.local_only_mode_ current then "Add graph" else "Add sync graph")
  in
  if Lui_ui.host context = KotlinHost then
    View_base.with_int_prop_signal HeightValue
      (Signal.map (fun (current : Model.logseq_model) ->
        if View_base.local_only_mode_ current then 320
        else if current.new_graph_encrypted && current.new_graph_password_required then 640
        else 480) model_source)
    (View_base.sheet ~model_source
      ~title:(title_for (Signal.sample model_source))
      ~title_signal:(Signal.map title_for model_source)
      ~height:480
      ~accessibility_identifier:"sheet.graph-create"
      ~on_dismiss:(press send Model.DismissCreateGraph)
      [
        column ~grow:1.0 ~gap:0 ~cross:`stretch
          ~accessibility_identifier:"layout.graph-create.sheet"
          [
            scroll ~grow:1.0 [
            column ~gap:20 ~padding:24 ~cross:`stretch ~style_class:"form"
              ~accessibility_identifier:"form.graph-create"
              [
                (* Unmount text inputs while creating: a focused field would
                   otherwise keep the IME open over the progress row. *)
                if_ ~test:(Signal.map (fun (current : Model.logseq_model) ->
                  not (Model.graph_create_active_ current)) model_source)
                  (text_field
                    ~text_signal:
                      (Signal.map View_base.model_new_graph_name
                         model_source)
                    ~placeholder:(View_base.tr (Signal.sample model_source) "Graph name") ~label:(View_base.tr (Signal.sample model_source) "Graph name")
                    ~accessibility_identifier:"field.graph-name"
                    ~on_input:
                      (on_input send (fun text ->
                           Model.ChangeNewGraphName text))
                    []);
                if_ ~test:(Signal.map (fun (current : Model.logseq_model) ->
                  not (View_base.local_only_mode_ current)
                  && not (Model.graph_create_active_ current)) model_source)
                  (graph_encryption_setup_fields model_source send);
                graph_creation_progress model_source;
                if_ ~test:cloud_enabled
                  (switch_
                     ~checked_signal:
                       (Signal.map View_base.model_new_graph_encrypted_
                          model_source)
                     ~label:(View_base.tr (Signal.sample model_source) "End-to-end encryption")
                     ~accessibility_identifier:"toggle.graph-encryption"
                     ~on_toggle:(fun enabled ->
                         ignore
                           (send (Model.ToggleNewGraphEncrypted enabled))
                       )
                     ~text:(View_base.tr (Signal.sample model_source) "End-to-end encryption") []);
                if_ ~test:cloud_enabled
                  (text ~style_class:"footnote" ~foreground:"muted-foreground"
                     ~value:
                       (View_base.tr (Signal.sample model_source)
                          "Encryption cannot be changed after the sync graph is created.")
                     []);

              ] ];
            row ~main:`end_ ~cross:`center ~padding_horizontal:24 ~padding_vertical:16
              [
                toolbar ~orientation:`horizontal ~toolbar_gap:12
                  ~label:(View_base.tr (Signal.sample model_source) "Graph creation actions")
                  ~accessibility_identifier:"toolbar.graph-create"
                  [
                    Lui_elements.toolbar_button ~variant:`ghost
                      ~accessibility_identifier:"button.graph-add.cancel"
                      ~disabled:(reactive Model.graph_create_active_ model_source)
                      ~on_press:(press send Model.DismissCreateGraph)
                      ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
                    Lui_elements.toolbar_button ~variant:`primary
                      ~accessibility_identifier:"button.graph-add.confirm"
                      ~disabled_signal:
                        (Signal.map View_base.graph_create_disabled_
                           model_source)
                      ~on_press:(press send Model.SubmitCreateGraph)
                      ~text:(View_base.tr (Signal.sample model_source) "Add") [];
                  ];
              ];
          ];
      ])
  else
    View_base.sheet ~model_source
      ~title:(title_for (Signal.sample model_source))
      ~title_signal:(Signal.map title_for model_source)
      ~style_class:"navigation-form"
      ~accessibility_identifier:"sheet.graph-create"
      ~on_dismiss:(press send Model.DismissCreateGraph)
      [
        column ~style_class:"form"
          ~accessibility_identifier:"form.graph-create"
          [
            text_field
              ~text_signal:
                (Signal.map View_base.model_new_graph_name model_source)
              ~placeholder:(View_base.tr (Signal.sample model_source) "Graph name") ~label:(View_base.tr (Signal.sample model_source) "Graph name")
              ~accessibility_identifier:"field.graph-name"
              ~on_input:
                (on_input send (fun text -> Model.ChangeNewGraphName text))
              [];
            if_ ~test:cloud_enabled (graph_encryption_setup_fields model_source send);
            if_ ~test:cloud_enabled
              (list_item ~padding:0
                 ~accessibility_identifier:"row.graph-encryption"
                 ~on_press:(fun _ ->
                   ignore
                     (send
                        (Model.ToggleNewGraphEncrypted
                           (not
                              (Signal.sample
                                 (Signal.map
                                    View_base.model_new_graph_encrypted_
                                    model_source))))))
                 [
                   toggle
                     ~checked_signal:
                       (Signal.map View_base.model_new_graph_encrypted_
                          model_source)
                     ~label:(View_base.tr (Signal.sample model_source) "End-to-end encryption")
                     ~accessibility_identifier:"toggle.graph-encryption"
                     ~on_toggle:(fun enabled ->
                         ignore
                           (send (Model.ToggleNewGraphEncrypted enabled))
                       )
                     ~text:(View_base.tr (Signal.sample model_source) "End-to-end encryption") [];
                 ]);
            if_ ~test:cloud_enabled
              (text ~style_class:"footnote" ~foreground:"muted-foreground"
                 ~value:
                   (View_base.tr (Signal.sample model_source)
                      "Encryption cannot be changed after the sync graph is created.")
                 []);

            graph_creation_progress model_source;
          ];
        toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Graph creation actions")
          ~style_class:"navigation-actions"
          ~accessibility_identifier:"toolbar.graph-create"
          [
            Lui_elements.toolbar_button ~style_class:"cancellation-action" ~foreground:"foreground"
              ~accessibility_identifier:"button.graph-add.cancel"
              ~disabled:(reactive Model.graph_create_active_ model_source)
              ~on_press:(press send Model.DismissCreateGraph)
              ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
            Lui_elements.toolbar_button ~style_class:"confirmation-action" ~foreground:"foreground"
              ~accessibility_identifier:"button.graph-add.confirm"
              ~disabled_signal:
                (Signal.map View_base.graph_create_disabled_ model_source)
              ~on_press:(press send Model.SubmitCreateGraph)
              ~text:(View_base.tr (Signal.sample model_source) "Add") [];
          ];
      ]

let graph_delete_dialog (context : Lui_ui.ui_context) model_source send : t =
  let model = Signal.sample model_source in
  let title = View_base.tr model "Delete local graph" in
  let message =
    text ~value:(reactive (Signal.map View_base.graph_deletion_message model_source))
      ~accessibility_identifier:"text.graph-delete-warning" [] in
  let detail ?foreground () =
    text ?foreground
      ~value:(reactive (Signal.map View_base.graph_deletion_detail model_source)) [] in
  if Lui_ui.platform context = IOS && Lui_ui.host context = SwiftUIHost then
    let confirmation = View_base.sheet ~model_source ~title ~detents:"medium,large"
      ~style_class:"navigation-content navigation-inline-title"
      ~accessibility_identifier:"dialog.graph-delete"
      ~on_dismiss:(press send Model.CancelDeleteGraph)
      [ scroll ~grow:1.0 ~padding:20 [column ~gap:8
          [message; detail ~foreground:"muted-foreground" ()]];
        toolbar ~label:title ~style_class:"navigation-actions"
          [ toolbar_button ~style_class:"cancellation-action" ~foreground:"foreground"
              ~accessibility_identifier:"button.graph-delete.cancel"
              ~on_press:(press send Model.CancelDeleteGraph)
              ~text:(View_base.tr model "Cancel") [];
            toolbar_button ~variant:`destructive ~style_class:"confirmation-action"
              ~foreground:"destructive" ~accessibility_identifier:"button.graph-delete.confirm"
              ~on_press:(press send Model.ConfirmDeleteGraph)
              ~text:(View_base.tr model "Delete local copy") [] ] ] in
    custom (fun context parent ->
      let ready = Signal.state context.Lui_ui.ui_scheduler false in
      let present () =
        let current = Signal.sample model_source in
        if (View_base.graphs_destination_ current || View_base.graph_picker_visible_ current)
           && not current.settings_open && not current.graph_loading
        then Signal.set ready true
        else ignore (send Model.CancelDeleteGraph) in
      mount context ?parent
        (stack [
          box ~width:0 ~height:0 ~style_class:"graph-delete-presentation-gate"
            ~accessibility_identifier:"graph-delete.presentation-gate" ~on_appear:present [];
          if_ ~test:(Signal.value ready) confirmation;
        ]))
  else
  let android = Lui_ui.host context = KotlinHost in
  let warning_icon =
    if android then
      [ icon ~name:(`app "warning") ~width:28 ~height:28
          ~foreground:"error-foreground"
          ~accessibility_identifier:"icon.graph-delete-warning" [] ]
    else []
  in
  (* Direct button children occupy the native alert's action slots.
     The explanation can scroll independently when space is tight. *)
  dialog ~text:title
    ?style_class:(if android then None else Some "alert")
    ~accessibility_identifier:"dialog.graph-delete"
    ~on_dismiss:(press send Model.CancelDeleteGraph)
    (warning_icon @
      [
        message;
        detail ?foreground:(if android then Some "muted-foreground" else None) ();
        button ?variant:(if android then Some `ghost else None) ~style_class:"cancellation-action"
          ~accessibility_identifier:"button.graph-delete.cancel"
          ~on_press:(press send Model.CancelDeleteGraph)
          ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
        button ~variant:`destructive
          ~accessibility_identifier:"button.graph-delete.confirm"
          ~on_press:(press send Model.ConfirmDeleteGraph)
          ~text:(View_base.tr (Signal.sample model_source) "Delete local copy") [];
      ])

let graph_picker_overflow_menu model_source send : t =
 custom (fun context parent ->
   let kotlin_host = Lui_ui.host context = KotlinHost in
   let entries =
     [ if_dropdown_menu_item
         ~test:(Signal.map (fun (current : Model.logseq_model) ->
           current.Model.authentication_state = "signedOut") model_source)
         (dropdown_menu_item ~text:(View_base.tr (Signal.sample model_source) "Sign in")
            ?icon:(if kotlin_host then Some (`app "sign-in") else None)
            ~on_press:(press send Model.SignIn)
            []);
       dropdown_menu_item ~text:(View_base.tr (Signal.sample model_source) "Settings")
         ?icon:(if kotlin_host then Some (`app "settings") else None)
         ~on_press:(press send Model.OpenSettings)
         []
     ]
   in
   if kotlin_host then
     mount context ?parent
       (menu ~icon:(`app "more-vert") ~label:(View_base.tr (Signal.sample model_source) "More")
         ~accessibility_identifier:"button.overflow-menu" entries)
   else
     mount context ?parent
       (stack ~width:44 ~height:44
         [ box ~width:24 ~height:24 ~corner_radius:12 ~border_width:2
             ~border_color:"foreground" [];
           menu ~icon:(`app "more-horiz") ~style_class:"capsule" ~label:(View_base.tr (Signal.sample model_source) "More")
             ~accessibility_identifier:"button.connection" entries ]))

let graph_password_sheet (context : Lui_ui.ui_context) model_source send
    : t =
  if Lui_ui.host context = KotlinHost then
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Unlock encrypted graphs") ~height:360
      ~accessibility_identifier:"sheet.graph-unlock"
      ~on_dismiss:(press send Model.CancelGraphUnlock)
      [
        column ~gap:0 ~cross:`stretch ~grow:1.0
          [
            scroll ~grow:1.0 [
              column ~gap:20 ~cross:`stretch ~padding:24 ~style_class:"form"
                ~accessibility_identifier:"form.graph-unlock"
                [
                  secure_field
                    ~text_signal:
                      (Signal.map View_base.model_graph_password model_source)
                    ~placeholder:(View_base.tr (Signal.sample model_source) "E2EE password") ~label:(View_base.tr (Signal.sample model_source) "E2EE password")
                    ~accessibility_identifier:"field.graph-password"
                    ~on_input:
                      (on_input send (fun text ->
                           Model.ChangeGraphPassword text))
                    [];
                  text ~style_class:"footnote" ~foreground:"muted-foreground"
                    ~value:(View_base.tr (Signal.sample model_source) "Enter your E2EE password to unlock this graph.") [];
                  if_ ~test:(Signal.map View_base.graph_unlock_error_present_ model_source)
                    (text ~style_class:"footnote" ~foreground:"error-foreground"
                      ~accessibility_identifier:"error.graph-unlock"
                      ~value:(reactive View_base.graph_unlock_error_message model_source) []);
                ];
            ];
            row ~main:`space_between ~cross:`center ~padding_horizontal:24 ~padding_vertical:16 [
              spacer ~grow:1.0 [];
              toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Graph unlock actions")
                ~accessibility_identifier:"toolbar.graph-unlock"
                [
                  Lui_elements.toolbar_button ~variant:`ghost
                    ~accessibility_identifier:"button.graph-unlock.cancel"
                    ~on_press:(press send Model.CancelGraphUnlock)
                    ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
                  Lui_elements.toolbar_button ~variant:`primary
                    ~accessibility_identifier:"button.graph-unlock"
                    ~disabled_signal:
                      (Signal.map View_base.graph_unlock_disabled_
                         model_source)
                    ~on_press:(press send Model.SubmitGraphPassword)
                    ~text:(View_base.tr (Signal.sample model_source) "Unlock") [];
                ];
            ];
          ];
      ]
  else
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Unlock encrypted graphs") ~style_class:"navigation-form"
      ~accessibility_identifier:"sheet.graph-unlock"
      ~on_dismiss:(press send Model.CancelGraphUnlock)
      [
      column ~style_class:"form"
        ~accessibility_identifier:"form.graph-unlock"
        [
          secure_field
            ~text_signal:
              (Signal.map View_base.model_graph_password model_source)
            ~placeholder:(View_base.tr (Signal.sample model_source) "E2EE password") ~label:(View_base.tr (Signal.sample model_source) "E2EE password")
            ~accessibility_identifier:"field.graph-password"
            ~on_input:
              (on_input send (fun text -> Model.ChangeGraphPassword text))
            [];
          text ~style_class:"footnote" ~foreground:"muted-foreground"
            ~value:(View_base.tr (Signal.sample model_source) "Enter your E2EE password to unlock this graph.") [];

        ];
      toolbar ~orientation:`horizontal ~label:(View_base.tr (Signal.sample model_source) "Graph unlock actions")
        ~style_class:"navigation-actions"
        ~accessibility_identifier:"toolbar.graph-unlock"
        [
          Lui_elements.toolbar_button ~style_class:"cancellation-action" ~foreground:"foreground"
            ~accessibility_identifier:"button.graph-unlock.cancel"
            ~on_press:(press send Model.CancelGraphUnlock)
            ~text:(View_base.tr (Signal.sample model_source) "Cancel") [];
          Lui_elements.toolbar_button ~style_class:"confirmation-action" ~foreground:"foreground"
            ~accessibility_identifier:"button.graph-unlock"
            ~disabled_signal:
              (Signal.map View_base.graph_unlock_disabled_ model_source)
            ~on_press:(press send Model.SubmitGraphPassword)
            ~text:(View_base.tr (Signal.sample model_source) "Unlock") [];
        ];
    ]

let graphs_screen (context : Lui_ui.ui_context) model_source send : t =
  if Lui_ui.host context = KotlinHost then
    list ~accessibility_identifier:"screen.graphs" ~gap:0
      [
        row ~gap:12 ~padding:16
          ~accessibility_identifier:"row.graphs.actions"
          [
            if_
              ~test:(Signal.map (fun current -> not (View_base.local_only_mode_ current)) model_source)
              (button ~icon:(`app "sync-status") ~variant:`secondary ~grow:1.0
                 ~accessibility_identifier:"button.graphs.refresh"
                 ~disabled_signal:
                   (Signal.map Model.graph_refresh_active_ model_source)
                 ~on_press:(press send Model.RefreshGraphs)
                 ~text:(View_base.tr (Signal.sample model_source) "Refresh") []);
            button ~icon:(`app "add") ~variant:`primary ~grow:1.0
              ~accessibility_identifier:"button.graph-add"
              ~on_press:(press send Model.OpenCreateGraph)
              ~text:(View_base.tr (Signal.sample model_source) "Add graph") [];
          ];

        if_
          ~test:(Signal.map Model.graph_refresh_active_ model_source)
          (box ~padding:16
             [ spinner ~accessibility_identifier:"graphs.loading" [] ]);
        box ~padding:16
          [ heading ~level:`h5 ~value:(View_base.tr (Signal.sample model_source) "Local graphs") [] ];
        if_
          ~test:(Signal.map View_base.local_graphs_empty_ model_source)
          (box ~padding:16
             [
               text ~foreground:"muted-foreground"
                 ~value:(View_base.tr (Signal.sample model_source) "No local graphs") [];
             ]);
        keyed
          ~source:(Signal.map View_base.local_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source true send);
        if_
          ~test:(Signal.map View_base.remote_graphs_present_ model_source)
          (box ~padding:16
             [ heading ~level:`h5 ~value:(View_base.tr (Signal.sample model_source) "Remote graphs") [] ]);
        keyed
          ~source:(Signal.map View_base.remote_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source false send);
        if_
          ~test:(Signal.map View_base.shared_graphs_present_ model_source)
          (box ~padding:16
             [ heading ~level:`h5 ~value:(View_base.tr (Signal.sample model_source) "Shared by others") [] ]);
        keyed
          ~source:(Signal.map View_base.shared_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source false send);
      ]
  else
    list ~accessibility_identifier:"screen.graphs" ~gap:4
      ([
        list_item ~icon:(`app "refresh") ~min_height:44
          ~accessibility_identifier:"button.graphs.refresh"
          ~disabled_signal:
            (Signal.map Model.graph_refresh_active_ model_source)
          ~on_press:(press send Model.RefreshGraphs)
          ~text:(View_base.tr (Signal.sample model_source) "Refresh") [];
        if_
          ~test:(Signal.map Model.graph_refresh_active_ model_source)
          (spinner ~accessibility_identifier:"graphs.loading" []);
      ] @ (if Lui_ui.platform context = IOS && Lui_ui.host context = SwiftUIHost then []
      else [list_item ~min_height:44 ~accessibility_identifier:"button.graph-add"
        ~on_press:(press send Model.OpenCreateGraph)
        ~text:(View_base.tr (Signal.sample model_source) "Add sync graph") []]) @ [

        heading ~level:`h5
          ~accessibility_identifier:"heading.graphs.local"
          ~value:(View_base.tr (Signal.sample model_source) "Local graphs") [];
        if_
          ~test:(Signal.map View_base.local_graphs_empty_ model_source)
          (text ~foreground:"secondary" ~value:(View_base.tr (Signal.sample model_source) "No local graphs") []);
        keyed
          ~source:(Signal.map View_base.local_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source true send);
        if_
          ~test:(Signal.map View_base.remote_graphs_present_ model_source)
          (heading ~level:`h5
             ~accessibility_identifier:"heading.graphs.remote"
             ~value:(View_base.tr (Signal.sample model_source) "Remote graphs") []);
        keyed
          ~source:(Signal.map View_base.remote_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source false send);
        if_
          ~test:(Signal.map View_base.shared_graphs_present_ model_source)
          (heading ~level:`h5
             ~accessibility_identifier:"heading.graphs.shared"
             ~value:(View_base.tr (Signal.sample model_source) "Shared by others") []);
        keyed
          ~source:(Signal.map View_base.shared_graphs model_source)
          ~key:View_base.graph_identifier ~cmp:compare
          ~mount:(fun graph_source ->
            graph_list_row context model_source graph_source false send);
      ] @ (if Lui_ui.platform context = IOS && Lui_ui.host context = SwiftUIHost then
        [if_ ~test:(Signal.map View_base.graph_selected_ model_source)
           (View_outliner.outliner_bottom_spacer model_source)]
      else []))

let kotlin_graph_picker_loading_state model_source () : t =
  column ~grow:1.0 ~main:`center ~cross:`center ~gap:12
    ~accessibility_identifier:"loading.graph-picker"
    [
      spinner ~accessibility_identifier:"graphs.loading" [];
      text ~foreground:"muted-foreground"
        ~value:"Loading sync graphs\xE2\x80\xA6" [];
    ]

let kotlin_graph_picker_empty_state model_source send : t =
  let current = Signal.sample model_source in
  let local_only = View_base.local_only_mode_ current in
  column ~grow:1.0 ~main:`center ~cross:`stretch
    [
      column ~cross:`center ~gap:16
        ~accessibility_identifier:"empty.graph-picker"
        [
          icon ~name:(`app (if local_only then "graph-local" else "graph-remote")) ~width:48 ~height:48
            ~foreground:"primary" [];
          heading ~level:`h3
            ~value:
              (View_base.tr current
                 (if local_only then "No graphs yet" else "No sync graphs yet")) [];
          text ~foreground:"muted-foreground" ~text_alignment:`center
            ~value:
              (if local_only then
                 "Create a graph to start capturing notes on this device."
               else
                 "Create a graph to start capturing and syncing notes on \
                  this device.")
            [];
          button ~icon:(`app "add") ~variant:`primary
            ~accessibility_identifier:"button.graph-add"
            ~on_press:(press send Model.OpenCreateGraph)
            ~text:
              (View_base.tr current
                 (if local_only then "Add graph" else "Add sync graph")) [];
          if_
            ~test:(Signal.map (fun current -> not (View_base.local_only_mode_ current)) model_source)
            (button ~icon:(`app "sync-status") ~variant:`ghost
               ~foreground:"foreground"
               ~accessibility_identifier:"button.graphs.refresh"
               ~on_press:(press send Model.RefreshGraphs)
               ~text:(View_base.tr current "Refresh") []);
        ];
    ]

let kotlin_graph_picker_catalog (context : Lui_ui.ui_context) model_source
    send : t =
  let current = Signal.sample model_source in
  let add_label =
    View_base.tr current
      (if View_base.local_only_mode_ current then "Add graph" else "Add sync graph")
  in
  column ~grow:1.0 ~gap:16
    [
      button ~icon:(`app "add") ~variant:`primary
        ~accessibility_identifier:"button.graph-add"
        ~on_press:(press send Model.OpenCreateGraph)
        ~text:add_label [];
      scroll ~grow:1.0
        [
          column ~gap:12
            [
              keyed
                ~source:(reactive View_base.picker_graphs model_source)
                ~key:View_base.graph_identifier ~cmp:compare
                ~mount:(fun graph_source ->
                  graph_row context model_source graph_source false send);
            ];
        ];
    ]

let graph_picker_screen (context : Lui_ui.ui_context) model_source send : t
    =
  if Lui_ui.host context = KotlinHost then
    column ~accessibility_identifier:"screen.graph-picker" ~main:`start
      ~cross:`stretch ~grow:1.0 ~gap:16 ~padding:24
      [
        row ~main:`space_between ~cross:`center
          [
            heading ~level:`h3 ~value:(View_base.tr (Signal.sample model_source) "Choose a graph")
              ~accessibility_identifier:"title.graph-picker" [];
            graph_picker_overflow_menu model_source send;
          ];
        text ~foreground:"muted-foreground"
          ~value:
            (if View_base.local_only_mode_ (Signal.sample model_source) then
               "Select or create a graph on this device."
             else
               "Select a Logseq graph to download and sync on this device.")
          [];

        if_
          ~test:(Signal.map View_base.empty_graphs_loading_ model_source)
          (kotlin_graph_picker_loading_state model_source ());
        if_
          ~test:
            (Signal.map View_base.empty_graphs_refreshable_ model_source)
          (kotlin_graph_picker_empty_state model_source send);
        if_
          ~test:(Signal.map View_base.graphs_present_ model_source)
          (kotlin_graph_picker_catalog context model_source send);
      ]
  else
    column ~accessibility_identifier:"screen.graph-picker" ~main:`start
      ~grow:1.0 ~max_width:560 ~container_relative_frame:`vertical ~gap:20 ~padding:24
      [
        row ~main:`space_between ~cross:`center
          [
            heading ~level:`h3 ~value:(View_base.tr (Signal.sample model_source) "Choose a graph") [];
            graph_picker_overflow_menu model_source send;
          ];
        text ~foreground:"muted-foreground"
          ~value:
            (if View_base.local_only_mode_ (Signal.sample model_source) then
               "Select or create a graph on this device."
             else
               "Select a Logseq graph to download and sync on this device.")
          [];
        button ~variant:`ghost ~foreground:"foreground"
          ~accessibility_identifier:"button.graph-add"
          ~on_press:(press send Model.OpenCreateGraph)
          ~text:(View_base.tr (Signal.sample model_source) "Add sync graph") [];

        if_
          ~test:(Signal.map View_base.empty_graphs_loading_ model_source)
          (spinner ~accessibility_identifier:"graphs.loading" []);
        if_
          ~test:
            (Signal.map View_base.empty_graphs_refreshable_ model_source)
          (button ~variant:`ghost ~foreground:"foreground"
             ~accessibility_identifier:"button.graphs.refresh"
             ~on_press:(press send Model.RefreshGraphs)
             ~text:(View_base.tr (Signal.sample model_source) "Refresh graphs") []);
        scroll ~grow:1.0
          [
            column ~gap:12
              [
                keyed
                  ~source:(reactive View_base.picker_graphs model_source)
                  ~key:View_base.graph_identifier ~cmp:compare
                  ~mount:(fun graph_source ->
                    graph_row context model_source graph_source false
                      send);
              ];
          ];
      ]
