type sync_state =
  | OfflineState
  | SyncingState
  | SyncedState
  | FailedState of string

let sync_error_is_offline detail =
  (* The pending pump can combine transport and asset errors. A server
     rejection still takes precedence over a lost connection. *)
  let reasons = String.split_on_char '\n' detail |> List.map String.trim
    |> List.filter (fun line -> line <> "") in
  let offline line =
    match String.split_on_char ':' line with
    | ["network_unavailable"] -> true
    | [label; " network_unavailable"] -> not (String.starts_with ~prefix:"Sync server " label)
    | _ -> false in
  reasons <> [] && List.for_all offline reasons

type navigation_route =
  | NodeRoute of string

type primary_destination =
  | JournalsDestination
  | TasksDestination
  | NotificationsDestination
  | BotsDestination
  | FlashcardsDestination
  | GraphsDestination

type composer_asset = Bot_chat.attachment =
  { uuid : string
  ; title : string
  ; local_path : string
  ; payload : string
  }

(* The asset currently shown by the file-preview node (QuickLook on Apple).
   The node stays mounted while this is [Some]; the backend's Dismiss event
   clears it through [DismissAssetPreview]. *)
type asset_preview =
  { preview_title : string
  ; preview_path : string
  }

type sidebar_page =
  { uuid : string
  ; title : string
  ; page_journal_day : int option
  }

type node_deletion = PageToDelete of sidebar_page | BlockToDelete of sidebar_page

type tasks_tab = TasksToday | TasksUpcoming
type push_preferences = { enabled : bool; comments : bool; reactions : bool }
type task_sort = ScheduledDate | DeadlineDate | PageOrder
type task_page_sort = PageName | PageUpdated | PageCreated

type tasks_view =
  { tab : tasks_tab
  ; group_by_page : bool
  ; sort_tasks : task_sort
  ; sort_pages : task_page_sort
  ; compact : bool
  ; show_completed : bool
  ; show_past : bool
  ; lookback : Journal_task_dates.lookback
  }

let default_tasks_view =
  {tab = TasksToday; group_by_page = true; sort_tasks = ScheduledDate;
   sort_pages = PageUpdated; compact = false; show_completed = true; show_past = true;
   lookback = Journal_task_dates.OneWeek}

type ui_session =
  { graph_id : string option
  ; destination : primary_destination
  ; assets : composer_asset list
  ; composer_tags : sidebar_page list
  ; composer_expanded : bool
  ; search_open : bool
  ; query : string
  ; app_path : navigation_route list
  ; search_path : navigation_route list
  ; selected_page_id : string option
  ; settings_open : bool
  ; recent_graph_ids : string list
  ; notifications_recent_only : bool
  ; read_notifications : (string * string list) list
  ; recent_reactions : (string * string list) list
  ; tasks_view : tasks_view option
  }

type graph =
  { id : string
  ; name : string
  ; is_encrypted : bool
  ; is_ready : bool
  ; role : string option
  }

type task_status =
  { uuid : string
  ; ident : string option
  ; title : string
  ; icon_type : string option
  ; icon_id : string option
  ; icon_color : string option
  }

type settings_projection =
  { appearance : string
  ; dark_theme : string
  ; language : string
  ; system_language : string option
  ; spell_check : bool
  ; auto_correction : bool
  ; sidebar_tabs : string list
  ; base_url : string
  ; version : string
  ; revision : string
  }

type settings_language_choice =
  { id : string
  ; title : string
  }

type settings_community_link =
  { id : string
  ; title : string
  ; url : string
  }

type runtime_log_record =
  { id : string
  ; level : string
  ; source : string
  ; timestamp : string
  ; message : string
  }

type flashcard_answer_row =
  { answer_uuid : string
  ; answer_index : int
  ; answer_text : string
  }

type flashcard =
  { flashcard_uuid : string
  ; question_hidden : string
  ; question_revealed : string
  ; card_categories : sidebar_page list
  ; answer_rows : flashcard_answer_row list
  ; has_cloze : bool
  }

type search_hit =
  { hit_uuid : string
  ; hit_title : string
  ; hit_journal_day : int option
  ; breadcrumb : string
  ; breadcrumbs : sidebar_page list
  ; is_page : bool
  }

type outline_row =
  { row_uuid : string
  ; row_loaded : bool
  ; row_cached : bool
  ; row_title : string
  ; row_metadata_json : string
  ; row_task_dates_json : string
  ; row_list_number : int option
  ; row_display_type : string option
  ; row_is_embed : bool
  ; row_embed_source_uuid : string option
  ; row_embed_children : outline_row list
  ; markup_json : string
  ; query_json : string
  ; youtube_target_url : string option
  ; row_breadcrumb : string
  ; row_breadcrumbs : sidebar_page list
  ; opens_as_page : bool
  ; depth : int
  ; has_children : bool
  ; is_collapsed : bool
  ; is_asset : bool
  ; asset_type : string option
  ; local_path : string option
  ; row_priority : task_status option
  ; row_status : task_status option
  ; tags : sidebar_page list
  ; sync_status : string option
  ; page_id : string
  ; journal_title : string option
  ; journal_day : int option
  }

type sidebar_projection =
  { favorites : sidebar_page list
  ; recent_pages : sidebar_page list
  ; selected_page : sidebar_page option
  ; selected_page_journal_day : int option
  ; selected_page_is_tag : bool
  ; selected_page_is_property : bool
  ; result_views_json : string
  ; properties_json : string
  ; related_rows : outline_row list
  ; linked_reference_rows : outline_row list
  }

type journal_section_marker =
  { block_id : string
  ; page_id : string
  ; section_title : string
  ; has_divider : bool
  ; start_index : int
  ; end_index : int
  }

type outliner_editing =
  { editing_uuid : string
  ; editing_title : string
  ; editing_is_task : bool option
  ; caret_utf16_offset : int
  }

type outliner_autocomplete_kind =
  | NodeAutocomplete
  | TagAutocomplete
  | PropertyAutocomplete
  | CommandAutocomplete
  | PickerAutocomplete of string

type outliner_autocomplete =
  { autocomplete_kind : outliner_autocomplete_kind
  ; autocomplete_query : string
  }

type outliner_autocomplete_candidate =
  { candidate_index : int
  ; candidate_group : string option
  ; candidate_label : string
  ; candidate_markup_json : string
  ; candidate_value : string
  }

type node_projection =
  { node_uuid : string
  ; node_page_uuid : string
  ; node_journal_day : int option
  ; node_title : string
  ; node_breadcrumbs : sidebar_page list
  ; node_scroll_target : string option
  ; node_is_tag : bool
  ; node_is_property : bool
  ; node_outliner_rows : outline_row list
  ; node_result_views_json : string
  ; node_properties_json : string
  ; node_related_rows : outline_row list
  ; node_linked_reference_rows : outline_row list
  ; node_outliner_editing : outliner_editing option
  ; node_outliner_autocomplete : outliner_autocomplete option
  ; node_outliner_autocomplete_candidates :
      outliner_autocomplete_candidate list
  ; node_outliner_selected_block_ids : string list
  ; node_outliner_selected_task_block_ids : string list
  }

type outline_row_splice =
  { splice_start : int option
  ; after_block_id : string option
  ; before_block_id : string option
  ; delete_count : int
  ; splice_rows : outline_row list
  }

type core_projection =
  { tag_choices_update : sidebar_page list option
  ; reference_candidates_update : (string * outliner_autocomplete_candidate list) option
  ; graph_name : string option
  ; selected_graph_id : string option
  ; journal_title_format : string option
  ; graphs : graph list
  ; is_graph_encrypted : bool
  ; is_graph_unlocked : bool
  ; sidebar : sidebar_projection
  ; task_statuses : task_status list
  ; task_priorities : task_status list
  ; flashcards : flashcard list
  ; flashcard_decks_json : string
  ; sync_connected : bool
  ; applied_server_t : int option
  ; has_pending_semantic_operations : bool
  ; has_pending_sync_request : bool
  ; node_icons : string Lui_protocol.String_map.t
  ; pending_sync_error : string option
  ; is_pending_sync_patch : bool
  ; is_pending_sync_projection : bool
  ; is_graph_catalog_patch : bool
  ; is_graph_snapshot_recovery : bool
  ; projection_search_query : string
  ; search_offset : int
  ; search_has_more : bool
  ; search_results : search_hit list
  ; reference_update : (string * outline_row list) option
  ; collaboration_update : Yojson.Basic.t option
  ; is_collaboration_patch : bool
  ; pdf_update : string option
  ; is_pdf_patch : bool
  ; widget_block_uuid : string option
  ; query_update : (string * string) option
  ; pending_reference_uuid : string option
  ; node_routes : node_projection list
  ; empty_journals : (sidebar_page * int) list
  ; journal_tasks : Yojson.Basic.t
  ; journal_outliner_rows : outline_row list
  ; projection_outliner_editing : outliner_editing option
  ; projection_outliner_autocomplete : outliner_autocomplete option
  ; projection_outliner_autocomplete_candidates :
      outliner_autocomplete_candidate list
  ; projection_outliner_selected_block_ids : string list
  ; projection_outliner_selected_task_block_ids : string list
  ; outliner_rows : outline_row list
  ; has_older_journals : bool
  ; is_outliner_patch : bool
  ; is_outliner_content_patch : bool
  ; hydrated_rows : outline_row list
  ; is_search_patch : bool
  ; outliner_row_splices : outline_row_splice list
  }

type composer_submission =
  { capture_text : string
  ; capture_status : task_status option
  ; capture_tags : sidebar_page list
  ; capture_graph_id : string option
  ; capture_dates : (string * int) list
  }

type logseq_effect =
  | BotsEffect of int * string
  | PersistBotDraftEffect of int * string * Yojson.Basic.t
  | BotsSyncEffect of int * Bot_store.sync
  | PresentAccountProfileEffect of int
  | PushPreferenceEffect of int * push_preferences
  | CollaborationEffect of int * string
  | PdfAnnotationEffect of int * string
  | ResultViewEffect of int * string * string
  | NodePropertyEffect of int * string * string
  | LoadPropertyValuesEffect of int * string * string
  | LoadResultRowsEffect of int * string * string
  | SetJournalTitleFormatEffect of int * string
  | LoadComposerTagsEffect of int * string option
  | LoadComposerReferencesEffect of int * string
  | SendTaggedCaptureEffect of int * composer_submission
  | SendCaptureEffect of int * string
  | SendAssetEffect of int * composer_asset * sidebar_page list * string option
  | SendTaskEffect of int * string * task_status
  | PersistComposerDraftEffect of int * string
  | PersistUISessionEffect of int * ui_session
  | PresentJournalCalendarEffect of int
  | PresentAttachmentEffect of int * string
  | PresentBotAttachmentEffect of int * string * string
  | PresentAssetEffect of int * string * string * string
  | PresentPageShareEffect of int * string * string list
  | SetPageFavoriteEffect of int * string * bool
  | DeletePageEffect of int * string
  | DeleteBlockEffect of int * string * int
  | SyncNowEffect of int
  | SyncPendingEffect of int
  | SetOutlinerTaskStatusEffect of int * string * task_status
  | SetOutlinerTaskPriorityEffect of int * string * task_status option
  | MaintainSearchIndexEffect of int * string
  | SearchNodesEffect of int * string
  | LoadSearchPageEffect of int * string * int
  | LoadPageReferencesEffect of int * string
  | HydrateOutlinerRowsEffect of int * string list
  | TapOutlinerBlockEffect of int * string
  | EditorOutlinerEventEffect of int * string
  | PasteOutlinerTextEffect of int * string * string * int
  | ChangeOutlinerTextEffect of int * string * string * int
  | ComposeOutlinerTextEffect of int * string * string * int
  | ReturnOutlinerEditorEffect of int * string * string * int
  | BackspaceOutlinerEditorEffect of int * string * string * int
  | MoveOutlinerCaretEffect of int * string * int
  | ToggleOutlinerCollapsedEffect of int * string
  | LongPressOutlinerBlockEffect of int * string
  | DropOutlinerBlocksEffect of int * string * string
  | OutlinerToolbarEffect of int * string
  | ChooseOutlinerAutocompleteEffect of int * string
  | ConfirmOutlinerDeleteEffect of int
  | SaveOutlinerEditingEffect of int * string
  | CancelOutlinerEditingEffect of int
  | OpenAppNodeEffect of int * string
  | OpenSearchResultEffect of int * string
  | OpenSearchNodeEffect of int * string
  | CloseAppNodeEffect of int * string
  | CloseSearchNodeEffect of int * string
  | AddRootBlockEffect of int * string
  | SelectSidebarPageEffect of int * string
  | ClearSelectedPageEffect of int
  | LoadOlderJournalsEffect of int
  | FlashcardDeckEffect of int * string
  | LoadFlashcardsEffect of int
  | ReviewFlashcardEffect of int * string * string
  | RefreshGraphsEffect of int
  | OpenGraphEffect of int * string
  | UnlockGraphEffect of int * string
  | CreateGraphEffect of int * string * bool * string
  | DeleteLocalGraphEffect of int * string
  | SaveSettingsEffect of int * settings_projection
  | ExportGraphDatabaseEffect of int
  | OpenExternalURLEffect of int * string
  | RefreshRuntimeLogEffect of int * string * bool * bool
  | CopyRuntimeLogEffect of int * runtime_log_record list
  | ReportErrorEffect of int * string
  | SignInEffect of int * string
  | SignOutEffect of int

type task_date_editor =
  { task_date_key : string
  ; task_date_graph : string
  ; task_date_targets : string list
  ; task_date_editing : string option
  ; task_date_field : string
  }

type logseq_model =
  { selected_graph : string option
  ; selected_graph_id : string option
  ; bots : Bot_chat.t
  ; journal_title_format : string
  ; graphs : graph list
  ; local_graph_ids : string list
  ; recent_graph_ids : string list
  ; is_graph_encrypted : bool
  ; is_graph_unlocked : bool
  ; unlock_previous_graph_id : string option
  ; graph_loading : bool
  ; graph_password_open : bool
  ; graph_password : string
  ; authentication_state : string
  ; authentication_error : string option
  ; authentication_form : Auth_flow.t
  ; sync_state : sync_state
  ; applied_server_t : int option
  ; has_pending_semantic_operations : bool
  ; has_pending_sync_request : bool
  ; node_icons : string Lui_protocol.String_map.t
  ; pending_sync_error : string option
  ; sync_details_open : bool
  ; destination : primary_destination
  ; home_scroll_request : int
  ; tasks_view : tasks_view
  ; tasks_selection_mode : bool
  ; sidebar_open : bool
  ; viewport_width : int
  ; graph_menu_open : bool
  ; favorites : sidebar_page list
  ; recent_pages : sidebar_page list
  ; selected_page : sidebar_page option
  ; selected_page_journal_day : int option
  ; selected_page_is_tag : bool
  ; selected_page_is_property : bool
  ; selected_page_ready : bool
  ; result_views_json : string
  ; properties_json : string
  ; related_rows : outline_row list
  ; linked_reference_rows : outline_row list
  ; task_statuses : task_status list
  ; task_priorities : task_status list
  ; selected_task_status : task_status option
  ; composer_task_defaulted : bool
  ; flashcards : flashcard list
  ; flashcard_decks_json : string
  ; flashcard_cloze_revealed : bool
  ; flashcard_answer_revealed : bool
  ; create_graph_open : bool
  ; new_graph_name : string
  ; new_graph_password : string
  ; new_graph_password_confirmation : string
  ; new_graph_password_required : bool
  ; new_graph_encrypted : bool
  ; pending_graph_deletion : graph option
  ; pending_node_deletion : node_deletion option
  ; pending_sign_out : bool
  ; connection_menu_open : bool
  ; settings_open : bool
  ; runtime_log_open : bool
  ; appearance : string
  ; dark_theme : string
  ; settings_appearance_menu_open : bool
  ; settings_dark_theme_menu_open : bool
  ; language : string
  ; system_language : string
  ; language_choices : settings_language_choice list
  ; settings_language_menu_open : bool
  ; community_links : settings_community_link list
  ; spell_check : bool
  ; auto_correction : bool
  ; base_url : string
  ; base_url_draft : string
  ; version : string
  ; revision : string
  ; runtime_log_source : string
  ; runtime_log_errors_only : bool
  ; runtime_log_newest_first : bool
  ; runtime_log_records : runtime_log_record list
  ; runtime_log_last_error : runtime_log_record option
  ; search_open : bool
  ; search_query : string
  ; search_result_pages : search_hit list list
  ; search_result_count : int
  ; search_loading : bool
  ; search_loading_more : bool
  ; search_has_more : bool
  ; node_routes : node_projection list
  ; navigation_root_rows : outline_row list
  ; empty_journals : (sidebar_page * int) list
  ; journal_tasks : Yojson.Basic.t
  ; journal_task_disclosures : (int * string list) Lui_protocol.String_map.t
  ; task_date_editor : task_date_editor option
  ; journal_outliner_rows : outline_row list
  ; outliner_rows : outline_row list
  ; outliner_selected_block_ids : string list
  ; outliner_selected_task_block_ids : string list
  ; outliner_editing : outliner_editing option
  ; outliner_edit_scope : (string * string) option
  ; outliner_selection_revision : int
  ; outliner_autocomplete : outliner_autocomplete option
  ; outliner_autocomplete_candidates : outliner_autocomplete_candidate list
  ; outliner_section_markers : journal_section_marker list
  ; has_older_journals : bool
  ; composer_expanded : bool
  ; composer_draft : string
  ; composer_tags : sidebar_page list
  ; composer_tag_choices : sidebar_page list
  ; composer_tags_open : bool
  ; composer_tags_loading : bool
  ; composer_assets : composer_asset list
  ; composer_autofocus : bool
  ; composer_task_dates : (string * int) list
  ; composer_task_date_field : string option
  ; composer_reference_query : string option
  ; composer_reference_candidates : outliner_autocomplete_candidate list
  ; composer_reference_caret : int option
  ; capture_confirmation : int option
  ; pending_effects : logseq_effect list
  ; in_flight_effects : logseq_effect list
  ; next_effect_id : int
  ; result_view_feedback : (string * int * string option) list
  ; property_value_catalogs : (string * string) list
  ; result_row_windows : (string * string) list
  ; effect_error : string option
  ; last_core_response : string option
  ; attachment_picker_open : bool
  ; task_status_picker_open : bool
  ; app_navigation_previews : node_projection list
  ; app_navigation_path : navigation_route list
  ; search_navigation_path : navigation_route list
  ; collaboration : Yojson.Basic.t
  ; push_preferences : push_preferences
  ; push_error : string option
  ; pending_push_route : (string * string) option
  ; reaction_picker : (string * string list) option
  ; discussion_target : string option
  ; discussion_composition : (string list * string option) option
  ; expanded_discussions : string list
  ; discussion_draft : string
  ; saved_discussion_drafts : ((string list * string option) * string) list
  ; discussion_error : string option
  ; notifications_recent_only : bool
  ; read_notifications : (string * string list) list
  ; recent_reactions : (string * string list) list
  ; pdf_workspace : string option
  ; asset_preview : asset_preview option
  }

