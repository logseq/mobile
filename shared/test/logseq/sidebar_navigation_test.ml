open Test_util

let searching width =
  { (Model.initial ()) with
    sidebar_open = true; viewport_width = width; search_open = true;
    search_query = "old query"; search_navigation_path = [Model.NodeRoute "old-search"];
    search_loading = true }

let selections_settle_search_and_keep_the_correct_sidebar_mode () =
  List.iter (fun width ->
    List.iter (fun action ->
      let selected = Model.update (searching width) action in
      check (not selected.search_open);
      check_eq "" selected.search_query;
      check_eq [] selected.search_navigation_path;
      check (not selected.search_loading);
      check_eq (width >= 600) selected.sidebar_open)
      [Model.SelectSidebarPage "note"; Model.ShowJournals; Model.ShowGraphs;
       Model.ShowFlashcards; Model.ShowTasks; Model.ShowNotifications]) [320; 600; 800]

let unavailable_graph_does_not_dismiss_the_current_search () =
  let before = searching 800 in
  let after = Model.update before (Model.SelectSidebarGraph "missing") in
  check after.search_open;
  check_eq before.search_query after.search_query;
  check_eq before.search_navigation_path after.search_navigation_path

let cases = [
  case "sidebar selections settle search and preserve responsive mode"
    selections_settle_search_and_keep_the_correct_sidebar_mode;
  case "unavailable graphs preserve search" unavailable_graph_does_not_dismiss_the_current_search;
]
