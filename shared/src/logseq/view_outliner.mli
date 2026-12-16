val with_outliner_scroll_retention : ?collapsed:string list Signal.signal -> Lui_elements.t -> Lui_elements.t

val outliner_bottom_spacer : Model.logseq_model Signal.signal -> Lui_elements.t
val keyboard_move : Model.logseq_model -> string option ref -> string -> string -> int -> Model.logseq_action option
val with_outliner_blank_space : Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t -> Lui_elements.t
val outliner_blank_start : unit -> Lui_elements.t
val composer_task_date_dialog : Model.logseq_model Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val composer_reference_bar : Lui_ui.ui_context -> Model.logseq_model Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val task_dates_dialog : Model.logseq_model Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val page_title_spacer : ?has_properties:bool -> unit -> Lui_elements.t
val page_heading_text : ?accessibility_identifier:string -> ?tracks_scroll_title:bool -> string Signal.signal -> Lui_elements.t
val page_title_inset : Lui_ui.ui_context -> int

val outliner_editor_view :
  Model.logseq_model Signal.signal ->
  string Signal.signal ->
  string Signal.signal ->
  int Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val outliner_collapse_button :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_indent_view : int Signal.signal -> Lui_elements.t
val node_breadcrumb_button :
  Model.logseq_model Signal.signal ->
  Model.sidebar_page Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val node_breadcrumbs :
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val related_row_breadcrumbs :
  Model.logseq_model Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_tag :
  Model.logseq_model Signal.signal -> string -> Model.sidebar_page Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_zoom_control :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_status_icon :
  string ->
  (Model.outline_row -> bool) -> Lui_elements.icon -> Model.outline_row Signal.signal -> Lui_elements.t
val outliner_status_control :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_row_main_content :
  ?allow_drag:bool ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  View_rows.retained_row Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val outliner_row_content :
  ?allow_drag:bool ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  View_rows.retained_row Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val outliner_row :
  ?trailing_inset:int ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  View_rows.retained_row Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val outliner_entry :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  View_rows.retained_row Signal.signal ->
  Model.outline_row Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val outliner_entries :
  ?prefetch_history:(unit -> bool) ->
  ?reset_key:string Signal.signal ->
  Lui_ui.ui_context -> Model.logseq_model Signal.signal ->
  source:View_rows.retained_row list Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val toolbar_button : Model.logseq_model Signal.signal -> Lui_elements.icon ->
  string -> string -> string -> (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_selection_toolbar :
  ?retain_task_actions:bool ->
  Model.logseq_model Signal.signal -> (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_autocomplete_row :
  Lui_ui.ui_context ->
  ?choose_action:(string -> Model.logseq_action) ->
  node_labels:bool ->
  Model.outliner_autocomplete_candidate Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_autocomplete_bar :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val outliner_editor_toolbar :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val node_related_row :
  ?reference:bool ->
  ?trailing_inset:int ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  source:Model.outline_row Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val related_section_heading : string -> Lui_elements.t
val page_loading_view : Model.logseq_model Signal.signal -> Lui_elements.t

val node_screen :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val tasks_menu : android:bool -> Model.logseq_model Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val tasks_screen :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val node_properties : ?root:bool -> Lui_ui.ui_context -> Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val with_result_page : ?root:bool -> Lui_ui.ui_context -> Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t -> Lui_elements.t