type logseq_action =
  | OpenPdf of string * string * string
  | PdfWorkspaceEvent of string
  | SubmitResultView of string * string
  | SubmitNodeProperty of string * string
  | RetryJournalTasks
  | ToggleJournalTaskSection of string
  | OpenSelectedTaskDate of string
  | OpenBlockTaskDate of string * string
  | CloseTaskDates
  | LoadPropertyValues of string * string
  | ReceivePropertyValues of string * string
  | LoadResultRows of string * string
  | ReceiveResultRows of string * string * string Lui_protocol.String_map.t
  | SelectGraph of string
  | BeginSync
  | SyncSucceeded
  | SyncFailed of string
  | OpenSearch
  | ChangeSearchQuery of string
  | LoadMoreSearchResults
  | EnsureOutlinerRows of string list
  | ApplySearchResults of string * search_hit list
  | ApplyCoreSnapshot of core_projection
  | BeginOutlinerEdit of string
  | BeginOutlinerEditAt of string * int
  | BeginEmbeddedOutlinerEdit of string * string * int option
  | EditorCompletion of string * string
  | PasteOutlinerContent of string * string
  | PasteOutlinerText of string * string * int
  | ChangeOutlinerText of string * string * int
  | ComposeOutlinerText of string * string * int
  | ReturnOutlinerEditor of string * string * int
  | BackspaceOutlinerEditor of string * string * int
  | MoveOutlinerCaret of string * int
  | ToggleOutlinerCollapsed of string
  | ToggleReferenceCollapsed of string * bool
  | LongPressOutlinerBlock of string
  | ToggleOutlinerSelection of string
  | PerformOutlinerBlockAction of string * string
  | BeginOutlinerDrag of string
  | DropOutlinerBlocks of string * string
  | ConfirmOutlinerDelete
  | PerformOutlinerToolbarAction of string
  | ChooseOutlinerAutocomplete of string
  | OpenOutlinerAsset of outline_row
  | DismissAssetPreview
  | DismissCaptureConfirmation of int
  | CloseSearch
  | OpenComposerTags
  | CloseComposerTags
  | SetComposerTags of sidebar_page list
  | RemoveComposerTag of string
  | ExpandComposer
  | FocusComposer
  | ApplyComposerDraft of string
  | SaveUISession
  | RestoreUISession of ui_session
  | ChangeComposerDraft of string
  | DismissComposer
  | SendComposer
  | StageComposerAsset of composer_asset
  | RemoveComposerAsset of string
  | RequestSearchIndexMaintenance of string
  | DequeueEffect of int
  | ResolveEffect of int * bool * string
  | ResolveAssetPreview of string * string
  | OpenAttachmentPicker
  | CloseAttachmentPicker
  | ChooseAttachment of string
  | OpenTaskStatusPicker
  | CloseTaskStatusPicker
  | ChooseTaskStatus of string
  | ToggleComposerTodo
  | OpenComposerTaskDate of string
  | CloseComposerTaskDate
  | SetComposerTaskDate of string * int option
  | ChooseComposerReference of string
  | DismissComposerReference
  | ClearTaskStatus
  | RequestAppNode of string
  | ResolveAppNode of string * bool
  | BackAppNavigation of int
  | RequestSearchResult of string
  | RequestSearchNode of string
  | ResolveSearchNode of string * bool
  | BackSearchNavigation of int
  | AddRootBlock of string
  | LoadOlderJournals
  | ApplyViewportWidth of int
  | OpenSidebar
  | CloseSidebar
  | OpenGraphMenu
  | DismissGraphMenu
  | SelectSidebarGraph of string
  | SelectSidebarPage of string
  | OpenQuickAction of string
  | ShowJournals
  | ScrollHomeToTop
  | ShowTasks
  | SetTasksView of tasks_view
  | SelectTasks
  | ShowNotifications
  | ShowBots
  | OpenBotAttachment of string * string
  | ChooseBotAttachment of string
  | BotsAction of Bot_chat.action
  | SyncBots of Bot_store.sync
  | BotsSyncProgress of string
  | ToggleRecentNotifications
  | SetPushPreference of push_preferences
  | ApplyPushPreference of push_preferences
  | OpenPushedDiscussion of string * string
  | OpenDiscussion of string
  | ComposeDiscussion of string list * string option
  | ToggleInlineComments of string
  | CloseDiscussion
  | EditDiscussionDraft of string
  | PostDiscussionComment
  | OpenReactionPicker of string * string list
  | CloseReactionPicker
  | ChooseDiscussionReaction of string * string
  | ToggleDiscussionReaction of string * string
  | ReadNotification of string
  | ReadAllNotifications
  | ShowFlashcards
  | FlashcardDeckAction of string
  | ShowGraphs
  | ApplyLocalGraphIds of string list
  | ApplyGraphLoading of bool
  | RefreshGraphs
  | RequestOpenGraph of string
  | ChangeGraphPassword of string
  | SubmitGraphPassword
  | CancelGraphUnlock
  | OpenCreateGraph
  | DismissCreateGraph
  | ChangeNewGraphName of string
  | ToggleNewGraphEncrypted of bool
  | ChangeNewGraphPassword of string
  | ChangeNewGraphPasswordConfirmation of string
  | SubmitCreateGraph
  | RequestDeleteGraph of string
  | CancelDeleteGraph
  | ConfirmDeleteGraph
  | ApplyAuthentication of string * string option
  | SignIn
  | AuthenticationForm of Auth_flow.action
  | ApplySettingsSnapshot of settings_projection
  | OpenConnectionMenu
  | CloseConnectionMenu
  | ToggleActivePageFavorite
  | ShareActivePage
  | RequestDeleteActiveNode
  | CancelDeleteActiveNode
  | ConfirmDeleteActiveNode
  | OpenSyncDetails
  | CloseSyncDetails
  | SyncNow
  | SetOutlinerTaskStatus of string * string
  | SetSelectedOutlinerTaskStatus of string
  | SetOutlinerTaskPriority of string * string
  | OpenJournalCalendar
  | OpenSettings
  | ResumeSettings
  | DismissSettings
  | OpenSettingsAppearanceMenu
  | CloseSettingsAppearanceMenu
  | ChangeAppearance of string
  | OpenSettingsDarkThemeMenu
  | CloseSettingsDarkThemeMenu
  | ChangeDarkTheme of string
  | OpenSettingsLanguageMenu
  | CloseSettingsLanguageMenu
  | ChooseSettingsLanguage of string
  | ChooseJournalTitleFormat of string
  | ToggleSpellCheck of bool
  | ToggleAutoCorrection of bool
  | ChangeBaseURL of string
  | ApplySettings
  | ExportGraphDatabase
  | OpenExternalURL of string
  | OpenRuntimeLog
  | DismissRuntimeLog
  | ToggleRuntimeLogErrors
  | ToggleRuntimeLogOrder
  | ToggleRuntimeLogSource
  | ApplyRuntimeLog of runtime_log_record list * runtime_log_record option
  | RefreshRuntimeLog
  | CopyRuntimeLog
  | OpenAccountProfile
  | RequestSignOut
  | CancelSignOut
  | SignOut
  | RevealFlashcardCloze
  | RevealFlashcardAnswer
  | ReviewFlashcard of string

let sub_list start stop xs =
  xs
  |> List.mapi (fun i x -> (i, x))
  |> List.filter_map (fun (i, x) ->
         if i >= start && i < stop then Some x else None)

let last_opt xs =
  match List.rev xs with
  | x :: _ -> Some x
  | [] -> None

let task_status uuid ident title icon_id =
  {
    uuid;
    ident = Some ident;
    title;
    icon_type = Some "tabler-icon";
    icon_id = Some icon_id;
    icon_color = None;
  }

let built_in_task_statuses () =
  [
    task_status "backlog" "logseq.property/status.backlog" "Backlog" "Backlog";
    task_status "todo" "logseq.property/status.todo" "Todo" "Todo";
    task_status "doing" "logseq.property/status.doing" "Doing" "InProgress50";
    task_status "in-review" "logseq.property/status.in-review" "In Review"
      "InReview";
    task_status "done" "logseq.property/status.done" "Done" "Done";
    task_status "canceled" "logseq.property/status.canceled" "Canceled"
      "Cancelled";
  ]

let settings_language_choices () =
  [
    { id = "system"; title = "System" };
    { id = "en"; title = "English" };
    { id = "fr"; title = "Français" };
    { id = "de"; title = "Deutsch" };
    { id = "nl"; title = "Dutch (Nederlands)" };
    { id = "zh-CN"; title = "简体中文" };
    { id = "zh-Hant"; title = "繁體中文" };
    { id = "af"; title = "Afrikaans" };
    { id = "ca"; title = "Català" };
    { id = "es"; title = "Español" };
    { id = "vi"; title = "Tiếng Việt" };
    { id = "nb-NO"; title = "Norsk (bokmål)" };
    { id = "pl"; title = "Polski" };
    { id = "pt-BR"; title = "Português (Brasileiro)" };
    { id = "pt-PT"; title = "Português (Europeu)" };
    { id = "ru"; title = "Русский" };
    { id = "ja"; title = "日本語" };
    { id = "it"; title = "Italiano" };
    { id = "tr"; title = "Türkçe" };
    { id = "uk"; title = "Українська" };
    { id = "ko"; title = "한국어" };
    { id = "sk"; title = "Slovenčina" };
    { id = "fa"; title = "فارسی" };
    { id = "id"; title = "Bahasa Indonesia" };
    { id = "cs"; title = "Čeština" };
    { id = "ar"; title = "العربية" };
  ]

let settings_community_links () =
  [
    {
      id = "report-bug";
      title = "Report bug";
      url = "https://github.com/logseq/db-test/issues";
    };
    {
      id = "discord";
      title = "Discord community";
      url = "https://discord.com/invite/KpN4eHY";
    };
    { id = "forum"; title = "Forum"; url = "https://discuss.logseq.com" };
    { id = "github"; title = "GitHub"; url = "https://github.com/logseq/logseq" };
  ]

let settings_language_by_id choices target =
  List.find_opt
    (fun (choice : settings_language_choice) -> choice.id = target)
    choices

let settings_language_choice_selected_ (current : logseq_model)
    (choice : settings_language_choice) =
  current.language = choice.id

let initial () =
  {
    selected_graph = None;
    selected_graph_id = None;
    journal_title_format = Journal.default_format;
    graphs = [];
    local_graph_ids = [];
    recent_graph_ids = [];
    is_graph_encrypted = false;
    is_graph_unlocked = false;
    unlock_previous_graph_id = None;
    graph_loading = false;
    graph_password_open = false;
    graph_password = "";
    authentication_state = "restoring";
    authentication_error = None;
    authentication_form = Auth_flow.initial;
    sync_state = OfflineState;
    applied_server_t = None;
    has_pending_semantic_operations = false;
    has_pending_sync_request = false;
    node_icons = Lui_protocol.String_map.empty;
    pending_sync_error = None;
    sync_details_open = false;
    destination = JournalsDestination;
    bots = Bot_chat.empty;
    home_scroll_request = 0;
    tasks_view = default_tasks_view;
    tasks_selection_mode = false;
    sidebar_open = false;
    viewport_width = 0;
    graph_menu_open = false;
    favorites = [];
    recent_pages = [];
    selected_page = None;
    selected_page_journal_day = None;
    selected_page_is_tag = false;
    selected_page_is_property = false;
    selected_page_ready = true;
    result_views_json = "";
    properties_json = "";
    related_rows = [];
    linked_reference_rows = [];
    task_statuses = built_in_task_statuses ();
    task_priorities = [];
    selected_task_status = None;
    composer_task_defaulted = false;
    flashcards = [];
    flashcard_decks_json = "";
    flashcard_cloze_revealed = false;
    flashcard_answer_revealed = false;
    create_graph_open = false;
    new_graph_name = "";
    new_graph_password = "";
    new_graph_password_confirmation = "";
    new_graph_password_required = false;
    new_graph_encrypted = true;
    pending_graph_deletion = None;
    pending_node_deletion = None;
    pending_sign_out = false;
    connection_menu_open = false;
    settings_open = false;
    runtime_log_open = false;
    appearance = "system";
    dark_theme = "black";
    settings_appearance_menu_open = false;
    settings_dark_theme_menu_open = false;
    language = "system";
    system_language = "en";
    language_choices = settings_language_choices ();
    settings_language_menu_open = false;
    community_links = settings_community_links ();
    spell_check = true;
    auto_correction = true;
    base_url = "https://api.logseq.io";
    base_url_draft = "https://api.logseq.io";
    version = "Development";
    revision = "Development";
    runtime_log_source = "ui";
    runtime_log_errors_only = false;
    runtime_log_newest_first = false;
    runtime_log_records = [];
    runtime_log_last_error = None;
    search_open = false;
    search_query = "";
    search_result_pages = [];
    search_result_count = 0;
    search_loading = false;
    search_loading_more = false;
    search_has_more = false;
    node_routes = [];
    navigation_root_rows = [];
    empty_journals = [];
    journal_tasks = `Null;
    journal_task_disclosures = Lui_protocol.String_map.empty;
    task_date_editor = None;
    journal_outliner_rows = [];
    outliner_rows = [];
    outliner_selected_block_ids = [];
    outliner_selected_task_block_ids = [];
    outliner_editing = None;
    outliner_edit_scope = None;
    outliner_selection_revision = 0;
    outliner_autocomplete = None;
    outliner_autocomplete_candidates = [];
    outliner_section_markers = [];
    has_older_journals = false;
    composer_expanded = false;
    composer_draft = "";
    composer_tags = [];
    composer_tag_choices = [];
    composer_tags_open = false;
    composer_tags_loading = false;
    composer_assets = [];
    composer_autofocus = false;
    composer_task_dates = [];
    composer_task_date_field = None;
    composer_reference_query = None;
    composer_reference_candidates = [];
    composer_reference_caret = None;
    capture_confirmation = None;
    result_view_feedback = [];
    property_value_catalogs = [];
    result_row_windows = [];
    pending_effects = [];
    in_flight_effects = [];
    next_effect_id = 1;
    effect_error = None;
    last_core_response = None;
    attachment_picker_open = false;
    task_status_picker_open = false;
    asset_preview = None;
    collaboration = `Null;
    push_preferences = {enabled = false; comments = true; reactions = true};
    push_error = None; pending_push_route = None;
    reaction_picker = None;
    discussion_target = None;
    discussion_composition = None;
    expanded_discussions = [];
    discussion_draft = "";
    saved_discussion_drafts = [];
    discussion_error = None;
    notifications_recent_only = true;
    read_notifications = [];
    recent_reactions = [];
    pdf_workspace = None;
    app_navigation_previews = [];
    app_navigation_path = [];
    search_navigation_path = [];
  }

let request_route path route =
  match last_opt path with
  | Some last when last = route -> path
  | _ -> path @ [ route ]

let resolve_route path route resolved =
  if resolved then path
  else begin
    let rec loop index =
      if index < 0 then path
      else if List.nth path index = route then
        sub_list 0 index path @ sub_list (index + 1) (List.length path) path
      else loop (index - 1)
    in
    loop (List.length path - 1)
  end

let pop_route path =
  match path with
  | [] -> []
  | _ -> sub_list 0 (List.length path - 1) path

let remove_node_projection routes uuid =
  List.filter (fun (route : node_projection) -> route.node_uuid <> uuid)
    routes

let navigation_route_uuid route =
  match route with
  | NodeRoute uuid -> uuid

let effect_id eff =
  match eff with
  | PresentAccountProfileEffect id
  | PushPreferenceEffect (id, _)
  | CollaborationEffect (id, _)
  | PdfAnnotationEffect (id, _)
  | LoadResultRowsEffect (id, _, _) | LoadPropertyValuesEffect (id, _, _) | ResultViewEffect (id, _, _) | NodePropertyEffect (id, _, _) | SetJournalTitleFormatEffect (id, _) -> id
  | LoadComposerTagsEffect (id, _) -> id
  | LoadComposerReferencesEffect (id, _) -> id
  | SendTaggedCaptureEffect (id, _) -> id
  | SendCaptureEffect (id, _) -> id
  | SendAssetEffect (id, _, _, _) -> id
  | SendTaskEffect (id, _, _) -> id
  | PersistComposerDraftEffect (id, _) -> id
  | PersistUISessionEffect (id, _) -> id
  | PresentJournalCalendarEffect id -> id
  | PresentAttachmentEffect (id, _) | PresentBotAttachmentEffect (id, _, _) -> id
  | PresentAssetEffect (id, _, _, _) -> id
  | PresentPageShareEffect (id, _, _) -> id
  | SetPageFavoriteEffect (id, _, _) -> id
  | DeletePageEffect (id, _) | DeleteBlockEffect (id, _, _) -> id
  | SyncNowEffect id -> id
  | SyncPendingEffect id -> id
  | SetOutlinerTaskStatusEffect (id, _, _) -> id
  | SetOutlinerTaskPriorityEffect (id, _, _) -> id
  | MaintainSearchIndexEffect (id, _) | SearchNodesEffect (id, _) | LoadSearchPageEffect (id, _, _) -> id
  | LoadPageReferencesEffect (id, _) -> id
  | HydrateOutlinerRowsEffect (id, _) -> id
  | TapOutlinerBlockEffect (id, _) -> id
  | PasteOutlinerTextEffect (id, _, _, _) -> id
  | EditorOutlinerEventEffect (id, _) -> id
  | ChangeOutlinerTextEffect (id, _, _, _) -> id
  | ComposeOutlinerTextEffect (id, _, _, _) -> id
  | ReturnOutlinerEditorEffect (id, _, _, _) -> id
  | BackspaceOutlinerEditorEffect (id, _, _, _) -> id
  | MoveOutlinerCaretEffect (id, _, _) -> id
  | ToggleOutlinerCollapsedEffect (id, _) -> id
  | LongPressOutlinerBlockEffect (id, _) -> id
  | DropOutlinerBlocksEffect (id, _, _) -> id
  | OutlinerToolbarEffect (id, _) -> id
  | ChooseOutlinerAutocompleteEffect (id, _) -> id
  | ConfirmOutlinerDeleteEffect id -> id
  | SaveOutlinerEditingEffect (id, _) -> id
  | CancelOutlinerEditingEffect id -> id
  | OpenAppNodeEffect (id, _) -> id
  | OpenSearchResultEffect (id, _)
  | OpenSearchNodeEffect (id, _) -> id
  | CloseAppNodeEffect (id, _) -> id
  | CloseSearchNodeEffect (id, _) -> id
  | AddRootBlockEffect (id, _) -> id
  | SelectSidebarPageEffect (id, _) -> id
  | ClearSelectedPageEffect id -> id
  | LoadOlderJournalsEffect id -> id
  | LoadFlashcardsEffect id | FlashcardDeckEffect (id, _) -> id
  | ReviewFlashcardEffect (id, _, _) -> id
  | RefreshGraphsEffect id -> id
  | OpenGraphEffect (id, _) -> id
  | UnlockGraphEffect (id, _) -> id
  | CreateGraphEffect (id, _, _, _) -> id
  | DeleteLocalGraphEffect (id, _) -> id
  | SaveSettingsEffect (id, _) -> id
  | ExportGraphDatabaseEffect id -> id
  | OpenExternalURLEffect (id, _) -> id
  | RefreshRuntimeLogEffect (id, _, _, _) -> id
  | CopyRuntimeLogEffect (id, _) -> id
  | ReportErrorEffect (id, _) -> id
  | SignInEffect (id, _) -> id
  | BotsEffect (id, _) | BotsSyncEffect (id, _) | PersistBotDraftEffect (id, _, _) -> id
  | SignOutEffect id -> id

let effect_with_id effects target =
  List.find_opt (fun eff -> effect_id eff = target) effects

let graph_creation_password_invalid_ (current : logseq_model) =
  current.new_graph_encrypted && current.new_graph_password_required
  && (String_kit.is_blank current.new_graph_password
      || current.new_graph_password <> current.new_graph_password_confirmation)

let contains_sign_in_effect_ effects =
  List.exists
    (fun eff ->
      match eff with
      | SignInEffect _ -> true
      | _ -> false)
    effects

let contains_load_older_journals_effect_ effects =
  List.exists
    (fun eff ->
      match eff with
      | LoadOlderJournalsEffect _ -> true
      | _ -> false)
    effects

let load_older_journals_active_ (current : logseq_model) =
  contains_load_older_journals_effect_ current.pending_effects
  || contains_load_older_journals_effect_ current.in_flight_effects

let contains_journal_refresh_effect_ effects =
  List.exists
    (fun eff ->
      match eff with
      | LoadOlderJournalsEffect _ -> true
      | SendTaggedCaptureEffect _ | SendCaptureEffect _ -> true
      | SendTaskEffect _ -> true
      | _ -> false)
    effects

let journal_refresh_active_ (current : logseq_model) =
  contains_journal_refresh_effect_ current.pending_effects
  || contains_journal_refresh_effect_ current.in_flight_effects

let graph_effect_key eff =
  match eff with
  | RefreshGraphsEffect _ -> "refresh"
  | CreateGraphEffect _ -> "create"
  | UnlockGraphEffect _ -> "unlock"
  | DeleteLocalGraphEffect (_, graph_id) -> "delete:" ^ graph_id
  | _ -> ""

let contains_graph_effect_ effects key =
  List.exists (fun eff -> graph_effect_key eff = key) effects

let graph_effect_active_ (current : logseq_model) key =
  contains_graph_effect_ current.pending_effects key
  || contains_graph_effect_ current.in_flight_effects key

let journal_task_field key = function
  | `Assoc fields -> Option.value ~default:`Null (List.assoc_opt key fields)
  | _ -> `Null

let journal_task_retry_available_ (current : logseq_model) =
  current.destination = TasksDestination && current.app_navigation_path = []
  && journal_task_field "error" current.journal_tasks = `Bool true

let outliner_task_selection_ (current : logseq_model) =
  current.outliner_selected_task_block_ids <> []

let journal_tasks_collapsed (current : logseq_model) =
  match current.selected_graph_id, journal_task_field "day" current.journal_tasks with
  | Some graph, `Int day ->
    (match Lui_protocol.String_map.find_opt graph current.journal_task_disclosures with
     | Some (saved_day, sections) when saved_day = day -> sections
     | _ -> [])
  | _ -> []

let set_journal_tasks_collapsed (current : logseq_model) sections =
  match current.selected_graph_id, journal_task_field "day" current.journal_tasks with
  | Some graph, `Int day ->
    {current with journal_task_disclosures =
      if sections = [] then Lui_protocol.String_map.remove graph current.journal_task_disclosures
      else Lui_protocol.String_map.add graph (day, sections) current.journal_task_disclosures}
  | _ -> current

let tasks_view_section = function TasksToday -> "today" | TasksUpcoming -> "upcoming"

let tasks_selection_active current =
  let selecting = function
    | LongPressOutlinerBlockEffect _ -> true
    | EditorOutlinerEventEffect (_, payload) ->
      (match Yojson.Basic.from_string payload with
       | `Assoc fields -> List.assoc_opt "type" fields = Some (`String "toggleBlockSelection")
       | _ | exception Yojson.Json_error _ -> false)
    | _ -> false in
  current.destination = TasksDestination
  && (current.tasks_selection_mode || current.outliner_selected_block_ids <> []
      || List.exists selecting current.pending_effects || List.exists selecting current.in_flight_effects)

let graph_refresh_active_ current = graph_effect_active_ current "refresh"
let graph_create_active_ current = graph_effect_active_ current "create"
let graph_unlock_active_ current = graph_effect_active_ current "unlock"

let graph_delete_active_ current graph_id =
  graph_effect_active_ current ("delete:" ^ graph_id)

let sign_in_active_ (current : logseq_model) =
  contains_sign_in_effect_ current.pending_effects
  || contains_sign_in_effect_ current.in_flight_effects

let change_outliner_text_effect_for_ eff uuid =
  match eff with
  | PasteOutlinerTextEffect (_, effect_uuid, _, _)
  | ChangeOutlinerTextEffect (_, effect_uuid, _, _)
  | ComposeOutlinerTextEffect (_, effect_uuid, _, _) -> effect_uuid = uuid
  | _ -> false

let contains_change_outliner_text_effect_ effects uuid =
  List.exists (fun eff -> change_outliner_text_effect_for_ eff uuid)
    effects

let remove_trailing_outliner_inputs effects uuid =
  let rec drop = function
    | ChangeOutlinerTextEffect (_, id, _, _) :: rest
    | ComposeOutlinerTextEffect (_, id, _, _) :: rest
    | MoveOutlinerCaretEffect (_, id, _) :: rest when id = uuid -> drop rest
    | rest -> rest
  in
  List.rev (drop (List.rev effects))

let remove_trailing_outliner_caret effects uuid =
  let rec drop = function
    | MoveOutlinerCaretEffect (_, id, _) :: rest when id = uuid -> drop rest
    | rest -> rest
  in
  List.rev (drop (List.rev effects))

let change_outliner_text_active_ (current : logseq_model) uuid =
  contains_change_outliner_text_effect_ current.pending_effects uuid
  || contains_change_outliner_text_effect_ current.in_flight_effects uuid

let snapshot_outliner_editing (current : logseq_model) projection =
  match current.outliner_editing with
  | Some editing ->
    if change_outliner_text_active_ current editing.editing_uuid then
      Some editing
    else projection.projection_outliner_editing
  | None -> projection.projection_outliner_editing

let first_flashcard_id flashcards =
  match flashcards with
  | card :: _ -> Some card.flashcard_uuid
  | [] -> None

