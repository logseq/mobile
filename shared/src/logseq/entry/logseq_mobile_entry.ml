let () =
  if not (Native_bridge.linked ()) then
    failwith "OCaml/LUI native bridge failed to link";
  let host = Mobile_session.start ~show_journal_tasks:Native_bridge.show_journal_tasks
    ~all_tasks_request:Native_bridge.all_tasks_request ~task_lookback:Native_bridge.task_lookback
    ~show_notifications:Native_bridge.show_notifications Native_crypto.call_raw in
  Native_bridge.set_search_index_source (fun () ->
    Mobile_graph.pending_search_index host.database.graph)
