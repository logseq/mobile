val search_result_row :
  Model.logseq_model Signal.signal ->
  Model.search_hit Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val search_screen :
  ?cross:Lui_elements.cross_alignment -> Model.logseq_model Signal.signal ->
  (Model.logseq_action -> 'a) -> Lui_elements.t
val capture_and_search_row :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val main_bottom_chrome :
  ?search_page:bool -> Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val root_outliner_view :
  ?scroll_to_top:string Signal.signal ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  bool Signal.signal -> (Model.logseq_action -> bool) -> Lui_elements.t
val retained_journal_pane :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val journal_tree_panes :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val graph_loading_feedback :
  Lui_ui.ui_context -> Model.logseq_model Signal.signal -> Lui_elements.t
val logseq_main_view :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val main_header_leading :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val main_header_title :
  Lui_ui.ui_context -> Model.logseq_model Signal.signal -> Lui_elements.t
val main_header_primary_action :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val active_overflow_menu :
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val main_header_connection :
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val native_node_screen :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  source:(Model.node_projection * bool) Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val native_search_view :
  ?base:Lui_elements.t ->
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val native_navigation_view :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val authentication_content :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val authentication_screen :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val application_main_content :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
val logseq_view :
  Lui_ui.ui_context ->
  Model.logseq_model Signal.signal ->
  (Model.logseq_action -> bool) -> Lui_elements.t