let journal_section_key (row : outline_row) =
  match row.journal_day with
  | Some day -> Some (string_of_int day)
  | None ->
    (match row.journal_title with
     | Some title -> if String_kit.is_blank title then None else Some title
     | None -> None)

let journal_section_title (row : outline_row) =
  match row.journal_title with
  | Some title ->
    if String_kit.is_blank title then
      match row.journal_day with
      | Some day -> string_of_int day
      | None -> ""
    else title
  | None ->
    (match row.journal_day with
     | Some day -> string_of_int day
     | None -> "")

let refresh_journal_window current_rows projected_rows =
  let oldest_day =
    List.fold_left
      (fun oldest (row : outline_row) ->
        match (oldest, row.journal_day) with
        | Some previous, Some day -> Some (min day previous)
        | None, Some day -> Some day
        | _, None -> oldest)
      None current_rows
  in
  List.filter
    (fun (row : outline_row) ->
      match oldest_day with
      | None -> true
      | Some oldest ->
        (match row.journal_day with
         | None -> true
         | Some day -> day >= oldest))
    projected_rows

let finish_journal_section result start start_index end_index =
  match start with
  | Some (row : outline_row) ->
        {
          block_id = row.row_uuid;
          page_id = row.page_id;
          section_title = journal_section_title row;
          has_divider = result <> [];
          start_index;
          end_index;
        } :: result
  | None -> result

let journal_section_markers rows =
  let rec loop index section_key section_start section_start_index result = function
    | [] -> List.rev (finish_journal_section result section_start section_start_index index)
    | row :: rest ->
      let row_key = journal_section_key row in
      let starts_section =
        match row_key with
        | Some _ -> row_key <> section_key
        | None -> false
      in
      let next_result =
        if starts_section then
          finish_journal_section result section_start section_start_index
            index
        else result
      in
      loop (index + 1)
        (if starts_section then row_key else section_key)
        (if starts_section then Some row else section_start)
        (if starts_section then index else section_start_index)
        next_result rest
  in
  loop 0 None None 0 [] rows

let node_route_by_uuid routes uuid =
  List.find_opt (fun (route : node_projection) -> route.node_uuid = uuid)
    routes

let journal_preview_route (current : logseq_model) uuid =
  let rows = current.journal_outliner_rows in
  let markers = journal_section_markers rows in
  match
    List.find_opt
      (fun (section : journal_section_marker) -> section.page_id = uuid)
      markers
  with
  | Some section ->
    let rows = sub_list section.start_index section.end_index rows in
    Some
      {
        node_uuid = uuid;
        node_page_uuid = uuid;
        node_journal_day = Option.bind (List.nth_opt rows 0) (fun row -> row.journal_day);
        node_title = section.section_title;
        node_breadcrumbs = [];
        node_scroll_target = None;
        node_is_tag = false;
        node_is_property = false;
        node_outliner_rows = rows;
        node_result_views_json = "";
        node_properties_json = "";
        node_related_rows = [];
        node_linked_reference_rows = [];
        node_outliner_editing = None;
        node_outliner_autocomplete = None;
        node_outliner_autocomplete_candidates = [];
        node_outliner_selected_block_ids = [];
        node_outliner_selected_task_block_ids = [];
      }
  | None -> None

let outliner_preview_end_index rows start depth =
  let rec skip remaining rows =
    if remaining = 0 then rows
    else match rows with [] -> [] | _ :: rest -> skip (remaining - 1) rest in
  let rec loop index = function
    | [] -> index
    | row :: rest -> if row.depth <= depth then index else loop (index + 1) rest in
  loop (start + 1) (skip (start + 1) rows)

let row_index rows uuid =
  let rec loop index rows =
    match rows with
    | [] -> None
    | (row : outline_row) :: rest ->
      if row.row_uuid = uuid then Some index else loop (index + 1) rest
  in
  loop 0 rows

let outliner_preview_route (current : logseq_model) uuid =
  let rows = current.outliner_rows in
  match row_index rows uuid with
  | Some index ->
    let row = List.nth rows index in
    let end_index = outliner_preview_end_index rows index row.depth in
    Some
      {
        node_uuid = uuid;
        node_page_uuid = row.page_id;
        node_journal_day = None;
        node_title = row.row_title;
        node_breadcrumbs = row.row_breadcrumbs;
        node_scroll_target = None;
        node_is_tag = false;
        node_is_property = false;
        node_outliner_rows = sub_list index end_index rows;
        node_result_views_json = "";
        node_properties_json = "";
        node_related_rows = [];
        node_linked_reference_rows = [];
        node_outliner_editing = None;
        node_outliner_autocomplete = None;
        node_outliner_autocomplete_candidates = [];
        node_outliner_selected_block_ids = [];
        node_outliner_selected_task_block_ids = [];
      }
  | None -> None

let publish_navigation_preview current uuid =
  match node_route_by_uuid current.node_routes uuid with
  | Some _ -> current
  | None ->
    (match node_route_by_uuid current.app_navigation_previews uuid with
     | Some _ -> current
     | None ->
       (match journal_preview_route current uuid with
        | Some preview ->
          {
            current with
            app_navigation_previews =
              current.app_navigation_previews @ [ preview ];
          }
        | None ->
          (match outliner_preview_route current uuid with
           | Some preview ->
             {
               current with
               app_navigation_previews =
                 current.app_navigation_previews @ [ preview ];
             }
           | None -> current)))

let rec app_node_routes_from (current : logseq_model) path index =
  if index = List.length path then []
  else begin
    let uuid = navigation_route_uuid (List.nth path index) in
    let route =
      match node_route_by_uuid current.node_routes uuid with
      | Some resolved -> Some resolved
      | None -> node_route_by_uuid current.app_navigation_previews uuid
    in
    match route with
    | Some resolved -> resolved :: app_node_routes_from current path (index + 1)
    | None -> []
  end

let app_node_routes current =
  app_node_routes_from current current.app_navigation_path 0

let sidebar_page_in pages uuid =
  List.find_opt (fun (page : sidebar_page) -> page.uuid = uuid) pages

let sidebar_page_by_uuid current uuid =
  match sidebar_page_in current.favorites uuid with
  | Some page -> Some page
  | None -> sidebar_page_in current.recent_pages uuid

let journal_rows_for_page current uuid =
  let rows = current.journal_outliner_rows in
  let markers = journal_section_markers rows in
  match
    List.find_opt
      (fun (marker : journal_section_marker) -> marker.page_id = uuid)
      markers
  with
  | Some marker -> sub_list marker.start_index marker.end_index rows
  | None -> []

let preview_sidebar_page (current : logseq_model) uuid =
  let already_loaded =
    current.selected_page_ready && current.node_routes = []
    && match current.selected_page with
       | Some page -> page.uuid = uuid
       | None -> false
  in
  if already_loaded then current
  else match sidebar_page_by_uuid current uuid with
  | Some page ->
    let rows = journal_rows_for_page current uuid in
    {
      current with
      selected_page = Some page;
      selected_page_journal_day = page.page_journal_day;
      selected_page_ready = rows <> [];
      selected_page_is_tag = false;
      selected_page_is_property = false;
      result_views_json = "";
      properties_json = "";
    related_rows = [];
      linked_reference_rows = [];
      outliner_rows = rows;
      outliner_section_markers = journal_section_markers rows;
    }
  | None -> current

let graph_by_id graphs target =
  List.find_opt (fun (graph : graph) -> graph.id = target) graphs

let task_status_by_id statuses target =
  List.find_opt (fun (status : task_status) -> status.uuid = target) statuses

let available_task_statuses = function
  | [] -> built_in_task_statuses ()
  | catalog -> catalog

let default_task_status statuses =
  let statuses = available_task_statuses statuses in
  match List.find_opt (fun (status : task_status) ->
    status.ident = Some "logseq.property/status.todo") statuses with
  | Some _ as todo -> todo
  | None -> List.nth_opt statuses 0

let clear_task_status (current : logseq_model) =
  {
    current with
    selected_task_status = None;
    composer_task_defaulted = false;
    task_status_picker_open = false;
    composer_task_dates = [];
    composer_task_date_field = None;
  }

let string_vector_contains_ values target = List.mem target values

let graph_local_ (current : logseq_model) graph_id =
  string_vector_contains_ current.local_graph_ids graph_id

let remove_string values target =
  List.filter (fun value -> value <> target) values

let bounded_url_delimiter index fallback = if index < 0 then fallback else index

let string_index_of_opt s sub =
  let n = String.length s in
  let m = String.length sub in
  let rec search i =
    if i + m > n then -1
    else if String.sub s i m = sub then i
    else search (i + 1)
  in
  search 0

let valid_base_url_ value =
  let normalized = String.trim value in
  let prefix_length =
    if String.starts_with ~prefix:"https://" normalized then 8
    else if String.starts_with ~prefix:"http://" normalized then 7
    else 0
  in
  if prefix_length = 0 then false
  else begin
    let remainder =
      String.sub normalized prefix_length
        (String.length normalized - prefix_length)
    in
    let length = String.length remainder in
    let host_end =
      min
        (min
           (bounded_url_delimiter (string_index_of_opt remainder "/") length)
           (bounded_url_delimiter (string_index_of_opt remainder "?") length))
        (bounded_url_delimiter (string_index_of_opt remainder "#") length)
    in
    let host = String.sub remainder 0 host_end in
    String.trim host <> ""
    && not (String_kit.includes normalized ~sub:" ")
    && not (String_kit.includes normalized ~sub:"\n")
    && not (String_kit.includes normalized ~sub:"\r")
  end

let valid_attachment_kind_ kind =
  kind = "files" || kind = "camera" || kind = "photos" || kind = "audio"
  || kind = "quick-photos"

let indexed_outliner_autocomplete_candidates candidates =
  List.mapi
    (fun index (candidate : outliner_autocomplete_candidate) ->
      { candidate with candidate_index = index })
    candidates

let reference_autocomplete_candidates (current : logseq_model) =
  match current.outliner_autocomplete with
  | Some _ ->
    current.outliner_autocomplete_candidates
  | _ -> []

let stale_autocomplete_snapshot (current : logseq_model) projection =
  match current.outliner_editing with
  | Some editing when change_outliner_text_active_ current editing.editing_uuid ->
    current.outliner_editing <> projection.projection_outliner_editing
  | _ -> false

let snapshot_autocomplete_candidates (current : logseq_model) projection =
  if stale_autocomplete_snapshot current projection then
    reference_autocomplete_candidates current
  else indexed_outliner_autocomplete_candidates
    projection.projection_outliner_autocomplete_candidates

let snapshot_autocomplete (current : logseq_model) projection =
  if stale_autocomplete_snapshot current projection then current.outliner_autocomplete
  else projection.projection_outliner_autocomplete

let valid_authentication_state_ state =
  state = "restoring" || state = "signedOut" || state = "signingIn"
  || state = "signedIn" || state = "signingOut"

let normalize_dark_theme = function "solarized" -> "solarized" | _ -> "black"

let current_settings (current : logseq_model) =
  {
    appearance = current.appearance;
    dark_theme = current.dark_theme;
    language = current.language;
    system_language = Some current.system_language;
    spell_check = current.spell_check;
    auto_correction = current.auto_correction;
    (* Preserve the legacy preference field for native settings round trips. *)
    sidebar_tabs = [ "journals"; "graphs"; "flashcards" ];
    base_url = String.trim current.base_url;
    version = current.version;
    revision = current.revision;
  }

let active_page (current : logseq_model) =
  let routes = if current.search_open then
    app_node_routes_from current current.search_navigation_path 0
    else app_node_routes current in
  match last_opt routes with
  | Some route ->
    Some { uuid = route.node_page_uuid; title = route.node_title; page_journal_day = route.node_journal_day }
  | None when current.destination = JournalsDestination || current.search_open ->
    current.selected_page
  | None -> None

let node_permission (current : logseq_model) uuid permission =
  let raw = match List.find_opt (fun (route : node_projection) -> route.node_uuid = uuid) current.node_routes with
    | Some route -> route.node_properties_json
    | None -> if Option.fold ~none:false ~some:(fun (page : sidebar_page) -> page.uuid = uuid) current.selected_page
      then current.properties_json else "" in
  match (try Yojson.Basic.from_string raw with _ -> `Null) with
  | `Assoc fields when List.assoc_opt "ownerUuid" fields = Some (`String uuid) ->
    List.assoc_opt permission fields <> Some (`Bool false)
  | _ -> true

let active_delete_target (current : logseq_model) =
  let path = if current.search_open then current.search_navigation_path else current.app_navigation_path in
  match last_opt path with
  | None -> Option.bind (active_page current) (fun page ->
    if node_permission current page.uuid "canDelete" then Some (PageToDelete page) else None)
  | Some requested ->
    let uuid = navigation_route_uuid requested in
    (* The displayed stack can lag behind a new route request. *)
    match last_opt (app_node_routes_from current path 0) with
    | Some route when route.node_uuid = uuid && node_permission current uuid "canDelete" ->
      let node = { uuid; title = route.node_title; page_journal_day = route.node_journal_day } in
      if uuid = route.node_page_uuid then Some (PageToDelete node)
      else if current.applied_server_t <> None then Some (BlockToDelete node)
      else None
    | _ -> None
let node_can_set_tags current uuid = node_permission current uuid "canAdd"

let page_is_favorite_ (current : logseq_model) uuid =
  List.exists (fun (page : sidebar_page) -> page.uuid = uuid)
    current.favorites

let page_share_text (page : sidebar_page) rows =
  let lines =
    List.fold_left
      (fun lines (row : outline_row) ->
        let title = String.trim row.row_title in
        if title = "" then lines else lines @ [ "- " ^ title ])
      [ page.title ] rows
  in
  String.concat "\n" lines

let page_share_asset_paths rows =
  List.fold_left
    (fun paths (row : outline_row) ->
      match row.local_path with
      | Some path ->
        if
          row.is_asset && path <> ""
          && not (string_vector_contains_ paths path)
        then paths @ [ path ]
        else paths
      | None -> paths)
    [] rows

let cancels_outliner_autosave = function
  | OutlinerToolbarEffect (_, action) ->
    (* Movement and media actions retain the draft without committing it. *)
    List.mem action [ "hideKeyboard"; "tag"; "pageReference"; "delete" ]
  | PasteOutlinerTextEffect _ | EditorOutlinerEventEffect _
  | ChangeOutlinerTextEffect _ | ComposeOutlinerTextEffect _ | ReturnOutlinerEditorEffect _
  | BackspaceOutlinerEditorEffect _ | TapOutlinerBlockEffect _
  | ToggleOutlinerCollapsedEffect _ | LongPressOutlinerBlockEffect _
  | DropOutlinerBlocksEffect _
  | ConfirmOutlinerDeleteEffect _
  | ChooseOutlinerAutocompleteEffect _ | CancelOutlinerEditingEffect _
  | SetOutlinerTaskStatusEffect _ | SetOutlinerTaskPriorityEffect _ | SelectSidebarPageEffect _
  | ClearSelectedPageEffect _ | OpenAppNodeEffect _ | CloseAppNodeEffect _
  | OpenSearchNodeEffect _ | CloseSearchNodeEffect _ | OpenSearchResultEffect _
  | OpenGraphEffect _ | DeleteLocalGraphEffect _ | SignOutEffect _ -> true
  | _ -> false

let cancel_outliner_autosave current =
  { current with pending_effects = List.filter (function
      | SaveOutlinerEditingEffect _ -> false
      | _ -> true) current.pending_effects }

let enqueue_effect (current : logseq_model) eff =
  let current = if cancels_outliner_autosave eff then cancel_outliner_autosave current else current in
  {
    current with
    pending_effects = current.pending_effects @ [ eff ];
    next_effect_id = current.next_effect_id + 1;
    effect_error = None;
  }

let open_task_date_editor current targets editing field =
  match current.selected_graph_id, targets with
  | Some graph, owner :: _ ->
    let key = "task-dates." ^ string_of_int current.next_effect_id in
    let payload = Yojson.Basic.to_string (`Assoc ["key", `String key; "mode", `String "taskDates";
      "graphId", `String graph; "ownerUuid", `String owner; "attr", `String "logseq.property/scheduled";
      "targets", `List (List.map (fun uuid -> `String uuid) targets)]) in
    let editor = {task_date_key = key; task_date_graph = graph; task_date_targets = targets;
      task_date_editing = editing; task_date_field = field} in
    enqueue_effect {current with task_date_editor = Some editor}
      (LoadPropertyValuesEffect (current.next_effect_id, key, payload))
  | _ -> current

let cancel_outliner_editing (current : logseq_model) =
  let current = { (cancel_outliner_autosave current) with outliner_edit_scope = None } in
  match current.outliner_editing with
  | Some _ ->
    let updated =
      {
        current with
        outliner_editing = None;
        outliner_autocomplete = None;
        outliner_autocomplete_candidates = [];
      }
    in
    let id = updated.next_effect_id in
    {
      updated with
      pending_effects = updated.pending_effects @ [ CancelOutlinerEditingEffect id ];
      next_effect_id = id + 1;
      effect_error = None;
    }
  | None -> current

let settle_hidden_task_editor ?(remount = false) current =
  let options = current.tasks_view in
  match current.destination, current.outliner_edit_scope with
  | TasksDestination, Some (scope, uuid) when scope = "journal-task." ^ uuid ->
    let visible = Journal_task_dates.task_is_visible current.journal_tasks
      ~section:(tasks_view_section options.tab) ~collapsed:(journal_tasks_collapsed current)
      ~group_by_page:options.group_by_page ~show_completed:options.show_completed
      ~show_past:options.show_past uuid in
    if remount || not visible then begin
      let updated = { (cancel_outliner_editing current) with task_date_editor = None } in
      (* An edit tap may still be queued when its row is removed from the Tasks list. *)
      if current.outliner_editing = None then
        enqueue_effect updated (CancelOutlinerEditingEffect updated.next_effect_id)
      else updated
    end
    else current
  | _ -> current

let back_app_navigation (current : logseq_model) requested =
  if requested = 0 then
    (* System back below the last pushed route: settle transient state
       instead — leave editing/selection and return pane destinations to
       journals. *)
    if
      current.destination = JournalsDestination
      && current.outliner_selected_block_ids = []
      && current.outliner_editing = None
    then current
    else
      {
        (cancel_outliner_editing current) with
        outliner_selected_block_ids = [];
        outliner_selected_task_block_ids = [];
        destination = (if current.app_navigation_path = [] then JournalsDestination else current.destination);
      }
  else
    let rec loop remaining updated =
    if remaining = 0 then updated
    else begin
      let path = updated.app_navigation_path in
      let uuid = navigation_route_uuid (List.nth path (List.length path - 1)) in
      let popped =
        {
          (cancel_outliner_editing updated) with
          app_navigation_path = pop_route path;
          app_navigation_previews =
            remove_node_projection updated.app_navigation_previews uuid;
        }
      in
      let id = popped.next_effect_id in
      loop (remaining - 1)
        {
          popped with
          pending_effects =
            popped.pending_effects @ [ CloseAppNodeEffect (id, uuid) ];
          next_effect_id = id + 1;
          effect_error = None;
        }
    end
  in
  loop
    (min (max requested 0) (List.length current.app_navigation_path))
    current

let return_to_app_root current =
  back_app_navigation current (List.length current.app_navigation_path)

let back_search_navigation current requested =
  let rec loop remaining updated =
    if remaining = 0 then updated
    else begin
      let path = updated.search_navigation_path in
      let uuid = navigation_route_uuid (List.nth path (List.length path - 1)) in
      let popped =
        {
          (cancel_outliner_editing updated) with
          search_navigation_path = pop_route path;
        }
      in
      let id = popped.next_effect_id in
      loop (remaining - 1)
        {
          popped with
          pending_effects =
            popped.pending_effects @ [ CloseSearchNodeEffect (id, uuid) ];
          next_effect_id = id + 1;
          effect_error = None;
        }
    end
  in
  loop
    (min (max requested 0) (List.length current.search_navigation_path))
    current

let rollback_navigation_effect (current : logseq_model) eff =
  match eff with
  | OpenAppNodeEffect (_, uuid) ->
    {
      current with
      app_navigation_path =
        resolve_route current.app_navigation_path (NodeRoute uuid) false;
      app_navigation_previews =
        remove_node_projection current.app_navigation_previews uuid;
    }
  | OpenSearchResultEffect (_, uuid)
  | OpenSearchNodeEffect (_, uuid) ->
    {
      current with
      search_navigation_path =
        resolve_route current.search_navigation_path (NodeRoute uuid) false;
    }
  | CloseAppNodeEffect (_, uuid) ->
    {
      current with
      app_navigation_path =
        request_route current.app_navigation_path (NodeRoute uuid);
    }
  | CloseSearchNodeEffect (_, uuid) ->
    {
      current with
      search_navigation_path =
        request_route current.search_navigation_path (NodeRoute uuid);
    }
  | SelectSidebarPageEffect _ -> { current with sidebar_open = true }
  | OpenGraphEffect _ -> { current with graph_loading = false }
  | _ -> current

let composer_for_graph (current : logseq_model) graph_id =
  if current.selected_graph_id = graph_id then current
  else {current with composer_tags = []; composer_tag_choices = [];
    composer_tags_open = false; composer_tags_loading = false;
    composer_reference_query = None; composer_reference_candidates = []}

let resolve_failed_effect (current : logseq_model) eff message =
  match eff with
  | SignInEffect _ ->
    {current with authentication_state = "signedOut";
      authentication_form = {current.authentication_form with pending = None;
        error = Some "Could not connect. Check your connection and try again."}}
  | RefreshGraphsEffect _ ->
    { current with sync_state = FailedState message }
  | CreateGraphEffect _ when String.ends_with ~suffix:E2ee_keyring.password_required_message message ->
    { current with new_graph_password_required = true }
  | LoadComposerTagsEffect (_, graph_id) ->
    if graph_id <> current.selected_graph_id then current
    else {current with composer_tags_open = false; composer_tags_loading = false}
  | SendTaggedCaptureEffect (_, capture) ->
    if capture.capture_graph_id <> current.selected_graph_id then current
    else {current with capture_confirmation = None;
      composer_draft = (if current.composer_draft = "" then capture.capture_text else current.composer_draft);
      composer_tags = (if current.composer_tags = [] then capture.capture_tags else current.composer_tags);
      composer_task_dates = (if current.composer_draft = "" && current.composer_task_dates = [] then capture.capture_dates
        else current.composer_task_dates)}
  | SendCaptureEffect _ | SendTaskEffect _ ->
    { current with capture_confirmation = None }
  | SendAssetEffect (_, asset, tags, graph_id) ->
    if graph_id <> current.selected_graph_id then current else
    let current = { current with composer_tags = (if current.composer_tags = [] then tags else current.composer_tags) } in
    let current = { current with capture_confirmation = None } in
    if List.exists (fun (candidate : composer_asset) -> candidate.uuid = asset.uuid) current.composer_assets then current
    else { current with composer_assets = current.composer_assets @ [asset] }
  | _ -> rollback_navigation_effect current eff

