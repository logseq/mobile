type retained_row = {
  render_key : string;
  edit_scope : string option;
  value : Model.outline_row;
  is_editing : bool;
  is_selected : bool;
  editing_title : string;
  editing_caret : int;
}
val make_retained_outline_row :
  ?edit_scope:string -> Model.logseq_model -> Model.outline_row -> retained_row
val embedded_edit_scope : parent_scope:string option -> page:string -> row:string -> mount_id:int -> string
val retained_rows_inputs_equal : Model.logseq_model -> Model.logseq_model -> bool
val retained_outliner_rows : Model.logseq_model -> retained_row list
val first_journal_section_visible_ : Model.logseq_model -> bool
val retained_row_value : retained_row -> Model.outline_row
val retained_row_identifier : retained_row -> string
val retained_row_editing_ : retained_row -> bool
val retained_row_selected_ : retained_row -> bool
val retained_row_editing_title : retained_row -> string
val retained_row_editing_caret : retained_row -> int
val paged_keyed : identifier:string -> item_extent:int -> count:int Signal.signal -> offset:int Signal.signal ->
  on_visible_range:(int -> int -> unit) -> source:'a list Signal.signal -> key:('a -> string) ->
  cmp:(string -> string -> int) -> mount:('a Signal.signal -> Lui_elements.t) -> Lui_elements.t
val windowed_keyed :
  ?scroll_target:string option Signal.signal ->
  ?scroll_revision:int Signal.signal ->
  ?native_scroll_anchor:Lui_elements.scroll_anchor ->
  ?scroll_animated:bool -> ?on_scroll_completed:(Lui_elements.scroll_completed -> unit) ->
  ?first_section:int Signal.signal ->
  ?reset_key:string Signal.signal -> ?active:bool Signal.signal ->
  ?window_size:int -> ?identifier:string -> ?item_extent:int ->
  ?style:Lui_elements.list_style ->
  ?on_visible_range:(int -> int -> unit) -> ?on_window:('a list -> unit) ->
  ?on_prefetch:('a list -> unit) -> ?is_pinned:('a -> bool) ->
  ?item_equal:('a -> 'a -> bool) ->
  source:'a list Signal.signal -> key:('a -> string) ->
  cmp:(string -> string -> int) -> mount:('a Signal.signal -> Lui_elements.t) ->
  unit -> Lui_elements.t

type reference_entry =
  | Result_views of string
  | Reference_heading of string * string
  | Reference_page of string * Model.sidebar_page
  | Empty_tag
  | Reference_row of string * Model.outline_row
val reference_entries : Model.logseq_model -> reference_entry list
val reference_entry_identifier : reference_entry -> string
val reference_entry_row : reference_entry -> Model.outline_row

type placeholder = {
  parent_uuid : string;
  journal_heading : (string * int * bool) option;
  show_button : bool;
}
type page_entry = Outline_entry of retained_row | Reference_entry of reference_entry
  | Placeholder_entry of placeholder
  | Tasks_page_heading of string * string * string
  | Journal_task_row of Yojson.Basic.t * bool
  | Journal_task_error
val task_field : string -> Yojson.Basic.t -> Yojson.Basic.t
val journal_task_scope : string -> string
val journal_task_editing_row : Model.logseq_model -> Model.outline_row option
val tasks_view_rows : Model.logseq_model -> page_entry list
val page_entries : retained_row list -> Model.logseq_model -> page_entry list
val page_entry_identifier : page_entry -> string
val page_entry_outline : page_entry -> retained_row
val page_entry_reference : page_entry -> reference_entry

val page_entry_fast_equal : page_entry -> page_entry -> bool
val first_journal_section_count_of_entries : journal_home:bool -> page_entry list -> int
val first_journal_section_count : Model.logseq_model -> int

val unloaded_entry_id : page_entry -> string option

val page_entry_ready : page_entry -> bool

val page_entry_pinned_ : page_entry -> bool
val retain_page_entry_pin : string option -> page_entry list -> string option * page_entry list