let search_query_ready query = String.trim query <> ""

let resolve_successful_effect (current : logseq_model) eff message =
  match eff with
  | DeleteBlockEffect (_, uuid, _) ->
    let path = if current.search_open then current.search_navigation_path else current.app_navigation_path in
    if Option.map navigation_route_uuid (last_opt path) <> Some uuid then current
    else if current.search_open then back_search_navigation current 1
    else back_app_navigation current 1
  | MaintainSearchIndexEffect (_, graph_id) ->
    let ready = try
      let open Yojson.Basic.Util in
      Yojson.Basic.from_string message |> member "result" |> member "searchIndexReady" = `Bool true
      with _ -> false in
    let searching = function SearchNodesEffect _ | LoadSearchPageEffect _ -> true | _ -> false in
    if ready && current.selected_graph_id = Some graph_id
       && search_query_ready current.search_query
       && not (List.exists searching (current.pending_effects @ current.in_flight_effects))
    then enqueue_effect current (SearchNodesEffect (current.next_effect_id, current.search_query))
    else current
  | SendTaggedCaptureEffect (id, _) | SendCaptureEffect (id, _) | SendTaskEffect (id, _, _) ->
    { current with capture_confirmation = Some id }
  | SendAssetEffect (id, asset, _, graph_id) ->
    if graph_id <> current.selected_graph_id then current else
    {
      current with
      capture_confirmation = Some id;
      composer_assets =
        List.filter
          (fun (candidate : composer_asset) -> candidate.uuid <> asset.uuid)
          current.composer_assets;
    }
  | SignInEffect _ ->
    let form, next, signed_in = Auth_flow.complete current.authentication_form message in
    let updated = {current with authentication_form = form;
      authentication_state = (if signed_in then "signedIn" else current.authentication_state);
      authentication_error = None} in
    (match next with None -> updated
     | Some payload -> enqueue_effect updated (SignInEffect (updated.next_effect_id, payload)))
  | OpenGraphEffect (_, graph_id) ->
    let current = composer_for_graph current (Some graph_id) in
    (match graph_by_id current.graphs graph_id with
     | Some selected ->
       {
         current with
         destination = JournalsDestination;
         graph_loading = false;
         selected_graph_id = Some graph_id;
         selected_graph = Some selected.name;
         journal_tasks = (if current.selected_graph_id = Some graph_id then current.journal_tasks else `Null);
         recent_graph_ids = graph_id :: remove_string current.recent_graph_ids graph_id;
            }
     | None ->
       { current with destination = JournalsDestination; graph_loading = false })
  | UnlockGraphEffect _ ->
    { current with graph_password_open = false; graph_password = "" }
  | CreateGraphEffect _ ->
    {
      current with
      destination = JournalsDestination;
      create_graph_open = false;
      new_graph_name = "";
      new_graph_password = "";
      new_graph_password_confirmation = "";
      new_graph_password_required = false;
    }
  | DeleteLocalGraphEffect (_, graph_id) ->
    let deleting_selected =
      match current.selected_graph_id with
      | Some selected_id -> selected_id = graph_id
      | None -> false
    in
    {
      current with
      local_graph_ids = remove_string current.local_graph_ids graph_id;
      selected_graph_id =
        (if deleting_selected then None else current.selected_graph_id);
      selected_graph =
        (if deleting_selected then None else current.selected_graph);
      journal_tasks = (if deleting_selected then `Null else current.journal_tasks);
      journal_task_disclosures = Lui_protocol.String_map.remove graph_id current.journal_task_disclosures;
    }
  | SignOutEffect _ ->
    {
      current with
      authentication_state = "signedOut";
      bots = Bot_chat.empty;
      authentication_error = None;
      settings_open = false;
      runtime_log_open = false;
      graphs =
        List.filter
          (fun (entry : graph) -> graph_local_ current entry.id)
          current.graphs;
    }
  | _ -> current


let enqueue_open_graph (current : logseq_model) graph_id =
  let loading = { current with graph_loading = true } in
  let id = loading.next_effect_id in
  enqueue_effect loading (OpenGraphEffect (id, graph_id))

let persist_settings_change current updated =
  if current_settings current = current_settings updated then updated
  else begin
    let id = updated.next_effect_id in
    enqueue_effect updated (SaveSettingsEffect (id, current_settings updated))
  end

let enqueue_close_search_effects current path =
  let rec loop index updated =
    if index < 0 then updated
    else begin
      let uuid = navigation_route_uuid (List.nth path index) in
      let id = updated.next_effect_id in
      loop (index - 1)
        (enqueue_effect updated (CloseSearchNodeEffect (id, uuid)))
    end
  in
  loop (List.length path - 1) current

let update_editing (current : logseq_model) uuid title caret =
  match current.outliner_editing with
  | Some editing ->
    if editing.editing_uuid = uuid then
      {
        current with
        outliner_editing =
          Some { editing with editing_title = title; caret_utf16_offset = caret };
      }
    else current
  | None -> current

let contains_row_ rows uuid =
  match row_index rows uuid with
  | Some _ -> true
  | None -> false

let splice_start rows (splice : outline_row_splice) =
  match splice.after_block_id with
  | Some uuid ->
    (match row_index rows uuid with
     | Some index -> Some (index + 1)
     | None ->
       (match splice.before_block_id with
        | Some before_uuid -> row_index rows before_uuid
        | None -> splice.splice_start))
  | None ->
    (match splice.before_block_id with
     | Some uuid -> row_index rows uuid
     | None -> splice.splice_start)

let apply_row_splice rows (splice : outline_row_splice) =
  match splice_start rows splice with
  | None -> rows
  | Some requested_start ->
    let start = min (max requested_start 0) (List.length rows) in
    let delete_end =
      min (start + max splice.delete_count 0) (List.length rows)
    in
    let inserted = splice.splice_rows in
    let prefix =
      sub_list 0 start rows
      |> List.filter (fun (row : outline_row) ->
             not (contains_row_ inserted row.row_uuid))
    in
    let suffix =
      sub_list delete_end (List.length rows) rows
      |> List.filter (fun (row : outline_row) ->
             not (contains_row_ inserted row.row_uuid))
    in
    prefix @ inserted @ suffix

let apply_row_splices rows splices =
  List.fold_left apply_row_splice rows splices

let merge_row_replacements rows replacements =
  List.map
    (fun (row : outline_row) ->
      match row_index replacements row.row_uuid with
      | Some index -> List.nth replacements index
      | None -> row)
    rows

let remove_search_effects effects =
  List.filter
    (fun eff ->
      match eff with
      | SearchNodesEffect _ | LoadSearchPageEffect _ -> false
      | _ -> true)
    effects

let composer_edit_caret previous next =
  let previous_length = String.length previous and next_length = String.length next in
  let rec common_prefix index =
    if index < previous_length && index < next_length && previous.[index] = next.[index]
    then common_prefix (index + 1) else index in
  let prefix = common_prefix 0 in
  let rec common_suffix index =
    if index < previous_length - prefix && index < next_length - prefix
       && previous.[previous_length - 1 - index] = next.[next_length - 1 - index]
    then common_suffix (index + 1) else index in
  let rec char_boundary index =
    if index < next_length && Char.code next.[index] land 0xC0 = 0x80
    then char_boundary (index + 1) else index in
  let caret = char_boundary (next_length - common_suffix 0) in
  prefix, Outliner_state.utf16_length (String.sub next 0 caret)

let composer_reference_request active previous draft =
  let edit_start, caret = composer_edit_caret previous draft in
  match Outliner_state.autocomplete_for draft caret with
  | Some { Outliner_state.kind = Node; query } ->
    let caret_byte = Outliner_state.byte_index_of_utf16 draft caret in
    let typed = Option.exists (fun start -> start + 2 > edit_start)
      (Outliner_state.last_substring (String.sub draft 0 caret_byte) "[[") in
    if active = None && not typed then None else Some (query, caret)
  | _ -> None

let remove_composer_draft_effects effects =
  List.filter
    (fun eff ->
      match eff with
      | PersistComposerDraftEffect _ -> false
      | _ -> true)
    effects

let remove_effect effects target =
  List.filter (fun eff -> effect_id eff <> target) effects

let editing_sync_state (current : logseq_model) =
  match current.sync_state with
  | OfflineState -> OfflineState
  | FailedState reason -> FailedState reason
  | _ -> SyncingState

let composer_tag_selection tags =
  let existing, created = List.partition (fun (tag : sidebar_page) -> not (String.starts_with ~prefix:"new:" tag.uuid)) tags in
  `Assoc ["selectedValues", `List (List.map (fun (tag : sidebar_page) -> `String tag.uuid) existing);
    "newValues", `List (List.map (fun (tag : sidebar_page) -> `String tag.title) created)]

let ui_session (current : logseq_model) =
  {
    graph_id = current.selected_graph_id;
    recent_graph_ids = current.recent_graph_ids;
    destination = current.destination;
    assets =
      List.fold_left
        (fun assets eff ->
          match eff with
          | SendAssetEffect (_, asset, _, graph_id)
            when graph_id = current.selected_graph_id && not (List.exists (fun (candidate : composer_asset) -> candidate.uuid = asset.uuid) assets) ->
            assets @ [asset]
          | _ -> assets)
        current.composer_assets
        (current.in_flight_effects @ current.pending_effects);
    composer_tags = current.composer_tags;
    composer_expanded = current.composer_expanded;
    search_open = current.search_open;
    query = current.search_query;
    app_path = current.app_navigation_path;
    search_path = current.search_navigation_path;
    selected_page_id =
      (match current.selected_page with
       | Some page -> Some page.uuid
       | None -> None);
    settings_open = current.settings_open;
    tasks_view = Some current.tasks_view;
    notifications_recent_only = current.notifications_recent_only;
    read_notifications = current.read_notifications;
    recent_reactions = current.recent_reactions;
  }

let restore_ui_session (current : logseq_model) (session : ui_session) =
  let current = {current with notifications_recent_only = session.notifications_recent_only;
    read_notifications = session.read_notifications;
    recent_reactions = session.recent_reactions; reaction_picker = None} in
  let current = match session.tasks_view with
    | None -> current
    | Some preferences -> { current with tasks_view = { preferences with tab = current.tasks_view.tab } } in
  if session.graph_id = None || session.graph_id <> current.selected_graph_id then current
  else
    { current with
      recent_graph_ids = session.recent_graph_ids;
      composer_assets = session.assets;
      composer_tags = session.composer_tags;
      destination = JournalsDestination;
      selected_page = None;
      selected_page_journal_day = None;
      selected_page_is_tag = false;
      selected_page_is_property = false;
      composer_expanded = false;
      composer_autofocus = false;
      search_open = false;
      search_query = "";
      search_loading = false;
      search_loading_more = false;
      app_navigation_path = [];
      app_navigation_previews = [];
      search_navigation_path = [];
      settings_open = false }

let hydrate_rows content rows =
  if content = [] then rows else
  let by_id = Hashtbl.create (List.length content) in
  List.iter (fun (row : outline_row) -> Hashtbl.replace by_id row.row_uuid row) content;
  List.map (fun (row : outline_row) ->
    match Hashtbl.find_opt by_id row.row_uuid with
    | None -> row
    | Some value -> { value with depth = row.depth; has_children = row.has_children;
        is_collapsed = row.is_collapsed; opens_as_page = row.opens_as_page;
        (* Body hydration can omit ancestry already supplied by a reference projection. *)
        row_breadcrumbs = (if value.row_breadcrumbs = [] then row.row_breadcrumbs else value.row_breadcrumbs);
        row_breadcrumb = (if value.row_breadcrumb = "" then row.row_breadcrumb else value.row_breadcrumb) }) rows

let retain_shell_contents previous rows =
  let by_id = Hashtbl.create (List.length previous) in
  List.iter (fun (row : outline_row) -> Hashtbl.replace by_id row.row_uuid row) previous;
  List.map (fun (row : outline_row) ->
    if row.row_loaded then row else
      match Hashtbl.find_opt by_id row.row_uuid with
      | None -> row
      | Some cached -> { cached with row_loaded = false;
          row_cached = cached.row_loaded || cached.row_cached; depth = row.depth;
          has_children = row.has_children; is_collapsed = row.is_collapsed;
          opens_as_page = row.opens_as_page; page_id = row.page_id;
          journal_title = row.journal_title; journal_day = row.journal_day }) rows

let wide_content_breakpoint = 600

let sidebar_after_navigation current =
  current.sidebar_open && current.viewport_width >= wide_content_breakpoint

let pdf_fields payload = try match Yojson.Basic.from_string payload with
  | `Assoc fields -> fields | _ -> [] with Yojson.Json_error _ -> []

let pdf_string fields key = match List.assoc_opt key fields with Some (`String value) -> value | _ -> ""

let pdf_request current fields =
  match current.pdf_workspace with
  | None -> current
  | Some workspace ->
    let identity = pdf_fields workspace in
    let fields = List.filter (fun (key, _) -> key <> "graphId" && key <> "assetUuid") fields in
    let payload = Yojson.Basic.to_string (`Assoc
      (["graphId", `String (pdf_string identity "graphId");
        "assetUuid", `String (pdf_string identity "assetUuid")] @ fields)) in
    enqueue_effect current (PdfAnnotationEffect (current.next_effect_id, payload))

let pdf_merge workspace fields =
  Yojson.Basic.to_string (`Assoc (fields @ List.filter
    (fun (key, _) -> not (List.mem_assoc key fields)) (pdf_fields workspace)))

let collaboration_field key = function
  | `Assoc fields -> Option.value ~default:`Null (List.assoc_opt key fields)
  | _ -> `Null

let collaboration_string key json = match collaboration_field key json with
  | `String value -> value | _ -> ""

let recent_reaction_ids (current : logseq_model) =
  let account = collaboration_string "account" current.collaboration in
  Option.value ~default:[] (List.assoc_opt account current.recent_reactions)

let all_notification_items (current : logseq_model) =
  match collaboration_field "inbox" current.collaboration with
  | `List values -> values
  | _ -> []

let notification_items current =
  let months = if current.notifications_recent_only then 1 else Collaboration.inbox_max_months in
  let since = Collaboration.inbox_cutoff months in
  List.filter (fun item -> match collaboration_field "createdAt" item with
    | `Int time -> time >= since | _ -> false) (all_notification_items current)

let notification_scope (current : logseq_model) =
  match collaboration_field "account" current.collaboration, current.selected_graph_id with
  | `String actor, Some graph -> Some (actor ^ "/" ^ graph)
  | _ -> None

let notification_read (current : logseq_model) id =
  match notification_scope current with
  | Some scope -> List.mem id (Option.value ~default:[] (List.assoc_opt scope current.read_notifications))
  | None -> false

module Notification_ids = Set.Make (String)

let notification_count current =
  let read = match notification_scope current with
    | Some scope -> Option.value ~default:[] (List.assoc_opt scope current.read_notifications)
    | None -> [] in
  let read = Notification_ids.of_list read in
  List.fold_left (fun count item ->
    if Notification_ids.mem (collaboration_string "id" item) read then count else count + 1)
    0 (notification_items current)

let mark_notifications current ids =
  match notification_scope current with
  | Some scope ->
    let existing = Option.value ~default:[] (List.assoc_opt scope current.read_notifications) in
    let live = Notification_ids.of_list (List.map (collaboration_string "id") (all_notification_items current)) in
    let values = Notification_ids.inter live (Notification_ids.of_list (ids @ existing))
      |> Notification_ids.elements in
    {current with read_notifications = (scope, values) :: List.take 29 (List.remove_assoc scope current.read_notifications)}
  | None -> current

let collaboration_request current target action fields =
  match current.selected_graph_id with
  | Some graph when target <> "" && notification_scope current <> None ->
    let payload = Yojson.Basic.to_string (`Assoc (["graphId", `String graph;
      "target", `String target; "action", `String action] @ fields)) in
    enqueue_effect current (CollaborationEffect (current.next_effect_id, payload))
  | _ -> current

let posting_comment current =
  List.exists (function
    | CollaborationEffect (_, payload) -> pdf_string (pdf_fields payload) "action" = "comment"
    | _ -> false) (current.pending_effects @ current.in_flight_effects)

let saving_push_preferences current =
  List.exists (function PushPreferenceEffect _ -> true | _ -> false)
    (current.pending_effects @ current.in_flight_effects)

let visible_bot_route current =
  match current.bots.page with
  | (Bot_chat.Main _ | Bot_chat.Thread _) as page
    when current.destination = BotsDestination && current.authentication_state = "signedIn" ->
    Bot_chat.route page
  | _ -> ""

let visible_devin_thread current =
  match current.bots.page with
  | Bot_chat.Thread _ as page when current.authentication_state = "signedIn"
      && current.destination = BotsDestination && not current.sidebar_open
      && (Bot_store.string "agent" (Bot_chat.session current.bots) = "devin"
        || List.mem (`String "devin") (Bot_store.list "participants" current.bots.view)) ->
    Some (Bot_chat.route page)
  | _ -> None

let rec update (current : logseq_model) action =
  match action with
  | OpenPdf (uuid, title, path) ->
    (match current.selected_graph_id with
     | Some graph_id when uuid <> "" ->
       let workspace = Yojson.Basic.to_string (`Assoc ["assetUuid", `String uuid;
         "graphId", `String graph_id; "title", `String title; "path", `String path;
         "highlights", `List []; "page", `Int 1; "loading", `Bool true]) in
       pdf_request {current with pdf_workspace = Some workspace; sidebar_open = false}
         ["action", `String "load"]
     | _ -> current)
  | PdfWorkspaceEvent payload ->
    let fields = pdf_fields payload in
    let stale = match current.pdf_workspace with
      | Some workspace -> let identity = pdf_fields workspace in
        List.exists (fun key -> List.mem_assoc key fields && pdf_string fields key <> pdf_string identity key)
          ["graphId"; "assetUuid"]
      | None -> false in
    if stale then current else (match pdf_string fields "action" with
     | "open" -> update current (OpenPdf (pdf_string fields "uuid", pdf_string fields "title", pdf_string fields "path"))
     | "open-annotation" ->
       let reference = match List.assoc_opt "annotation" fields with Some (`Assoc fields) -> fields | _ -> [] in
       let asset = pdf_string reference "assetUuid" in
       let page = match List.assoc_opt "page" reference with Some (`Int page) -> page | _ -> 0 in
       if asset = "" || page < 1 then current else
       let path = Option.bind (List.find_opt (fun (row : outline_row) -> row.row_uuid = asset) current.outliner_rows)
         (fun row -> row.local_path) |> Option.value ~default:"" in
       let opened = update current (OpenPdf (asset, pdf_string reference "assetTitle", path)) in
       {opened with pdf_workspace = Option.map (fun workspace -> pdf_merge workspace
         ["targetPage", `Int page; "targetAnnotation", `String (pdf_string reference "id");
          "navigationToken", `Int current.next_effect_id]) opened.pdf_workspace}
     | "close" -> {(pdf_request current ["action", `String "close"]) with pdf_workspace = None}
     | "set-fullscreen" ->
       (match List.assoc_opt "fullScreen" fields with
        | Some (`Bool _ as full_screen) -> {current with pdf_workspace =
            Option.map (fun workspace -> pdf_merge workspace ["fullScreen", full_screen]) current.pdf_workspace}
        | _ -> current)
     | "open-annotations" -> (match current.pdf_workspace with
         | Some workspace -> update {current with pdf_workspace = Some (pdf_merge workspace ["fullScreen", `Bool false])}
             (RequestAppNode (pdf_string (pdf_fields workspace) "assetUuid"))
         | None -> current)
     | "open-note" when current.pdf_workspace <> None -> update current (RequestAppNode (pdf_string fields "id"))
     | "save" | "delete" | "recolor" | "visit" | "load" -> pdf_request current fields
     | _ -> current)
  | FlashcardDeckAction payload ->
    enqueue_effect current (FlashcardDeckEffect (current.next_effect_id, payload))
  | ReceiveResultRows (key, rows, icons) ->
    let prefix = Option.value ~default:"local" current.selected_graph_id ^ ":rows:" in
    {current with result_row_windows = sub_list 0 8
      ((key, rows) :: List.remove_assoc key current.result_row_windows);
      node_icons = (if String.starts_with ~prefix key then
        Lui_protocol.String_map.union (fun _ _ newer -> Some newer) current.node_icons icons else current.node_icons)}
  | LoadResultRows (key, payload) ->
    enqueue_effect {current with result_view_feedback = List.filter (fun (id, _, _) -> id <> key) current.result_view_feedback}
      (LoadResultRowsEffect (current.next_effect_id, key, payload))
  | ReceivePropertyValues (key, values) ->
    {current with property_value_catalogs = sub_list 0 8
      ((key, values) :: List.remove_assoc key current.property_value_catalogs)}
  | LoadPropertyValues (key, payload) ->
    enqueue_effect current (LoadPropertyValuesEffect (current.next_effect_id, key, payload))
  | CloseTaskDates -> {current with task_date_editor = None}
  | OpenSelectedTaskDate field ->
    if outliner_task_selection_ current && (field = "scheduled" || field = "deadline") then
      open_task_date_editor current current.outliner_selected_task_block_ids None field
    else current
  | OpenBlockTaskDate (uuid, field) ->
    let editing = match current.outliner_editing with
      | Some editing when editing.editing_uuid = uuid -> Some uuid
      | _ -> None in
    if field = "scheduled" || field = "deadline" then open_task_date_editor current [uuid] editing field
    else current
  | ToggleJournalTaskSection _ when tasks_selection_active current -> current
  | ToggleJournalTaskSection section ->
    let collapsed = journal_tasks_collapsed current in
    let updated = set_journal_tasks_collapsed current
      (if List.mem section collapsed then List.filter ((<>) section) collapsed
       else section :: collapsed) in
    settle_hidden_task_editor updated
  | RetryJournalTasks ->
    let key = "journal-tasks.refresh" in
    let running = List.exists (function NodePropertyEffect (_, id, _) -> id = key | _ -> false)
      (current.pending_effects @ current.in_flight_effects) in
    (match current.selected_graph_id with
     | Some graph when not running && journal_task_retry_available_ current ->
       let payload = Yojson.Basic.to_string (`Assoc ["action", `String "refreshJournalTasks";
         "graphId", `String graph; "day", journal_task_field "day" current.journal_tasks]) in
       update current (SubmitNodeProperty (key, payload))
     | _ -> current)
  | SubmitNodeProperty (uuid, payload) ->
    enqueue_effect {current with result_view_feedback = List.filter (fun (view, _, _) -> view <> uuid) current.result_view_feedback}
      (NodePropertyEffect (current.next_effect_id, uuid, payload))
  | SubmitResultView (uuid, payload) ->
    enqueue_effect {current with result_view_feedback = List.filter (fun (view, _, _) -> view <> uuid) current.result_view_feedback}
      (ResultViewEffect (current.next_effect_id, uuid, payload))
  | SaveUISession ->
    enqueue_effect current
      (PersistUISessionEffect (current.next_effect_id, ui_session current))
  | RestoreUISession session -> restore_ui_session current session
  | SelectGraph graph_name ->
    { current with selected_graph = Some graph_name }
  | BeginSync -> { current with sync_state = SyncingState }
  | SyncSucceeded -> { current with sync_state = SyncedState }
  | SyncFailed reason -> { current with sync_state = FailedState reason }
  | OpenSearch -> { current with search_open = true }
  | EnsureOutlinerRows ids ->
    let requested = Hashtbl.create 32 in
    List.iter (function HydrateOutlinerRowsEffect (_, ids) ->
      List.iter (fun id -> Hashtbl.replace requested id ()) ids | _ -> ())
      (current.pending_effects @ current.in_flight_effects);
    let ids = List.filter (fun id ->
      if Hashtbl.mem requested id then false
      else (Hashtbl.add requested id (); true)) ids in
    if ids = [] then current
    else enqueue_effect current (HydrateOutlinerRowsEffect (current.next_effect_id, ids))
  | LoadMoreSearchResults ->
    if not current.search_has_more || current.search_loading || current.search_loading_more
       || not (search_query_ready current.search_query) then current
    else enqueue_effect { current with search_loading_more = true }
      (LoadSearchPageEffect (current.next_effect_id, current.search_query, current.search_result_count))
  | ChangeSearchQuery query when query = current.search_query -> current
  | ChangeSearchQuery query ->
    let pending = remove_search_effects current.pending_effects in
    if not (search_query_ready query) then
      {
        current with
        search_query = query;
        search_result_pages = [];
        search_result_count = 0;
        search_loading = false;
        search_loading_more = false;
        search_has_more = false;
        pending_effects = pending;
      }
    else begin
      let id = current.next_effect_id in
      {
        current with
        search_query = query;
        search_loading = true;
        search_result_pages = [];
        search_result_count = 0;
        search_has_more = false;
        search_loading_more = false;
        pending_effects = pending @ [ SearchNodesEffect (id, query) ];
        next_effect_id = id + 1;
        effect_error = None;
      }
    end
  | ApplySearchResults (query, results) ->
    if query = current.search_query then
      { current with search_result_pages = [results]; search_result_count = List.length results; search_loading = false; search_loading_more = false; search_has_more = false }
    else current
  | ApplyCoreSnapshot projection ->
    let current = match projection.widget_block_uuid with
      | Some uuid when current.app_navigation_path <> [NodeRoute uuid]
          || current.search_open || current.destination <> JournalsDestination ->
        { (cancel_outliner_autosave current) with
          destination = JournalsDestination;
          app_navigation_path = [NodeRoute uuid];
          app_navigation_previews = [];
          search_open = false;
          search_navigation_path = [];
          settings_open = false;
          sidebar_open = false;
          graph_menu_open = false;
          pdf_workspace = None;
          asset_preview = None;
          outliner_editing = None;
          outliner_edit_scope = None;
          composer_expanded = false;
          composer_autofocus = false }
      | _ -> current in
    let applied = if projection.is_pdf_patch || projection.is_collaboration_patch then current
      else apply_core_snapshot current projection in
    let graph_changed = applied.selected_graph_id <> current.selected_graph_id in
    let applied =
      let lookback model = journal_task_field "lookback" model.journal_tasks in
      if not graph_changed && lookback applied <> lookback current
        && journal_task_field "success" applied.journal_tasks = `Bool true then
        settle_hidden_task_editor applied
      else applied in
    let applied = if graph_changed then {applied with collaboration = `Null; reaction_picker = None; discussion_target = None;
      discussion_composition = None; expanded_discussions = [];
      discussion_draft = ""; saved_discussion_drafts = []; discussion_error = None} else applied in
    let applied = match projection.collaboration_update with
      | Some `Null -> {applied with collaboration = `Null; reaction_picker = None; discussion_target = None; discussion_composition = None;
          expanded_discussions = []; saved_discussion_drafts = []}
      | Some data when Option.map (fun graph -> `String graph) applied.selected_graph_id
           = Some (collaboration_field "graphId" data) ->
        let collaboration =
          match data, collaboration_field "inbox" applied.collaboration with
          | `Assoc fields, (`List _ as inbox) when not (List.mem_assoc "inbox" fields)
            && collaboration_field "graphId" applied.collaboration = collaboration_field "graphId" data
            && collaboration_field "account" applied.collaboration = collaboration_field "account" data ->
            `Assoc (("inbox", inbox) :: fields)
          | _ -> data in
        {applied with collaboration}
      | _ -> applied in
    let applied = match applied.pending_push_route with
      | Some (graph, id) when applied.selected_graph_id = Some graph
                             && List.exists (fun item -> collaboration_string "id" item = id)
                               (all_notification_items applied) ->
        update {applied with pending_push_route = None} (ReadNotification id)
      | Some (graph, _) when applied.selected_graph_id <> Some graph && current.graph_loading
                             && not applied.graph_loading ->
        {applied with pending_push_route = None}
      | _ -> applied in
    let editing_uuid model = Option.map (fun editing -> editing.editing_uuid) model.outliner_editing in
    let applied =
      if editing_uuid current <> editing_uuid applied
         && not (Option.exists (fun (_, uuid) -> editing_uuid applied = Some uuid) applied.outliner_edit_scope) then
        {applied with outliner_edit_scope = None}
      else applied in
    let applied =
      match editing_uuid applied, applied.outliner_autocomplete with
      | Some uuid, Some {autocomplete_kind = PickerAutocomplete ("scheduled" | "deadline" as field); _} ->
        let applied = {applied with outliner_autocomplete = None; outliner_autocomplete_candidates = []} in
        if applied.task_date_editor <> None then applied
        else
          let applied = update applied (EditorCompletion ("dismissAutocomplete", "")) in
          open_task_date_editor applied [uuid] (Some uuid) field
      | _ -> applied in
    (* The block editor takes ownership of keyboard focus. Retaining an expanded
       composer here would remount its autofocus field when editing ends. *)
    let applied = if applied.outliner_editing <> None
        && (applied.composer_expanded || applied.composer_autofocus) then
        {applied with composer_expanded = false; composer_autofocus = false}
      else applied in
    let applied =
      if applied.selected_graph_id <> current.selected_graph_id then {applied with pdf_workspace = None}
      else match applied.pdf_workspace, projection.pdf_update with
      | Some workspace, Some payload ->
        let before = pdf_fields workspace and next = pdf_fields payload in
        if pdf_string before "graphId" <> pdf_string next "graphId"
           || pdf_string before "assetUuid" <> pdf_string next "assetUuid" then applied
        else {applied with pdf_workspace = Some (pdf_merge workspace
          (["loading", `Bool false; "error", (match List.assoc_opt "error" next with
             | Some error -> error | None -> `Null)] @ List.remove_assoc "error" next))}
      | _ -> applied in
    let applied =
      if applied == current then current
      else
        let same_graph = applied.selected_graph_id = current.selected_graph_id in
        let base_icons =
          if same_graph then current.node_icons else Lui_protocol.String_map.empty
        in
        let unchanged =
          same_graph
          && Lui_protocol.String_map.for_all
               (fun key value ->
                 Option.value ~default:""
                   (Lui_protocol.String_map.find_opt key base_icons)
                 = value)
               projection.node_icons
        in
        if unchanged then applied
        else
          let next_icons =
            Lui_protocol.String_map.fold
              (fun key value acc ->
                if value = "" then Lui_protocol.String_map.remove key acc
                else Lui_protocol.String_map.add key value acc)
              projection.node_icons base_icons
          in
          { applied with node_icons = next_icons } in
    (* Uploads need the existing subscription to receive acknowledgements. *)
    let updated =
      if not projection.is_pending_sync_patch && not projection.is_pending_sync_projection
        && (applied.has_pending_semantic_operations || applied.has_pending_sync_request)
        && not (List.exists (function SyncNowEffect _ | SyncPendingEffect _ -> true | _ -> false)
          (applied.pending_effects @ applied.in_flight_effects))
      then enqueue_effect applied (SyncPendingEffect applied.next_effect_id)
      else applied in
    (match projection.pending_reference_uuid with
     | Some uuid when not (List.exists (function
         | LoadPageReferencesEffect (_, candidate) -> candidate = uuid
         | _ -> false) (updated.pending_effects @ updated.in_flight_effects)) ->
       enqueue_effect updated (LoadPageReferencesEffect (updated.next_effect_id, uuid))
     | _ -> updated)
  | BeginOutlinerEdit uuid ->
    let id = current.next_effect_id in
    enqueue_effect {current with outliner_edit_scope = None} (TapOutlinerBlockEffect (id, uuid))
  | BeginOutlinerEditAt (uuid, caret) ->
    enqueue_effect {current with outliner_edit_scope = None} (EditorOutlinerEventEffect (current.next_effect_id,
      Yojson.Basic.to_string (`Assoc ["type", `String "tapBlock"; "uuid", `String uuid;
        "caretUTF16Offset", `Int caret])))
  | BeginEmbeddedOutlinerEdit (scope, uuid, caret) ->
    let action = match caret with
      | Some offset -> BeginOutlinerEditAt (uuid, offset)
      | None -> BeginOutlinerEdit uuid in
    { (update current action) with outliner_edit_scope = Some (scope, uuid) }
  | EditorCompletion (kind, value) ->
    let fields = if kind = "searchAutocomplete" then ["query", `String value]
      else if kind = "submitAutocomplete" then ["value", `String value] else [] in
    if not (List.mem kind ["searchAutocomplete"; "submitAutocomplete"; "dismissAutocomplete"]) then current
    else enqueue_effect current (EditorOutlinerEventEffect (current.next_effect_id,
      Yojson.Basic.to_string (`Assoc (("type", `String kind) :: fields))))
  | PasteOutlinerContent (uuid, payload) ->
    (try match Yojson.Basic.from_string payload with
     | `Assoc fields ->
       let updated = cancel_outliner_autosave current in
       let updated = {updated with outliner_autocomplete = None; outliner_autocomplete_candidates = []} in
       let fields = ("type", `String "pasteContent") :: ("uuid", `String uuid)
         :: List.remove_assoc "type" (List.remove_assoc "uuid" fields) in
       enqueue_effect updated (EditorOutlinerEventEffect (updated.next_effect_id, Yojson.Basic.to_string (`Assoc fields)))
     | _ -> current
     with _ -> current)
  | PasteOutlinerText (uuid, title, caret) ->
    let updated = update_editing current uuid title caret in
    let updated = {updated with outliner_autocomplete = None; outliner_autocomplete_candidates = [];
      sync_state = editing_sync_state current} in
    enqueue_effect updated (PasteOutlinerTextEffect (updated.next_effect_id, uuid, title, caret))
  | (ChangeOutlinerText (uuid, title, caret) | ComposeOutlinerText (uuid, title, caret)) as input ->
    let updated =
      {
        (update_editing current uuid title caret) with
        sync_state = editing_sync_state current;
        outliner_autocomplete_candidates =
          reference_autocomplete_candidates current;
      }
    in
    let id = updated.next_effect_id in
    enqueue_effect { updated with pending_effects =
      remove_trailing_outliner_inputs updated.pending_effects uuid }
      (match input with
       | ComposeOutlinerText _ -> ComposeOutlinerTextEffect (id, uuid, title, caret)
       | _ -> ChangeOutlinerTextEffect (id, uuid, title, caret))
  | ReturnOutlinerEditor (uuid, title, caret) ->
    let updated = update_editing current uuid title caret in
    let id = updated.next_effect_id in
    let pending = remove_trailing_outliner_caret updated.pending_effects uuid in
    enqueue_effect { updated with pending_effects = pending }
      (ReturnOutlinerEditorEffect (id, uuid, title, caret))
  | BackspaceOutlinerEditor (uuid, title, selection_length) ->
    let id = current.next_effect_id in
    enqueue_effect current
      (BackspaceOutlinerEditorEffect (id, uuid, title, selection_length))
  | MoveOutlinerCaret (uuid, caret) ->
    let title =
      match current.outliner_editing with
      | Some editing -> editing.editing_title
      | None -> ""
    in
    let updated = update_editing current uuid title caret in
    let id = updated.next_effect_id in
    let pending = remove_trailing_outliner_inputs updated.pending_effects uuid in
    let pending_text = List.find_opt
      (fun eff -> change_outliner_text_effect_for_ eff uuid)
      (List.rev (sub_list (List.length pending) (List.length updated.pending_effects) updated.pending_effects)) in
    enqueue_effect { updated with pending_effects = pending;
      outliner_autocomplete_candidates =
        reference_autocomplete_candidates current }
      (match pending_text with
       | Some (ComposeOutlinerTextEffect _) -> ComposeOutlinerTextEffect (id, uuid, title, caret)
       | Some _ -> ChangeOutlinerTextEffect (id, uuid, title, caret)
       | None -> MoveOutlinerCaretEffect (id, uuid, caret))
  | ToggleOutlinerCollapsed uuid ->
    let id = current.next_effect_id in
    enqueue_effect current (ToggleOutlinerCollapsedEffect (id, uuid))
  | ToggleReferenceCollapsed (uuid, collapsed) ->
    enqueue_effect current (EditorOutlinerEventEffect (current.next_effect_id,
      Yojson.Basic.to_string (`Assoc ["type", `String "toggleCollapsed";
        "uuid", `String uuid; "reference", `Bool true; "collapsed", `Bool collapsed])))
  | LongPressOutlinerBlock uuid ->
    let id = current.next_effect_id in
    enqueue_effect current (LongPressOutlinerBlockEffect (id, uuid))
  | ToggleOutlinerSelection uuid ->
    enqueue_effect current (EditorOutlinerEventEffect (current.next_effect_id,
      Yojson.Basic.to_string (`Assoc ["type", `String "toggleBlockSelection"; "uuid", `String uuid])))
  | PerformOutlinerBlockAction (uuid, action) ->
    enqueue_effect current (EditorOutlinerEventEffect (current.next_effect_id,
      Yojson.Basic.to_string (`Assoc ["type", `String "blockToolbar"; "uuid", `String uuid; "action", `String action])))
  | BeginOutlinerDrag uuid ->
    if string_vector_contains_ current.outliner_selected_block_ids uuid then
      current
    else begin
      let id = current.next_effect_id in
      enqueue_effect current (LongPressOutlinerBlockEffect (id, uuid))
    end
  | DropOutlinerBlocks (target_uuid, placement) ->
    let id = current.next_effect_id in
    enqueue_effect current
      (DropOutlinerBlocksEffect (id, target_uuid, placement))
  | ConfirmOutlinerDelete ->
    enqueue_effect current (ConfirmOutlinerDeleteEffect current.next_effect_id)
  | PerformOutlinerToolbarAction action ->
    (* The core commits the draft before publishing editor dismissal. Removing
       it here lets a queued typing response remount and refocus the editor. *)
    let updated =
      if action = "task" then
        { current with sync_state = editing_sync_state current }
      else if action = "unselect" then { current with tasks_selection_mode = false }
      else current
    in
    let id = updated.next_effect_id in
    enqueue_effect updated (OutlinerToolbarEffect (id, action))
  | ChooseOutlinerAutocomplete value ->
    (match current.outliner_editing with
     | Some _ ->
       let id = current.next_effect_id in
       enqueue_effect current
         (ChooseOutlinerAutocompleteEffect (id, value))
     | None -> current)
  | OpenOutlinerAsset row ->
    if not row.is_asset then current
    else
      let asset_type = Option.value ~default:"application/octet-stream" row.asset_type in
      let pdf = List.mem (String.lowercase_ascii asset_type) ["pdf"; "application/pdf"]
        || String.ends_with ~suffix:".pdf" (String.lowercase_ascii row.row_title) in
      if pdf then
        update current (OpenPdf (row.row_uuid, row.row_title, Option.value ~default:"" row.local_path))
      else
        (match row.local_path with
        | Some path -> enqueue_effect current
            (PresentAssetEffect (current.next_effect_id, row.row_title, asset_type, path))
        | None -> current)
  | ResolveAssetPreview (title, path) ->
    {
      current with
      asset_preview =
        Some { preview_title = title; preview_path = path };
    }
  | DismissAssetPreview -> { current with asset_preview = None }
  | DismissCaptureConfirmation id ->
    if current.capture_confirmation = Some id then
      { current with capture_confirmation = None }
    else current
  | CloseSearch ->
    let path = current.search_navigation_path in
    let editing_ended =
      if path = [] then current else cancel_outliner_editing current
    in
    let closed =
      {
        editing_ended with
        search_open = false;
        search_query = "";
        search_result_pages = [];
        search_result_count = 0;
        search_loading = false;
        search_loading_more = false;
        search_has_more = false;
        pending_effects = remove_search_effects current.pending_effects;
        search_navigation_path = [];
      }
    in
    enqueue_close_search_effects closed path
  | OpenComposerTags ->
    enqueue_effect {current with composer_tags_open = true; composer_tags_loading = true; composer_autofocus = false}
      (LoadComposerTagsEffect (current.next_effect_id, current.selected_graph_id))
  | CloseComposerTags -> {current with composer_tags_open = false; composer_autofocus = true}
  | SetComposerTags tags -> {current with composer_tags = tags; composer_tags_open = false; composer_autofocus = true}
  | RemoveComposerTag uuid ->
    {current with composer_tags = List.filter (fun (tag : sidebar_page) -> tag.uuid <> uuid) current.composer_tags}
  | ExpandComposer ->
    let opened = { current with composer_expanded = true; composer_autofocus = true } in
    if current.destination = TasksDestination && current.selected_task_status = None then
      { opened with selected_task_status = default_task_status current.task_statuses; composer_task_defaulted = true }
    else opened
  | FocusComposer ->
    (* autofocus is an edge-triggered focus request: toggling guarantees a
       prop diff (and therefore a refocus edge) even when the flag already
       reads true while the field is unfocused *)
    { current with composer_autofocus = not current.composer_autofocus }
  | ApplyComposerDraft draft -> { current with composer_draft = draft }
  | ChangeComposerDraft draft ->
    let request = composer_reference_request current.composer_reference_query
      current.composer_draft draft in
    let query = Option.map fst request in
    let updated =
      {
        current with
        composer_draft = draft;
        composer_autofocus = false;
        composer_reference_query = query;
        composer_reference_caret = Option.map snd request;
        composer_reference_candidates =
          (if query = None then [] else current.composer_reference_candidates);
        pending_effects =
          remove_composer_draft_effects current.pending_effects;
      }
    in
    let id = updated.next_effect_id in
    let persisted = enqueue_effect updated (PersistComposerDraftEffect (id, draft)) in
    (match query with
     | Some query when query <> Option.value ~default:"" current.composer_reference_query
                       || current.composer_reference_query = None ->
       let pending = List.filter (function
         | LoadComposerReferencesEffect _ -> false | _ -> true) persisted.pending_effects in
       enqueue_effect {persisted with pending_effects = pending}
         (LoadComposerReferencesEffect (persisted.next_effect_id, query))
     | _ -> persisted)
  | ChooseComposerReference value ->
    let caret = Option.bind current.composer_reference_query
      (fun _ -> current.composer_reference_caret) in
    (match Option.bind caret (fun caret ->
       Outliner_state.complete_node_text current.composer_draft caret value) with
     | Some (draft, _) ->
       let updated = {current with composer_draft = draft; composer_autofocus = not current.composer_autofocus;
         composer_reference_query = None; composer_reference_candidates = [];
         pending_effects = remove_composer_draft_effects current.pending_effects} in
       enqueue_effect updated (PersistComposerDraftEffect (updated.next_effect_id, draft))
     | None -> {current with composer_reference_query = None; composer_reference_candidates = []})
  | DismissComposerReference ->
    {current with composer_reference_query = None; composer_reference_candidates = []}
  | DismissComposer when current.discussion_composition <> None -> update current CloseDiscussion
  | DismissComposer when current.destination = BotsDestination && Bot_chat.is_bot_page current.bots.page ->
    update current (BotsAction Bot_chat.Dismiss_mentions)
  | DismissComposer ->
    let closed = { current with composer_expanded = false; composer_autofocus = false } in
    if current.composer_task_defaulted && String_kit.is_blank current.composer_draft
       && current.composer_assets = [] && current.composer_tags = [] && current.composer_task_dates = []
    then clear_task_status closed
    else closed
  | StageComposerAsset asset ->
    {
      current with
      composer_expanded = true;
      composer_autofocus = true;
      composer_assets = current.composer_assets @ [ asset ];
    }
  | RemoveComposerAsset uuid ->
      {
        current with
        composer_assets =
          List.filter
            (fun (asset : composer_asset) -> asset.uuid <> uuid)
            current.composer_assets;
      }
  | SendComposer ->
    begin
      let tags = current.composer_tags in
      let graph_id = current.selected_graph_id in
      let assets = List.map (fun (asset : composer_asset) ->
        let payload = try match Yojson.Basic.from_string asset.payload with
          | `Assoc fields -> Yojson.Basic.to_string (`Assoc
              (if tags = [] then List.remove_assoc "tags" fields
               else ("tags", composer_tag_selection tags) :: List.remove_assoc "tags" fields))
          | _ -> asset.payload with _ -> asset.payload in
        {asset with payload}) current.composer_assets in
      let submission = String.trim current.composer_draft in
      let task_dates = if current.selected_task_status = None then [] else current.composer_task_dates in
      let current = { current with composer_assets = [];
        composer_tags = (if submission = "" && assets = [] then tags else []);
        capture_confirmation =
          (if submission = "" && assets = [] then current.capture_confirmation else None) } in
      let with_text =
        if submission = "" then current
        else begin
          let cleared =
            {
              current with
              composer_expanded = true;
              composer_draft = "";
              composer_autofocus = true;
              composer_task_dates = [];
              composer_reference_query = None;
              composer_reference_candidates = [];
              pending_effects =
                remove_composer_draft_effects current.pending_effects;
            }
          in
          let persisted =
            enqueue_effect cleared
              (PersistComposerDraftEffect (cleared.next_effect_id, ""))
          in
          enqueue_effect persisted
            (if tags <> [] || task_dates <> [] then SendTaggedCaptureEffect (persisted.next_effect_id,
               {capture_text = submission; capture_status = current.selected_task_status;
                capture_tags = tags; capture_graph_id = graph_id; capture_dates = task_dates})
             else match current.selected_task_status with
             | Some status ->
               SendTaskEffect (persisted.next_effect_id, submission, status)
             | None ->
               SendCaptureEffect (persisted.next_effect_id, submission))
        end
      in
      List.fold_left
        (fun updated asset ->
          enqueue_effect updated
            (SendAssetEffect (updated.next_effect_id, asset, tags, graph_id)))
        with_text assets
    end
  | RequestSearchIndexMaintenance graph_id ->
    if current.selected_graph_id <> Some graph_id
       || (current.outliner_editing <> None && not current.search_open)
       || current.pending_effects <> [] || current.in_flight_effects <> [] then current
    else enqueue_effect current (MaintainSearchIndexEffect (current.next_effect_id, graph_id))
  | DequeueEffect id ->
    let pending = current.pending_effects in
    (match effect_with_id pending id with
     | Some eff ->
       {
         current with
         pending_effects = remove_effect pending id;
         in_flight_effects = current.in_flight_effects @ [ eff ];
       }
     | None -> current)
  | ResolveEffect (id, _, _) when (match effect_with_id current.in_flight_effects id with
      | Some (ReportErrorEffect _) -> true | _ -> false) ->
    { current with in_flight_effects = remove_effect current.in_flight_effects id }
  | ResolveEffect (id, succeeded, message) ->
    (match effect_with_id current.in_flight_effects id with
     | Some eff ->
       let resolved_current =
         if succeeded then resolve_successful_effect current eff message
         else resolve_failed_effect current eff message
       in
       let resolved_current = match eff with
         | PushPreferenceEffect (_, preferences) ->
           if succeeded then {resolved_current with push_preferences = preferences; push_error = None}
           else {resolved_current with push_error = Some message}
         | CollaborationEffect (_, payload) ->
           let fields = pdf_fields payload in
           if current.selected_graph_id <> Some (pdf_string fields "graphId") then resolved_current
           else if not succeeded then
             if current.discussion_target = Some (pdf_string fields "target") then
               {resolved_current with discussion_error = Some message}
             else resolved_current
           else if pdf_string fields "action" = "comment" then
             let text = pdf_string fields "text" in
             let composition = match List.assoc_opt "targets" fields with
               | Some (`List ids) ->
                 let ids = List.filter_map (function `String id -> Some id | _ -> None) ids in
                 let reply = match List.assoc_opt "replyTo" fields with Some (`String id) -> Some id | _ -> None in
                 Some (ids, reply)
               | _ -> None in
             let saved_discussion_drafts = List.filter (fun (key, saved) ->
               Some key <> composition || saved <> text) resolved_current.saved_discussion_drafts in
             let resolved_current = {resolved_current with saved_discussion_drafts} in
             (match current.discussion_target with
              | Some target when target = pdf_string fields "target"
                 && current.discussion_draft = text && current.discussion_composition = composition ->
                let updated = {resolved_current with discussion_draft = ""; discussion_error = None} in
                if composition = None then updated else
                  let expanded_discussions = target :: List.filter ((<>) target) updated.expanded_discussions in
                  let next = update {updated with expanded_discussions} CloseDiscussion in
                  if next.outliner_selected_block_ids = [] then next
                  else update next (PerformOutlinerToolbarAction "unselect")
              | _ -> resolved_current)
           else resolved_current
         | PdfAnnotationEffect (_, payload) when not succeeded ->
           (match resolved_current.pdf_workspace with
            | Some workspace when pdf_string (pdf_fields workspace) "graphId" = pdf_string (pdf_fields payload) "graphId"
                && pdf_string (pdf_fields workspace) "assetUuid" = pdf_string (pdf_fields payload) "assetUuid" ->
              {resolved_current with pdf_workspace = Some (pdf_merge workspace ["loading", `Bool false; "error", `String message])}
            | _ -> resolved_current)
         | SearchNodesEffect (_, query) when not succeeded && query = current.search_query ->
           { resolved_current with search_loading = false }
         | LoadSearchPageEffect (_, query, _) when not succeeded && query = current.search_query ->
           { resolved_current with search_loading_more = false }
         | _ -> resolved_current in
       let matching_task_refresh = match eff with
         | NodePropertyEffect (_, "journal-tasks.refresh", payload) ->
           let request = Yojson.Basic.from_string payload in
           let graph = Option.fold ~none:`Null ~some:(fun id -> `String id) resolved_current.selected_graph_id in
           journal_task_field "graphId" request = graph
           && (journal_task_field "day" request = `Null
               || journal_task_field "day" request = journal_task_field "day" resolved_current.journal_tasks)
         | _ -> false in
       let journal_tasks =
         match resolved_current.journal_tasks with
         | `Assoc fields when matching_task_refresh && not succeeded ->
           let retained = journal_task_field "success" resolved_current.journal_tasks = `Bool true
               || journal_task_field "retained" resolved_current.journal_tasks = `Bool true in
           `Assoc (["error", `Bool true; "retained", `Bool retained] @
             List.filter (fun (key, _) -> key <> "error" && key <> "retained") fields)
         | tasks -> tasks in
       let resolved = {
         resolved_current with
         in_flight_effects = remove_effect current.in_flight_effects id;
         outliner_selection_revision =
           (match succeeded, eff with
            (* A boundary no-op or rejection must also release native buffered input. *)
            | _, (BackspaceOutlinerEditorEffect _ | ReturnOutlinerEditorEffect _) ->
              current.outliner_selection_revision + 1
            | _, EditorOutlinerEventEffect (_, payload)
              when (try match Yojson.Basic.from_string payload with `Assoc fields -> List.assoc_opt "type" fields = Some (`String "pasteContent") | _ -> false with _ -> false) -> current.outliner_selection_revision + 1
            | true, (ChooseOutlinerAutocompleteEffect _ | EditorOutlinerEventEffect _) -> current.outliner_selection_revision + 1
            | _ -> current.outliner_selection_revision);
         task_date_editor = (match eff, resolved_current.task_date_editor with
           | NodePropertyEffect (_, key, _), Some editor when key = editor.task_date_key && succeeded -> None
           | _ -> resolved_current.task_date_editor);
         journal_tasks;
         result_view_feedback = (match eff with
           | LoadResultRowsEffect (_, key, _) | LoadPropertyValuesEffect (_, key, _) ->
             let previous = List.filter (fun (view, _, _) -> view <> key) current.result_view_feedback in
             if succeeded then previous else (key, id, Some message) :: sub_list 0 8 previous
           | ResultViewEffect (_, uuid, _) | NodePropertyEffect (_, uuid, _) -> (uuid, id, (if succeeded then None else Some message))
               :: List.filter (fun (view, _, _) -> view <> uuid) current.result_view_feedback
           | _ -> resolved_current.result_view_feedback);
         effect_error =
           (if (match eff with BotsSyncEffect _ -> true | _ -> false) then current.effect_error
            else if succeeded || (match eff with
             | SignInEffect _ | PushPreferenceEffect _ | LoadResultRowsEffect _ | LoadPropertyValuesEffect _
             | ResultViewEffect _ | NodePropertyEffect _ -> true
             | CollaborationEffect (_, payload) ->
               current.discussion_target = Some (pdf_string (pdf_fields payload) "target")
             | _ -> false) || (match eff with
              | CreateGraphEffect _ -> String.ends_with ~suffix:E2ee_keyring.password_required_message message
              | _ -> false)
            then None else Some message);
         last_core_response =
           (if (match eff with SignInEffect _ | BotsSyncEffect _ -> true | _ -> false) then current.last_core_response
            else if succeeded then Some message else current.last_core_response);
       } in
       let resolved = match succeeded, eff, resolved.sync_state, resolved.outliner_editing with
         | true, SaveOutlinerEditingEffect (_, uuid), SyncingState, Some editing
           when editing.editing_uuid = uuid
             && not resolved.has_pending_semantic_operations
             && not resolved.has_pending_sync_request
             && not (change_outliner_text_active_ resolved uuid) ->
           { resolved with sync_state = SyncedState }
         | _ -> resolved in
       let edited_uuid = match eff with
         | PasteOutlinerTextEffect (_, uuid, _, _) | ChangeOutlinerTextEffect (_, uuid, _, _) -> Some uuid
         | EditorOutlinerEventEffect _ | OutlinerToolbarEffect (_, "lineBreak") ->
           Option.map (fun editing -> editing.editing_uuid) resolved.outliner_editing
         | BackspaceOutlinerEditorEffect (_, uuid, _, _) -> Some uuid
         | ChooseOutlinerAutocompleteEffect _ -> Option.map (fun editing -> editing.editing_uuid) resolved.outliner_editing
         | _ -> None in
       let saved = match succeeded, edited_uuid, resolved.outliner_editing with
         | true, Some uuid, Some editing
           when editing.editing_uuid = uuid && resolved.outliner_autocomplete = None
             && not (List.exists cancels_outliner_autosave resolved.pending_effects) ->
           let ready = cancel_outliner_autosave resolved in
           enqueue_effect ready (SaveOutlinerEditingEffect (ready.next_effect_id, uuid))
         | _ -> resolved in
       let saved = match eff with
         | BotsEffect (_, payload) when succeeded ->
           let command = Yojson.Basic.from_string payload in
           if List.mem (Bot_store.string "method" command) ["GET"; "DISCARD"] then saved else
             let route = Bot_store.string "route" command in
             let reason = match Bot_store.parse_route route with
               | Some (Bot_store.Main bot) -> Bot_store.Changed (bot, None)
               | Some (Bot_store.Thread (bot, thread)) -> Bot_store.Changed (bot, Some thread)
               | _ -> Bot_store.Account in
             update saved (SyncBots reason)
         | BotsSyncEffect (_, reason) when saved.authentication_state = "signedIn" ->
           let result =
             if succeeded then
               (try Bot_store.field "result" (Yojson.Basic.from_string message) with Yojson.Json_error _ -> `Null)
             else `Null in
           let route = Bot_chat.route saved.bots.page in
           let reports = Bot_store.list "reports" result in
           let reports = match reason, reports with
             | Bot_store.Agents target, [] -> [`Assoc ["route", `String target;
                 "agentRefreshError", `String "Could not refresh agents."]]
             | _ -> reports in
           let bots = List.fold_left (fun bots report -> Bot_chat.receive bots report) saved.bots reports in
           let saved = {saved with bots} in
           let saved = match reason with
             | Bot_store.Attachment (target, _, _) when saved.destination = BotsDestination && target = route ->
               List.fold_left (fun model report ->
                 let path = Bot_store.string "attachmentPath" report in
                 if path = "" then model else update model (ResolveAssetPreview
                   (Bot_store.string "attachmentName" report, path))) saved reports
             | _ -> saved in
           let saved =
             if saved.destination <> BotsDestination then saved else
             match reason with
             | Bot_store.Foreground _ | Bot_store.Agents _ | Bot_store.Session_page _ | Bot_store.Attachment _ -> saved
             | Bot_store.History (target, cursor) when target = route ->
               update saved (BotsAction (Bot_chat.Reload (Some cursor)))
             | _ -> update saved (BotsAction (Bot_chat.Reload None)) in
           let saved = if Bot_store.field "morePending" result = `Bool true
             then update saved (SyncBots Bot_store.Account) else saved in
           (match saved.bots.sync_queue with
            | [] -> saved
            | next :: rest ->
              let ready = {saved with bots = {saved.bots with sync_queue = rest}} in
              update ready (SyncBots next))
         | _ -> saved in
       let needs_sync = succeeded && (saved.has_pending_semantic_operations || saved.has_pending_sync_request)
         && (match eff with SyncNowEffect _ | SyncPendingEffect _ -> false | _ -> true)
         && not (List.exists (function SyncNowEffect _ | SyncPendingEffect _ -> true | _ -> false)
              (saved.pending_effects @ saved.in_flight_effects)) in
       if needs_sync then enqueue_effect saved (SyncPendingEffect saved.next_effect_id) else saved
     | None -> current)
  | OpenAttachmentPicker ->
    { current with attachment_picker_open = true }
  | CloseAttachmentPicker ->
    { current with attachment_picker_open = false }
  | OpenBotAttachment (id, name) ->
    let route = Bot_chat.route current.bots.page in
    update current (SyncBots (Bot_store.Attachment (route, id, name)))
  | ChooseBotAttachment kind ->
    (match current.bots.page with
    | (Bot_chat.Main _ | Bot_chat.Thread _) as page
      when current.destination = BotsDestination && not current.bots.composing
        && List.mem kind ["camera"; "photos"; "files"] ->
      if List.length (Bot_chat.attachments current.bots) >= Bot_chat.max_attachments then
        update current (BotsAction Bot_chat.Attachment_limit)
      else enqueue_effect current (PresentBotAttachmentEffect
        (current.next_effect_id, kind, Bot_chat.route page))
    | _ -> current)
  | ChooseAttachment kind ->
    if valid_attachment_kind_ kind then begin
      let updated = { current with attachment_picker_open = false } in
      let id = updated.next_effect_id in
      enqueue_effect updated (PresentAttachmentEffect (id, kind))
    end
    else current
  | OpenTaskStatusPicker ->
    { current with task_status_picker_open = true }
  | CloseTaskStatusPicker ->
    { current with task_status_picker_open = false }
  | ChooseTaskStatus uuid ->
    (match task_status_by_id current.task_statuses uuid with
     | Some status ->
       {
         current with
         selected_task_status = Some status;
         composer_task_defaulted = false;
         task_status_picker_open = false;
       }
     | None -> current)
  | ToggleComposerTodo ->
    (match current.selected_task_status with
     | Some _ -> clear_task_status current
     | None ->
       {current with selected_task_status = default_task_status current.task_statuses})
  | ClearTaskStatus -> clear_task_status current
  | OpenComposerTaskDate field ->
    if current.selected_task_status <> None && (field = "scheduled" || field = "deadline") then
      {current with composer_task_date_field = Some field; composer_autofocus = false}
    else current
  | CloseComposerTaskDate -> {current with composer_task_date_field = None}
  | SetComposerTaskDate (field, value) ->
    let dates = List.remove_assoc field current.composer_task_dates in
    {current with composer_task_date_field = None;
      composer_task_dates = (match value with Some value -> dates @ [field, value] | None -> dates)}
  | RequestAppNode uuid ->
    let path = current.app_navigation_path in
    let requested = request_route path (NodeRoute uuid) in
    if path = requested then current
    else begin
      let updated =
        {
          (publish_navigation_preview (cancel_outliner_editing current) uuid) with
          app_navigation_path = requested;
        }
      in
      let id = updated.next_effect_id in
      enqueue_effect updated (OpenAppNodeEffect (id, uuid))
    end
  | ResolveAppNode (uuid, resolved) ->
    let updated =
      {
        current with
        app_navigation_path =
          resolve_route current.app_navigation_path (NodeRoute uuid)
            resolved;
      }
    in
    if resolved then updated
    else
      {
        updated with
        app_navigation_previews =
          remove_node_projection updated.app_navigation_previews uuid;
      }
  | BackAppNavigation count ->
    let bot_page = current.destination = BotsDestination && current.bots.page <> Bot_chat.Index in
    let node_depth = List.length current.app_navigation_path in
    if bot_page && node_depth = 0 then
      update current (BotsAction (Bot_chat.Back_steps (max 1 count)))
    else if current.outliner_selected_block_ids <> [] then
      let id = current.next_effect_id in
      enqueue_effect current (OutlinerToolbarEffect (id, "unselect"))
    else
      let updated = back_app_navigation current count in
      if bot_page && count > node_depth then
        update updated (BotsAction (Bot_chat.Back_steps (count - node_depth)))
      else updated
  | RequestSearchResult uuid
  | RequestSearchNode uuid ->
    let path = current.search_navigation_path in
    let requested = request_route path (NodeRoute uuid) in
    if path = requested then current
    else begin
      let updated =
        {
          (cancel_outliner_editing current) with
          search_navigation_path = requested;
        }
      in
      let id = updated.next_effect_id in
      enqueue_effect updated
        (match action with
         | RequestSearchResult _ -> OpenSearchResultEffect (id, uuid)
         | _ -> OpenSearchNodeEffect (id, uuid))
    end
  | ResolveSearchNode (uuid, resolved) ->
    {
      current with
      search_navigation_path =
        resolve_route current.search_navigation_path (NodeRoute uuid)
          resolved;
    }
  | BackSearchNavigation count -> back_search_navigation current count
  | AddRootBlock uuid ->
    if List.exists (function AddRootBlockEffect (_, parent) -> parent = uuid | _ -> false)
      (current.pending_effects @ current.in_flight_effects) then current
    else let id = current.next_effect_id in
      enqueue_effect {current with outliner_edit_scope = None} (AddRootBlockEffect (id, uuid))
  | LoadOlderJournals ->
    if current.graph_loading || load_older_journals_active_ current then current
    else begin
      let id = current.next_effect_id in
      enqueue_effect current (LoadOlderJournalsEffect id)
    end
  | ApplyViewportWidth width -> { current with viewport_width = max 0 width }
  | OpenSidebar when current.destination = BotsDestination && current.bots.page <> Bot_chat.Index -> current
  | OpenSidebar ->
    let updated = { (update current DismissComposer) with sidebar_open = true } in
    if current.sidebar_open || current.outliner_editing = None then updated
    else
      (* Keep the editor mounted until the core commits pending input. *)
      enqueue_effect updated (CancelOutlinerEditingEffect updated.next_effect_id)
  | CloseSidebar ->
    { current with sidebar_open = false; graph_menu_open = false }
  | OpenGraphMenu -> { current with graph_menu_open = true }
  | DismissGraphMenu -> { current with graph_menu_open = false }
  | SelectSidebarGraph _ when current.outliner_selected_block_ids <> [] -> current
  | SelectSidebarGraph graph_id ->
    (match graph_by_id current.graphs graph_id with
     | Some graph ->
       if graph.is_ready then begin
         let updated =
           {
             (cancel_outliner_editing (update (return_to_app_root current) DismissComposer)) with
             sidebar_open = sidebar_after_navigation current;
             graph_menu_open = false;
           }
         in
         let selected =
           match updated.selected_graph_id with
           | Some selected_id -> selected_id = graph_id
           | None -> false
         in
         if selected then
           let id = updated.next_effect_id in
           enqueue_effect updated (ClearSelectedPageEffect id)
         else enqueue_open_graph updated graph_id
       end
       else current
     | None -> current)
  | SelectSidebarPage uuid ->
    let reusable = current.selected_page_ready && current.node_routes = []
      && current.app_navigation_path = [] && not current.search_open
      && current.outliner_editing = None && current.outliner_selected_block_ids = []
      && (match current.selected_page with Some page -> page.uuid = uuid | None -> false) in
    let updated =
      preview_sidebar_page
        {
          (cancel_outliner_editing (return_to_app_root current)) with
          sidebar_open = sidebar_after_navigation current;
          graph_menu_open = false;
          destination = JournalsDestination;
        }
        uuid
    in
    if reusable then updated
    else enqueue_effect updated (SelectSidebarPageEffect (updated.next_effect_id, uuid))
  | OpenQuickAction kind ->
    if not (List.mem kind ["capture"; "audio"; "camera"; "journal"; "task"]) then
      current
    else begin
      let updated =
        {
          (cancel_outliner_editing current) with
          search_open = false;
          search_navigation_path = [];
          app_navigation_path = [];
          app_navigation_previews = [];
          settings_open = false;
          runtime_log_open = false;
          sidebar_open = false;
          graph_menu_open = false;
          destination = JournalsDestination;
          composer_expanded = kind <> "journal";
          composer_autofocus = kind = "capture" || kind = "task";
          selected_task_status =
            (if kind = "task" then default_task_status current.task_statuses
             else current.selected_task_status);
          composer_task_defaulted = kind <> "task" && current.composer_task_defaulted;
        }
      in
      let cleared =
        enqueue_effect updated
          (ClearSelectedPageEffect updated.next_effect_id)
      in
      if kind = "audio" || kind = "camera" then
        enqueue_effect cleared
          (PresentAttachmentEffect (cleared.next_effect_id, kind))
      else cleared
    end
  | ScrollHomeToTop ->
    let current =
      if current.destination <> JournalsDestination || current.app_navigation_path <> []
         || current.selected_page <> None then update current ShowJournals
      else current
    in
    { current with home_scroll_request = current.home_scroll_request + 1 }
  | ApplyPushPreference preferences -> {current with push_preferences = preferences; push_error = None}
  | SetPushPreference preferences ->
    if preferences = current.push_preferences || saving_push_preferences current then current
    else enqueue_effect {current with push_error = None}
      (PushPreferenceEffect (current.next_effect_id, preferences))
  | ToggleRecentNotifications ->
    update {current with notifications_recent_only = not current.notifications_recent_only} SaveUISession
  | OpenPushedDiscussion (graph, id) ->
    if not (Ref_text.is_uuid graph && Ref_text.is_uuid id) then current else
    let viewing = update current ShowNotifications in
    if viewing.selected_graph_id = Some graph && List.exists (fun item -> collaboration_string "id" item = id)
        (all_notification_items viewing) then update viewing (ReadNotification id)
    else if viewing.selected_graph_id = Some graph then
      enqueue_effect {viewing with pending_push_route = Some (graph, id)} (SyncNowEffect viewing.next_effect_id)
    else if List.exists (fun (candidate : graph) -> candidate.id = graph) viewing.graphs then
      update {viewing with pending_push_route = Some (graph, id)} (RequestOpenGraph graph)
    else {viewing with push_error = Some "This activity is unavailable"}
  | OpenDiscussion target when notification_scope current <> None && target <> "" ->
    let next = update current DismissComposer in
    collaboration_request {next with discussion_target = Some target; discussion_composition = None; discussion_draft = "";
      discussion_error = None; sidebar_open = false} target "open" []
  | OpenDiscussion _ -> current
  | ComposeDiscussion (targets, reply_to) ->
    (match List.rev targets with
     | target :: _ when notification_scope current <> None ->
       let next = if current.discussion_target <> None then update current CloseDiscussion
         else update current DismissComposer in
       let composition = targets, reply_to in
       let draft = Option.value ~default:"" (List.assoc_opt composition next.saved_discussion_drafts) in
       {next with discussion_target = Some target; discussion_composition = Some composition;
         discussion_draft = draft; discussion_error = None; sidebar_open = false}
     | _ -> current)
  | ToggleInlineComments target ->
    let remaining = List.filter ((<>) target) current.expanded_discussions in
    let expanded_discussions = if List.mem target current.expanded_discussions then remaining else target :: remaining in
    {current with expanded_discussions}
  | CloseDiscussion ->
    let next = {current with reaction_picker = None; discussion_target = None; discussion_composition = None;
      discussion_draft = ""; discussion_error = None} in
    (match current.discussion_composition with
     | Some composition ->
       let remaining = List.remove_assoc composition current.saved_discussion_drafts in
       let saved_discussion_drafts = if String.trim current.discussion_draft = "" then remaining
         else (composition, current.discussion_draft) :: remaining in
       {next with saved_discussion_drafts}
     | None ->
       Option.fold ~none:next ~some:(fun target -> collaboration_request next target "close" []) current.discussion_target)
  | EditDiscussionDraft draft -> {current with discussion_draft = draft; discussion_error = None}
  | PostDiscussionComment when String.trim current.discussion_draft = "" || posting_comment current -> current
  | PostDiscussionComment ->
    let fields = match current.discussion_composition with
      | None -> []
      | Some (targets, reply) ->
        ["targets", `List (List.map (fun uuid -> `String uuid) targets);
         "replyTo", (match reply with Some thread -> `String thread | None -> `Null)] in
    Option.fold ~none:current ~some:(fun target -> collaboration_request current target "comment"
      (("text", `String current.discussion_draft) :: fields)) current.discussion_target
  | OpenReactionPicker (target, owned) ->
    if target <> "" && notification_scope current <> None then
      {current with reaction_picker = Some (target, owned)}
    else current
  | CloseReactionPicker -> {current with reaction_picker = None}
  | ChooseDiscussionReaction (_, emoji) when Reaction_emoji.find emoji = None -> current
  | ChooseDiscussionReaction (target, emoji) ->
    let next = update {current with reaction_picker = None} (ToggleDiscussionReaction (target, emoji)) in
    if next.next_effect_id = current.next_effect_id then next else
      let account = collaboration_string "account" current.collaboration in
      let previous = recent_reaction_ids current in
      let recent = emoji :: List.take (Reaction_emoji.recent_limit - 1) (List.filter ((<>) emoji) previous) in
      if account = "" || recent = previous then next
      else update {next with recent_reactions =
        (account, recent) :: List.remove_assoc account current.recent_reactions} SaveUISession
  | ToggleDiscussionReaction (target, emoji) ->
    collaboration_request {current with discussion_error = None}
      target "reaction" ["emoji", `String emoji]
  | ReadAllNotifications ->
    update (mark_notifications current (List.map (collaboration_string "id") (notification_items current))) SaveUISession
  | ReadNotification id ->
    (match List.find_opt (fun item -> collaboration_string "id" item = id) (all_notification_items current) with
     | None -> current
     | Some item ->
       let next = update (mark_notifications current [id]) SaveUISession in
       let target = collaboration_string "target" item in
       let next = if (collaboration_field "opensDiscussion" item = `Bool true
          || collaboration_string "kind" item = "comment")
          && collaboration_field "isPage" item <> `Bool true then
         {next with expanded_discussions = target :: List.filter ((<>) target) next.expanded_discussions}
       else next in
       update next (RequestAppNode target))
  | ShowBots ->
    let updated = { (cancel_outliner_editing (return_to_app_root current)) with
      destination = BotsDestination; sidebar_open = false; graph_menu_open = false;
      composer_expanded = false; tasks_selection_mode = false } in
    update updated (BotsAction (Bot_chat.Open Bot_chat.Index))
  | SyncBots _ when current.authentication_state <> "signedIn" -> current
  | SyncBots (Bot_store.Foreground route) when visible_devin_thread current <> Some route -> current
  | SyncBots (Bot_store.Open_thread route) when visible_bot_route current <> route -> current
  | SyncBots reason ->
    let active = List.find_map (function BotsSyncEffect (_, job) -> Some job | _ -> None)
      (current.pending_effects @ current.in_flight_effects) in
    (match active with
    | None -> enqueue_effect current (BotsSyncEffect (current.next_effect_id, reason))
    | Some _ when (match reason with Bot_store.Foreground _ -> true | _ -> false) -> current
    | Some ((Bot_store.History _ | Bot_store.Agents _ | Bot_store.Open_thread _ | Bot_store.Session_page _ | Bot_store.Attachment _) as job) when job = reason -> current
    | Some _ ->
      let queue = current.bots.sync_queue in
      let queue =
        if List.mem reason queue then queue
        else match reason with
          | Bot_store.History _ -> reason :: queue
          | Bot_store.Agents _ | Bot_store.Open_thread _ | Bot_store.Attachment _ -> reason :: queue
          | Bot_store.Session_page _ -> reason :: List.filter (function Bot_store.Session_page _ -> false | _ -> true) queue
          | Bot_store.Account ->
            List.filter (function Bot_store.Changed (_, None) -> false | _ -> true) queue @ [reason]
          | Bot_store.Changed (_, None) when List.mem Bot_store.Account queue -> queue
        | Bot_store.Changed _ -> queue @ [reason]
        | Bot_store.Foreground _ -> queue in
      {current with bots = {current.bots with sync_queue = queue}})
  | BotsSyncProgress route ->
    if current.authentication_state = "signedIn" && current.destination = BotsDestination
       && route = Bot_chat.route current.bots.page
    then update current (BotsAction (Bot_chat.Reload None))
    else current
  | BotsAction Bot_chat.Retry ->
    let bots, _ = Bot_chat.update current.bots Bot_chat.Retry in
    update {current with bots} (SyncBots Bot_store.Account)
  | BotsAction (Bot_chat.Preview _)
    when current.authentication_state <> "signedIn" || current.destination <> BotsDestination -> current
  | BotsAction (Bot_chat.Receive _) when current.authentication_state = "signedOut" -> current
  | BotsAction (Bot_chat.Receive json) ->
    let bots = Bot_chat.receive current.bots json in
    let updated = {current with bots} in
    let route = Bot_store.string "route" json in
    (match Bot_store.seq "fetchOlder" json with
     | Some cursor when route = Bot_chat.route bots.page ->
       update updated (SyncBots (Bot_store.History (route, cursor)))
     | _ -> updated)
  | BotsAction (Bot_chat.Search_sessions append as action) ->
    (match current.bots.page with
     | Bot_chat.Sessions (_, needs) ->
       let bots, _ = Bot_chat.update current.bots action in
       let query = String.trim bots.sessions_query in
       let cursor = match append, bots.sessions_result with
         | true, Some (key, filter, rows, _) when key = query && filter = needs ->
           List.nth_opt (List.rev rows) 0 |> Option.map (Bot_store.string "id")
         | true, _ ->
           Bot_store.list "sessions" bots.view |> List.rev |> List.find_map (fun row ->
             let id = Bot_store.string "id" row in if Ref_text.is_uuid id then Some id else None)
         | _ -> None in
       update {current with bots} (SyncBots (Bot_store.Session_page (Bot_chat.route bots.page, needs, query, cursor)))
     | _ -> current)
  | BotsAction action ->
    let bots, request = Bot_chat.update ?selected_graph:current.selected_graph_id current.bots action in
    let updated = {current with bots} in
    let store_draft =
      match action, current.bots.page with
      | Bot_chat.Stage_attachment (route, _), _ -> Some route
      | (Bot_chat.Draft _ | Bot_chat.Pick_agent |
         Bot_chat.Select_agent _ | Bot_chat.Select_bot _ | Bot_chat.Remove_attachment _ |
         Bot_chat.New_task | Bot_chat.Cancel_task | Bot_chat.Send), (Bot_chat.Main _ | Bot_chat.Thread _) ->
        Some (Bot_chat.route current.bots.page)
      | Bot_chat.Native_draft (_, offset), (Bot_chat.Main _ | Bot_chat.Thread _) when offset >= 0 ->
        Some (Bot_chat.route current.bots.page)
      | _ -> None in
    let write = match store_draft with
      | Some route ->
        let before = Bot_chat.draft_snapshot current.bots route in
        let after = Bot_chat.draft_snapshot bots route in
        if before = after then None else Some (route, after)
      | None -> None in
    (match request, write with
     | Some payload, Some (route, snapshot) when action = Bot_chat.Send ->
       let command = Yojson.Basic.from_string payload in
       let payload = Yojson.Basic.to_string (`Assoc (("composerDraft", snapshot) :: Bot_store.object_fields command)) in
       let pending_effects = List.filter (function PersistBotDraftEffect (_, key, _) -> key <> route | _ -> true)
         updated.pending_effects in
       enqueue_effect {updated with pending_effects} (BotsEffect (updated.next_effect_id, payload))
     | Some payload, _ -> enqueue_effect updated (BotsEffect (updated.next_effect_id, payload))
     | None, Some (route, snapshot) ->
       let pending_effects = List.filter (function PersistBotDraftEffect (_, key, _) -> key <> route | _ -> true)
         updated.pending_effects in
       enqueue_effect {updated with pending_effects} (PersistBotDraftEffect (updated.next_effect_id, route, snapshot))
     | None, None -> updated)
  | ShowJournals | ShowTasks | ShowNotifications ->
    let destination = match action with ShowTasks -> TasksDestination
      | ShowNotifications -> NotificationsDestination | _ -> JournalsDestination in
    let updated =
      {
        (cancel_outliner_editing (return_to_app_root current)) with
        sidebar_open = sidebar_after_navigation current;
        graph_menu_open = false;
        tasks_selection_mode = false;
        pending_push_route = None;
        destination;
      }
    in
    let id = updated.next_effect_id in
    enqueue_effect updated (ClearSelectedPageEffect id)
  | SetTasksView _ when tasks_selection_active current -> current
  | SetTasksView tasks_view ->
    let updated = settle_hidden_task_editor ~remount:(current.tasks_view.tab <> tasks_view.tab)
      { current with tasks_view } in
    let updated =
      if { current.tasks_view with tab = tasks_view.tab } = tasks_view then updated
      else update updated SaveUISession in
    (match updated.selected_graph_id with
     | Some graph when current.tasks_view.lookback <> tasks_view.lookback ->
       let payload = Yojson.Basic.to_string (`Assoc ["action", `String "refreshJournalTasks"; "graphId", `String graph]) in
       update updated (SubmitNodeProperty ("journal-tasks.refresh", payload))
     | _ -> updated)
  | SelectTasks ->
    { (cancel_outliner_editing current) with tasks_selection_mode = true }
  | ShowFlashcards ->
    let updated =
      {
        (cancel_outliner_editing (return_to_app_root current)) with
        sidebar_open = sidebar_after_navigation current;
        graph_menu_open = false;
        destination = FlashcardsDestination;
      }
    in
    let clear_id = updated.next_effect_id in
    let cleared =
      enqueue_effect updated (ClearSelectedPageEffect clear_id)
    in
    let loading = List.exists (function LoadFlashcardsEffect _ -> true | _ -> false)
      (current.pending_effects @ current.in_flight_effects) in
    if loading then cleared
    else enqueue_effect cleared (LoadFlashcardsEffect cleared.next_effect_id)
  | ShowGraphs ->
    {
      (cancel_outliner_editing (return_to_app_root current)) with
      sidebar_open = sidebar_after_navigation current;
      graph_menu_open = false;
      destination = GraphsDestination;
    }
  | ApplyLocalGraphIds graph_ids ->
    { current with local_graph_ids = graph_ids }
  | ApplyGraphLoading loading -> { current with graph_loading = loading }
  | RefreshGraphs ->
    if graph_refresh_active_ current then current
    else begin
      let id = current.next_effect_id in
      enqueue_effect current (RefreshGraphsEffect id)
    end
  | RequestOpenGraph graph_id ->
    (match graph_by_id current.graphs graph_id with
     | Some graph ->
       if graph.is_ready then
         enqueue_open_graph (cancel_outliner_editing current) graph_id
       else current
     | None -> current)
  | ChangeGraphPassword password ->
    { current with graph_password = password; effect_error = None }
  | SubmitGraphPassword ->
    if
      String_kit.is_blank current.graph_password
      || graph_unlock_active_ current
    then current
    else begin
      let id = current.next_effect_id in
      enqueue_effect current
        (UnlockGraphEffect (id, current.graph_password))
    end
  | CancelGraphUnlock ->
    let cancelled =
      {
        current with
        graph_password_open = false;
        graph_password = "";
        effect_error = None;
        unlock_previous_graph_id = None;
      }
    in
    (match current.unlock_previous_graph_id with
     | Some previous_id when Some previous_id <> current.selected_graph_id ->
       enqueue_open_graph cancelled previous_id
     | _ -> cancelled)
  | OpenCreateGraph -> { current with create_graph_open = true }
  | DismissCreateGraph ->
    {
      current with
      create_graph_open = false;
      new_graph_name = "";
      new_graph_password = "";
      new_graph_password_confirmation = "";
      new_graph_password_required = false;
      new_graph_encrypted = true;
      effect_error = None;
    }
  | ChangeNewGraphName name -> { current with new_graph_name = name }
  | ToggleNewGraphEncrypted encrypted ->
    { current with new_graph_encrypted = encrypted }
  | ChangeNewGraphPassword password -> { current with new_graph_password = password }
  | ChangeNewGraphPasswordConfirmation password -> { current with new_graph_password_confirmation = password }
  | SubmitCreateGraph ->
    let name = String.trim current.new_graph_name in
    if name = "" || graph_create_active_ current
       || graph_creation_password_invalid_ current
    then current
    else begin
      let id = current.next_effect_id in
      enqueue_effect current
        (CreateGraphEffect (id, name, current.new_graph_encrypted,
          if current.new_graph_encrypted then current.new_graph_password else ""))
    end
  | RequestDeleteGraph graph_id ->
    if
      graph_local_ current graph_id
      && not (graph_delete_active_ current graph_id)
    then
      {
        current with
        pending_graph_deletion = graph_by_id current.graphs graph_id;
      }
    else current
  | CancelDeleteGraph -> { current with pending_graph_deletion = None }
  | ConfirmDeleteGraph ->
    (match current.pending_graph_deletion with
     | Some graph ->
       let updated = { current with pending_graph_deletion = None } in
       let id = updated.next_effect_id in
       enqueue_effect updated (DeleteLocalGraphEffect (id, graph.id))
     | None -> current)
  | ApplyAuthentication (state, error) ->
    if valid_authentication_state_ state then
      if state = "signedOut" && sign_in_active_ current then current
      else
        {
          current with
          authentication_state = state;
          authentication_error = error;
          bots = (if state = "signedOut" then {Bot_chat.empty with time_zone = current.bots.time_zone} else current.bots);
        }
    else current
  | SignIn ->
    if current.authentication_state <> "signedOut" || sign_in_active_ current then current else
    let form, _ = Auth_flow.update current.authentication_form Auth_flow.Open in
    {current with authentication_form = form; settings_open = false; authentication_error = None}
  | AuthenticationForm action ->
    let form, request = Auth_flow.update current.authentication_form action in
    let updated = {current with authentication_form = form} in
    (match request with None -> updated
     | Some payload -> enqueue_effect updated (SignInEffect (updated.next_effect_id, payload)))
  | ApplySettingsSnapshot settings ->
    {
      current with
      appearance = settings.appearance;
      dark_theme = normalize_dark_theme settings.dark_theme;
      language = settings.language;
      system_language = Option.value ~default:current.system_language settings.system_language;
      spell_check = settings.spell_check;
      auto_correction = settings.auto_correction;
      base_url = settings.base_url;
      base_url_draft = settings.base_url;
      bots = (if current.base_url = settings.base_url then current.bots else {Bot_chat.empty with time_zone = current.bots.time_zone});
      version = settings.version;
      revision = settings.revision;
    }
  | OpenConnectionMenu -> { current with connection_menu_open = true }
  | CloseConnectionMenu -> { current with connection_menu_open = false }
  | OpenSyncDetails -> { current with sync_details_open = true }
  | CloseSyncDetails -> { current with sync_details_open = false }
  | SyncNow ->
    if List.exists (function SyncNowEffect _ -> true | _ -> false)
      (current.pending_effects @ current.in_flight_effects) then current
    else enqueue_effect current (SyncNowEffect current.next_effect_id)
  | SetOutlinerTaskStatus (block_id, status_id) ->
    (match task_status_by_id current.task_statuses status_id with
     | Some status ->
       let updated =
         { current with sync_state = editing_sync_state current }
       in
       let id = updated.next_effect_id in
       enqueue_effect updated
         (SetOutlinerTaskStatusEffect (id, block_id, status))
     | None -> current)
  | SetSelectedOutlinerTaskStatus status_id ->
    List.fold_left (fun current uuid -> update current (SetOutlinerTaskStatus (uuid, status_id)))
      current current.outliner_selected_block_ids
  | SetOutlinerTaskPriority (block_id, priority_id) ->
    let priority = task_status_by_id current.task_priorities priority_id in
    if priority_id <> "" && priority = None then current
    else
      let updated = { current with sync_state = editing_sync_state current } in
      enqueue_effect updated
        (SetOutlinerTaskPriorityEffect (updated.next_effect_id, block_id, priority))
  | ToggleActivePageFavorite ->
    (match active_page current with
     | Some page ->
       let updated = { current with connection_menu_open = false } in
       let id = updated.next_effect_id in
       enqueue_effect updated
         (SetPageFavoriteEffect
            (id, page.uuid, not (page_is_favorite_ current page.uuid)))
     | None -> current)
  | ShareActivePage ->
    (match active_page current with
     | Some page ->
       let updated = { current with connection_menu_open = false } in
       let id = updated.next_effect_id in
       enqueue_effect updated
         (PresentPageShareEffect
            ( id
            , page_share_text page current.outliner_rows
            , page_share_asset_paths current.outliner_rows ))
     | None -> current)
  | RequestDeleteActiveNode ->
    (match active_delete_target current with
     | Some target -> {current with connection_menu_open = false; pending_node_deletion = Some target}
     | None -> current)
  | CancelDeleteActiveNode ->
    { current with pending_node_deletion = None }
  | ConfirmDeleteActiveNode ->
    let target = current.pending_node_deletion in
    let updated = {current with pending_node_deletion = None} in
    (match target, active_delete_target current, current.applied_server_t with
     | Some (BlockToDelete block), Some (BlockToDelete active), Some cursor when block.uuid = active.uuid ->
       enqueue_effect updated (DeleteBlockEffect (updated.next_effect_id, block.uuid, cursor))
     | Some (PageToDelete page), Some (PageToDelete active), _ when page.uuid = active.uuid ->
       let delete_id = updated.next_effect_id in
       let deleting =
         enqueue_effect updated (DeletePageEffect (delete_id, page.uuid))
       in
       if deleting.search_open && deleting.search_navigation_path <> [] then begin
         let path = deleting.search_navigation_path in
         let route = List.nth path (List.length path - 1) in
         let closed = {deleting with search_navigation_path = pop_route path} in
         enqueue_effect closed (CloseSearchNodeEffect (closed.next_effect_id, navigation_route_uuid route))
       end
       else if deleting.app_navigation_path = [] then
         let clear_id = deleting.next_effect_id in
         enqueue_effect deleting (ClearSelectedPageEffect clear_id)
       else begin
         let path = deleting.app_navigation_path in
         let route = List.nth path (List.length path - 1) in
         let closed = { deleting with app_navigation_path = pop_route path } in
         let close_id = closed.next_effect_id in
         enqueue_effect closed
           (CloseAppNodeEffect (close_id, navigation_route_uuid route))
       end
     | _ -> updated)
  | OpenJournalCalendar -> enqueue_effect current (PresentJournalCalendarEffect current.next_effect_id)
  | OpenSettings ->
    {
      current with
      graph_menu_open = false;
      connection_menu_open = false;
      settings_open = true;
      settings_appearance_menu_open = false;
      settings_dark_theme_menu_open = false;
      settings_language_menu_open = false;
      runtime_log_open = false;
      base_url_draft = current.base_url;
    }
  | ResumeSettings -> {current with settings_open = true}
  | DismissSettings ->
    {
      current with
      settings_open = false;
      settings_appearance_menu_open = false;
      settings_dark_theme_menu_open = false;
      settings_language_menu_open = false;
      runtime_log_open = false;
      base_url_draft = current.base_url;
    }
  | OpenSettingsAppearanceMenu ->
    { current with settings_appearance_menu_open = true }
  | CloseSettingsAppearanceMenu ->
    { current with settings_appearance_menu_open = false }
  | ChangeAppearance appearance ->
    persist_settings_change current
      {
        current with
        appearance;
        settings_appearance_menu_open = false;
      }
  | OpenSettingsDarkThemeMenu ->
    { current with settings_dark_theme_menu_open = true }
  | CloseSettingsDarkThemeMenu ->
    { current with settings_dark_theme_menu_open = false }
  | ChangeDarkTheme dark_theme ->
    persist_settings_change current
      {
        current with
        dark_theme = normalize_dark_theme dark_theme;
        settings_dark_theme_menu_open = false;
      }
  | OpenSettingsLanguageMenu ->
    { current with settings_language_menu_open = true }
  | CloseSettingsLanguageMenu ->
    { current with settings_language_menu_open = false }
  | ChooseSettingsLanguage language ->
    (match settings_language_by_id current.language_choices language with
     | Some choice ->
       persist_settings_change current
         {
           current with
           language = choice.id;
           settings_language_menu_open = false;
         }
     | None -> { current with settings_language_menu_open = false })
  | ChooseJournalTitleFormat format ->
    (match current.selected_graph_id with
     | Some graph_id when List.mem format Journal.built_in_journal_title_formatters ->
       let payload = Yojson.Basic.to_string (`Assoc ["graphId", `String graph_id; "format", `String format]) in
       enqueue_effect current (SetJournalTitleFormatEffect (current.next_effect_id, payload))
     | _ -> current)
  | ToggleSpellCheck enabled ->
    persist_settings_change current { current with spell_check = enabled }
  | ToggleAutoCorrection enabled ->
    persist_settings_change current
      { current with auto_correction = enabled }
  | ChangeBaseURL value -> { current with base_url_draft = value }
  | ApplySettings ->
    if valid_base_url_ current.base_url_draft then begin
      let base_url = String.trim current.base_url_draft in
      let applied =
        {
          current with
          base_url;
          base_url_draft = base_url;
          bots = (if current.base_url = base_url then current.bots else {Bot_chat.empty with time_zone = current.bots.time_zone});
        }
      in
      let id = applied.next_effect_id in
      enqueue_effect
        {
          applied with
          settings_open = false;
          settings_language_menu_open = false;
          runtime_log_open = false;
        }
        (SaveSettingsEffect (id, current_settings applied))
    end
    else current
  | ExportGraphDatabase ->
    let id = current.next_effect_id in
    enqueue_effect current (ExportGraphDatabaseEffect id)
  | OpenExternalURL url ->
    let id = current.next_effect_id in
    enqueue_effect current (OpenExternalURLEffect (id, url))
  | OpenRuntimeLog ->
    let updated = { current with runtime_log_open = true } in
    let id = updated.next_effect_id in
    enqueue_effect updated
      (RefreshRuntimeLogEffect
         ( id
         , updated.runtime_log_source
         , updated.runtime_log_errors_only
         , updated.runtime_log_newest_first ))
  | DismissRuntimeLog -> { current with runtime_log_open = false }
  | ToggleRuntimeLogErrors ->
    let updated =
      {
        current with
        runtime_log_errors_only = not current.runtime_log_errors_only;
      }
    in
    let id = updated.next_effect_id in
    enqueue_effect updated
      (RefreshRuntimeLogEffect
         ( id
         , updated.runtime_log_source
         , updated.runtime_log_errors_only
         , updated.runtime_log_newest_first ))
  | ToggleRuntimeLogOrder ->
    let updated =
      {
        current with
        runtime_log_newest_first = not current.runtime_log_newest_first;
      }
    in
    let id = updated.next_effect_id in
    enqueue_effect updated
      (RefreshRuntimeLogEffect
         ( id
         , updated.runtime_log_source
         , updated.runtime_log_errors_only
         , updated.runtime_log_newest_first ))
  | ToggleRuntimeLogSource ->
    let updated =
      {
        current with
        runtime_log_source =
          (if current.runtime_log_source = "ui" then "core" else "ui");
      }
    in
    let id = updated.next_effect_id in
    enqueue_effect updated
      (RefreshRuntimeLogEffect
         ( id
         , updated.runtime_log_source
         , updated.runtime_log_errors_only
         , updated.runtime_log_newest_first ))
  | ApplyRuntimeLog (records, last_error) ->
    { current with runtime_log_records = records;
      runtime_log_last_error = (match last_error with Some _ -> last_error | None -> current.runtime_log_last_error) }
  | RefreshRuntimeLog ->
    let id = current.next_effect_id in
    enqueue_effect current
      (RefreshRuntimeLogEffect
         ( id
         , current.runtime_log_source
         , current.runtime_log_errors_only
         , current.runtime_log_newest_first ))
  | CopyRuntimeLog ->
    let id = current.next_effect_id in
    enqueue_effect current
      (CopyRuntimeLogEffect (id,
        match current.runtime_log_last_error with
        | Some error when not (List.exists (fun (record : runtime_log_record) -> record.id = error.id && record.source = error.source) current.runtime_log_records) ->
          error :: current.runtime_log_records
        | _ -> current.runtime_log_records))
  | OpenAccountProfile ->
    enqueue_effect {current with settings_open = false} (PresentAccountProfileEffect current.next_effect_id)
  | RequestSignOut ->
    { current with pending_sign_out = true; settings_open = false }
  | CancelSignOut ->
    { current with pending_sign_out = false; settings_open = true }
  | SignOut ->
    let id = current.next_effect_id in
    enqueue_effect
      { current with pending_sign_out = false }
      (SignOutEffect id)
  | RevealFlashcardCloze ->
    { current with flashcard_cloze_revealed = true }
  | RevealFlashcardAnswer ->
    { current with flashcard_answer_revealed = true }
  | ReviewFlashcard rating ->
    (match first_flashcard_id current.flashcards with
     | Some uuid ->
       let id = current.next_effect_id in
       enqueue_effect current (ReviewFlashcardEffect (id, uuid, rating))
     | None -> current)

and apply_core_snapshot (current : logseq_model)
    (projection : core_projection) =
  let graph_id = if projection.is_outliner_patch then current.selected_graph_id
    else projection.selected_graph_id in
  let same_graph = graph_id = current.selected_graph_id in
  let journal_tasks = match projection.journal_tasks with
    | `Assoc fields as tasks when
        (match List.assoc_opt "graphId" fields with
         | Some (`String graph) -> graph_id = Some graph
         | _ -> true) -> tasks
    | _ when same_graph -> current.journal_tasks
    | _ -> `Null in
  if Option.is_some projection.reference_candidates_update then
    match projection.reference_candidates_update with
    | Some (query, candidates) when projection.selected_graph_id = current.selected_graph_id
                                   && current.composer_reference_query = Some query ->
      {current with composer_reference_candidates = candidates}
    | _ -> current
  else if Option.is_some projection.tag_choices_update then
    if projection.selected_graph_id <> current.selected_graph_id then current
    else {current with composer_tag_choices = Option.get projection.tag_choices_update; composer_tags_loading = false}
  else if Option.is_some projection.query_update then
    if projection.selected_graph_id <> current.selected_graph_id then current
    else
      let uuid, query_json = Option.get projection.query_update in
      let update = List.map (fun (row : outline_row) ->
        if row.row_uuid = uuid then {row with query_json} else row) in
      {current with outliner_rows = update current.outliner_rows;
        navigation_root_rows = update current.navigation_root_rows;
        journal_outliner_rows = update current.journal_outliner_rows;
        related_rows = update current.related_rows;
        linked_reference_rows = update current.linked_reference_rows;
        node_routes = List.map (fun (route : node_projection) ->
          {route with node_outliner_rows = update route.node_outliner_rows;
            node_related_rows = update route.node_related_rows;
            node_linked_reference_rows = update route.node_linked_reference_rows}) current.node_routes}
  else if Option.is_some projection.reference_update then
    if projection.selected_graph_id <> current.selected_graph_id then current
    else
      let uuid, rows = Option.get projection.reference_update in
      let selected = Option.map (fun (page : sidebar_page) -> page.uuid) current.selected_page = Some uuid in
      let journal_home = current.node_routes = [] && current.selected_page = None
        && match current.journal_outliner_rows with
           | first :: _ -> first.page_id = uuid
           | [] -> false in
      { current with
        related_rows = (if (selected && not current.selected_page_is_tag) || journal_home
          then rows else current.related_rows);
        linked_reference_rows = (if selected && current.selected_page_is_tag then rows else current.linked_reference_rows);
        node_routes = List.map (fun (route : node_projection) ->
          if route.node_uuid <> uuid then route
          else if route.node_is_tag then { route with node_linked_reference_rows = rows }
          else { route with node_related_rows = rows }) current.node_routes }
  else if projection.is_search_patch then
    if projection.selected_graph_id = current.selected_graph_id
       && projection.projection_search_query = current.search_query then
      (if projection.search_offset <> 0 && projection.search_offset <> current.search_result_count then current
       else { current with
         search_result_pages = (if projection.search_offset = 0 then [projection.search_results]
           else projection.search_results :: current.search_result_pages);
         search_result_count = projection.search_offset + List.length projection.search_results;
         search_loading = false; search_loading_more = false; search_has_more = projection.search_has_more })
    else current
  else if projection.is_outliner_content_patch then
    if projection.selected_graph_id <> current.selected_graph_id then current
    else
      let hydrate = hydrate_rows projection.hydrated_rows in
      { current with outliner_rows = hydrate current.outliner_rows;
        navigation_root_rows = hydrate current.navigation_root_rows;
        journal_outliner_rows = hydrate current.journal_outliner_rows;
        related_rows = hydrate current.related_rows;
        linked_reference_rows = hydrate current.linked_reference_rows;
        node_routes = List.map (fun (route : node_projection) ->
          { route with node_outliner_rows = hydrate route.node_outliner_rows;
            node_related_rows = hydrate route.node_related_rows;
            node_linked_reference_rows = hydrate route.node_linked_reference_rows }) current.node_routes }
  else
  if projection.is_graph_catalog_patch then
    let current = composer_for_graph current projection.selected_graph_id in
    {
      current with
      selected_graph = projection.graph_name;
      selected_graph_id = projection.selected_graph_id;
      journal_tasks = (if same_graph then current.journal_tasks else `Null);
      journal_title_format = Option.value
        ~default:(if current.selected_graph_id = projection.selected_graph_id then current.journal_title_format else Journal.default_format)
        projection.journal_title_format;
      graphs = projection.graphs;
      is_graph_encrypted = projection.is_graph_encrypted;
      is_graph_unlocked = projection.is_graph_unlocked;
    }
  else if projection.is_pending_sync_patch then
    {
      current with
      sync_state =
        (match current.sync_state with
         | OfflineState -> OfflineState
         | FailedState reason -> FailedState reason
         | _ ->
           if
             projection.has_pending_semantic_operations
             || projection.has_pending_sync_request
           then SyncingState
           else SyncedState);
      has_pending_semantic_operations =
        projection.has_pending_semantic_operations;
      has_pending_sync_request = projection.has_pending_sync_request;
      pending_sync_error = projection.pending_sync_error;
    }
  else if projection.is_outliner_patch then begin
    let projected_rows =
      let rows = if projection.outliner_row_splices = [] then
        merge_row_replacements current.outliner_rows
          projection.outliner_rows
      else
        apply_row_splices current.outliner_rows
          projection.outliner_row_splices
      in
      hydrate_rows projection.hydrated_rows rows
    in
    let journal_rows =
      if
        current.node_routes = []
        &&
        (match current.selected_page with
         | None -> true
         | Some _ -> false)
      then projected_rows
      else current.journal_outliner_rows
    in
    let empty_journals =
      if projection.empty_journals = current.empty_journals then current.empty_journals
      else projection.empty_journals in
    let selected_block_ids =
      if projection.projection_outliner_selected_block_ids = current.outliner_selected_block_ids
      then current.outliner_selected_block_ids
      else projection.projection_outliner_selected_block_ids in
    let selected_task_block_ids =
      if projection.projection_outliner_selected_task_block_ids = current.outliner_selected_task_block_ids
      then current.outliner_selected_task_block_ids
      else projection.projection_outliner_selected_task_block_ids in
    let autocomplete_candidates =
      let next = snapshot_autocomplete_candidates current projection in
      if next = current.outliner_autocomplete_candidates then current.outliner_autocomplete_candidates
      else next in
    let section_markers =
      let next = journal_section_markers projected_rows in
      if next = current.outliner_section_markers then current.outliner_section_markers
      else next in
    {
      current with
      has_pending_semantic_operations =
        projection.has_pending_semantic_operations;
      has_pending_sync_request = projection.has_pending_sync_request;
      pending_sync_error = projection.pending_sync_error;
      navigation_root_rows = (if current.node_routes = [] then projected_rows else current.navigation_root_rows);
      empty_journals;
      journal_tasks;
      journal_outliner_rows = journal_rows;
      outliner_editing = snapshot_outliner_editing current projection;
      outliner_autocomplete = snapshot_autocomplete current projection;
      outliner_autocomplete_candidates = autocomplete_candidates;
      outliner_selected_block_ids = selected_block_ids;
      outliner_selected_task_block_ids = selected_task_block_ids;
      outliner_section_markers = section_markers;
      outliner_rows = projected_rows;
    }
  end
  else begin
    let sidebar = projection.sidebar in
    let selected_graph_changed =
      current.selected_graph_id <> projection.selected_graph_id
    in
    let active_projection_node_uuid =
      Option.map (fun (route : node_projection) -> route.node_uuid) (last_opt projection.node_routes)
    in
    (* Deferred references must not collapse a retained screen during navigation. *)
    let root_reference_pending =
      let selected = Option.map (fun (page : sidebar_page) -> page.uuid) sidebar.selected_page in
      not selected_graph_changed && selected <> None
      && selected = Option.map (fun (page : sidebar_page) -> page.uuid) current.selected_page
      && (projection.node_routes <> [] || projection.pending_reference_uuid = selected)
    in
    let projection_is_journal_home =
      projection.node_routes = []
      &&
      (match sidebar.selected_page with
       | None -> true
       | Some _ -> false)
    in
    let preserve_journal_window =
      projection_is_journal_home
      && current.journal_outliner_rows <> []
      && (not selected_graph_changed)
      && (not (journal_refresh_active_ current))
      &&
      (match current.outliner_editing with
       | None -> true
       | Some _ -> false)
    in
    let projected_rows =
      if preserve_journal_window then
        refresh_journal_window current.journal_outliner_rows
          projection.outliner_rows
      else projection.outliner_rows
    in
    (* Returning to the root uses its cache, not the outgoing node's rows. *)
    let previous_rows =
      if projection.node_routes = [] && current.node_routes <> [] then
        current.navigation_root_rows
      else current.outliner_rows
    in
    let projected_rows = if selected_graph_changed then projected_rows
      else retain_shell_contents previous_rows projected_rows in
    let journal_rows =
      if projection_is_journal_home then projected_rows
      else
        match sidebar.selected_page with
        | None ->
          if selected_graph_changed || journal_refresh_active_ current then
            projection.journal_outliner_rows
          else
            refresh_journal_window current.journal_outliner_rows
              projection.journal_outliner_rows
        | Some _ -> current.journal_outliner_rows
    in
    let journal_rows = if selected_graph_changed then journal_rows
      else retain_shell_contents current.journal_outliner_rows journal_rows in
    let has_older_journals =
      if preserve_journal_window then
        (* Import and sync can add history after the visible window was
           exhausted. Rows retained outside that window still need paging. *)
        current.has_older_journals || projection.has_older_journals
        || List.compare_lengths projection.outliner_rows projected_rows > 0
      else projection.has_older_journals
    in
    let card_changed =
      let selected_group raw =
        try Yojson.Basic.Util.member "selectedUuid" (Yojson.Basic.from_string raw)
        with _ -> `Null in
      selected_graph_changed
      || first_flashcard_id current.flashcards
      <> first_flashcard_id projection.flashcards
      || selected_group current.flashcard_decks_json
         <> selected_group projection.flashcard_decks_json
    in
    let local_graph_ids =
      match projection.selected_graph_id with
      | Some graph_id ->
        if string_vector_contains_ current.local_graph_ids graph_id then
          current.local_graph_ids
        else current.local_graph_ids @ [ graph_id ]
      | None -> current.local_graph_ids
    in
    let reconcile_path path previous =
      let rec take_route matches skipped = function
        | [] -> None
        | route :: rest when matches route -> Some (route, List.rev_append skipped rest)
        | route :: rest -> take_route matches (route :: skipped) rest in
      let rec reconcile kept previous = function
        | [] -> List.rev kept, previous
        | (NodeRoute uuid as requested) :: rest ->
          let matched = match take_route (fun route -> route.node_uuid = uuid) [] previous with
            | Some _ as exact -> exact
            | None -> take_route (fun route -> route.node_scroll_target = Some uuid) [] previous in
          (match matched with
           | None -> reconcile (requested :: kept) previous rest (* Still pending. *)
           | Some (route, remaining) ->
             let kept = if node_route_by_uuid projection.node_routes route.node_uuid = None then kept
               else NodeRoute route.node_uuid :: kept in
             reconcile kept remaining rest) in
      reconcile [] previous path
    in
    let app_navigation_path, search_path =
      if projection.is_graph_snapshot_recovery && not selected_graph_changed then
        let app_path, previous = reconcile_path current.app_navigation_path current.node_routes in
        let search_path, _ = reconcile_path current.search_navigation_path previous in
        app_path, search_path
      else current.app_navigation_path, current.search_navigation_path
    in
    let app_navigation_previews =
      if app_navigation_path = current.app_navigation_path then current.app_navigation_previews
      else List.filter (fun (preview : node_projection) ->
        List.mem (NodeRoute preview.node_uuid) app_navigation_path) current.app_navigation_previews
    in
    let search_navigation_path =
      match last_opt projection.node_routes, last_opt search_path with
      | Some { node_scroll_target = Some target; node_uuid; _ }, Some (NodeRoute requested)
        when target = requested
             && List.length projection.node_routes =
                List.length app_navigation_path + List.length search_path ->
        pop_route search_path @ [NodeRoute node_uuid]
      | _ -> search_path
    in
    let updated =
      {
        (composer_for_graph current projection.selected_graph_id) with
        app_navigation_path;
        app_navigation_previews;
        search_navigation_path;
        selected_graph = projection.graph_name;
        selected_graph_id = projection.selected_graph_id;
        journal_title_format = Option.value
          ~default:(if current.selected_graph_id = projection.selected_graph_id then current.journal_title_format else Journal.default_format)
          projection.journal_title_format;
        composer_tags = (if projection.selected_graph_id = current.selected_graph_id then current.composer_tags else []);
        composer_tag_choices = (if projection.selected_graph_id = current.selected_graph_id then current.composer_tag_choices else []);
        composer_tags_open = current.composer_tags_open && projection.selected_graph_id = current.selected_graph_id;
        graphs = projection.graphs;
        local_graph_ids;
        is_graph_encrypted = projection.is_graph_encrypted;
        is_graph_unlocked = projection.is_graph_unlocked;
        sync_state =
          (if projection.sync_connected then
             if
               projection.has_pending_semantic_operations
               || projection.has_pending_sync_request
             then SyncingState
             else SyncedState
           else OfflineState);
        applied_server_t = projection.applied_server_t;
        pending_node_deletion = (if selected_graph_changed then None else current.pending_node_deletion);
        has_pending_semantic_operations =
          projection.has_pending_semantic_operations;
        has_pending_sync_request = projection.has_pending_sync_request;
      pending_sync_error = projection.pending_sync_error;
        favorites = sidebar.favorites;
        recent_pages = sidebar.recent_pages;
        selected_page = sidebar.selected_page;
        selected_page_journal_day = sidebar.selected_page_journal_day;
        selected_page_ready = true;
        selected_page_is_tag = sidebar.selected_page_is_tag;
        selected_page_is_property = sidebar.selected_page_is_property;
        result_views_json = sidebar.result_views_json;
        properties_json = sidebar.properties_json;
        related_rows = (if root_reference_pending && not sidebar.selected_page_is_tag then current.related_rows
          else if selected_graph_changed then sidebar.related_rows else retain_shell_contents current.related_rows sidebar.related_rows);
        linked_reference_rows = (if root_reference_pending && sidebar.selected_page_is_tag then current.linked_reference_rows
          else if selected_graph_changed then sidebar.linked_reference_rows else retain_shell_contents current.linked_reference_rows sidebar.linked_reference_rows);
        task_statuses = available_task_statuses projection.task_statuses;
        task_priorities = projection.task_priorities;
        flashcards = projection.flashcards;
        flashcard_decks_json = projection.flashcard_decks_json;
        flashcard_cloze_revealed =
          (if card_changed then false else current.flashcard_cloze_revealed);
        flashcard_answer_revealed =
          (if card_changed then false else current.flashcard_answer_revealed);
        node_routes = (if selected_graph_changed then projection.node_routes else
          List.map (fun (route : node_projection) ->
            match List.find_opt (fun (previous : node_projection) -> previous.node_uuid = route.node_uuid) current.node_routes with
            | None -> route
            | Some previous ->
              let reference_pending = projection.pending_reference_uuid = Some route.node_uuid
                || active_projection_node_uuid <> Some route.node_uuid in
              { route with
                node_outliner_rows = retain_shell_contents previous.node_outliner_rows route.node_outliner_rows;
                node_related_rows = (if reference_pending && not route.node_is_tag then previous.node_related_rows
                  else retain_shell_contents previous.node_related_rows route.node_related_rows);
                node_linked_reference_rows = (if reference_pending && route.node_is_tag then previous.node_linked_reference_rows
                  else retain_shell_contents previous.node_linked_reference_rows route.node_linked_reference_rows) }) projection.node_routes);
        navigation_root_rows = (if projection.node_routes = [] then projected_rows
          else if selected_graph_changed then projection.journal_outliner_rows
          else retain_shell_contents current.navigation_root_rows projection.journal_outliner_rows);
        empty_journals = projection.empty_journals;
        journal_tasks;
        task_date_editor = (if selected_graph_changed then None else current.task_date_editor);
        journal_outliner_rows = journal_rows;
        outliner_editing = snapshot_outliner_editing current projection;
        outliner_autocomplete = snapshot_autocomplete current projection;
        outliner_autocomplete_candidates =
          snapshot_autocomplete_candidates current projection;
        outliner_selected_block_ids =
          projection.projection_outliner_selected_block_ids;
        outliner_selected_task_block_ids = projection.projection_outliner_selected_task_block_ids;
        has_older_journals;
        outliner_section_markers = journal_section_markers projected_rows;
        outliner_rows = projected_rows;
      }
    in
    let searched =
      if projection.projection_search_query = current.search_query then
        {
          updated with
          search_result_pages = [projection.search_results];
          search_result_count = List.length projection.search_results;
          search_has_more = projection.search_has_more;
          search_loading = false;
          search_loading_more = false;
        }
      else updated
    in
    match projection.selected_graph_id with
    | None ->
      {
        searched with
        graph_password_open = false;
        graph_password = "";
      }
    | Some _ ->
      if projection.is_graph_unlocked then
        {
          searched with
          graph_password_open = false;
          graph_password = "";
        }
      else if selected_graph_changed && projection.is_graph_encrypted then
        {
          searched with
          graph_password_open = true;
          graph_password = "";
          effect_error = None;
          unlock_previous_graph_id = current.selected_graph_id;
        }
      else searched
  end
