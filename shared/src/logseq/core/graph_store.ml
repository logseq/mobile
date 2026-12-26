module Ds = Datascript

let staging_path active_path = active_path ^ ".import"

let protect operation f =
  try
    f ();
    Ok ()
  with error -> Error (operation ^ ": " ^ Printexc.to_string error)

let begin_import active_path =
  let staging = staging_path active_path in
  protect "prepare graph snapshot staging database" (fun () ->
      if Sys.file_exists staging then Sys.remove staging;
      Graph_sqlite.prepare_staging staging;
      if Sys.file_exists active_path then
        Graph_sqlite.copy_app_tables active_path staging)

let append_rows active_path rows =
  try
    if rows <> [] then
      Graph_sqlite.append_staging (staging_path active_path) rows;
    Ok ()
  with error ->
    Error ("append graph snapshot rows: " ^ Printexc.to_string error)

let activate active_path =
  let staging = staging_path active_path in
  protect "activate graph snapshot" (fun () ->
      if not (Sys.file_exists staging) then
        invalid_arg "snapshot staging database is missing";
      Unix.rename staging active_path)

let read_row path addr =
  try Ok (Graph_sqlite.read_stored_row path addr)
  with error ->
    Error ("read graph snapshot row: " ^ Printexc.to_string error)

let int_of_address address =
  match int_of_string_opt address with
  | Some number -> number
  | None ->
    invalid_arg
      ("Logseq graph storage address is not an integer: " ^ address)

let storage_with_paths read_path write_path =
  (* Retain one lazy reader so replacement snapshots cannot mix index nodes. *)
  let reader = lazy (Graph_sqlite.open_reader read_path) in
  {
    Ds.storage_store =
      (fun entries ->
        Graph_sqlite.append_staging write_path
          (List.map
             (fun (address, payload) ->
               let content, addresses = Storage_codec.encode None payload in
               {
                 Snapshot.addr = int_of_address address;
                 content;
                 addresses;
               })
             entries));
    storage_restore =
      (fun address ->
        match Graph_sqlite.reader_row (Lazy.force reader) (int_of_address address) with
        | None -> None
        | Some (content, addresses) ->
          Some (Storage_codec.decode addresses content));
    storage_list_addresses =
      (fun () ->
        List.map string_of_int
          (Graph_sqlite.list_stored_addresses read_path));
    storage_delete =
      (fun addresses ->
        Graph_sqlite.delete_stored_addresses write_path
          (List.map int_of_address addresses));
  }

type connection_scope =
  { path : string
  ; active : Sqlite3.db option ref
  }

let make_connection_scope path = { path; active = ref None }

let storage_with_scope path =
  let active = ref None in
  let reader = lazy (Graph_sqlite.open_reader path) in
  let encode entries =
    List.map
      (fun (address, payload) ->
        let content, addresses = Storage_codec.encode None payload in
        {
          Snapshot.addr = int_of_address address;
          content;
          addresses;
        })
      entries
  in
  let storage =
    {
      Ds.storage_store =
        (fun entries ->
          let rows = encode entries in
          match !active with
          | Some connection ->
            Graph_sqlite.append_staging_on connection rows
          | None ->
            Graph_sqlite.with_db path (fun connection ->
                Graph_sqlite.transaction connection (fun () ->
                    Graph_sqlite.append_staging_on connection rows)));
      storage_restore =
        (fun address ->
          let address = int_of_address address in
          match !active with
          | Some connection ->
            (match Graph_sqlite.read_stored_row_on connection address with
             | None -> None
             | Some (content, addresses) ->
               Some (Storage_codec.decode addresses content))
          | None ->
            (match
               Graph_sqlite.reader_row (Lazy.force reader) address
             with
             | None -> None
             | Some (content, addresses) ->
               Some (Storage_codec.decode addresses content)));
      storage_list_addresses =
        (fun () ->
          let addresses =
            match !active with
            | Some connection ->
              Graph_sqlite.list_stored_addresses_on connection
            | None -> Graph_sqlite.list_stored_addresses path
          in
          List.map string_of_int addresses);
      storage_delete =
        (fun addresses ->
          let addresses = List.map int_of_address addresses in
          match !active with
          | Some connection ->
            Graph_sqlite.delete_stored_addresses_on connection addresses
          | None ->
            Graph_sqlite.delete_stored_addresses path addresses);
    }
  in
  storage, { path; active }

let storage path = fst (storage_with_scope path)

let write_checkpoint path checkpoint =
  try
    Graph_sqlite.with_db path (fun connection ->
        Graph_sqlite.transaction connection (fun () ->
            match
              Sync_checkpoint_store.write_database connection checkpoint
            with
            | Ok () -> ()
            | Error message -> raise (Failure message)));
    Ok ()
  with
  | Failure message -> Error message
  | error ->
    Error ("write sync checkpoint: " ^ Printexc.to_string error)

exception Rollback of string

let commit_report_with_checkpoint scope conn path (report : Ds.tx_report)
    checkpoint =
  try
    Graph_sqlite.with_db path (fun connection ->
        Graph_sqlite.transaction connection (fun () ->
            (match Sync_checkpoint_store.write_database connection checkpoint with
             | Ok () -> ()
             | Error message -> raise (Rollback message));
            scope.active := Some connection;
            Fun.protect
              ~finally:(fun () -> scope.active := None)
              (fun () -> ignore (Ds.apply_report conn report))));
    Ok ()
  with
  | Rollback message -> Error message
  | error -> Error ("commit sync checkpoint: " ^ Printexc.to_string error)

let import_storage active_path = storage (staging_path active_path)

let restore_db path =
  try
    match Ds.restore (storage path) with
    | Some db -> Ok db
    | None -> Error "graph storage has no DataScript root"
  with error ->
    Error ("restore graph DataScript db: " ^ Printexc.to_string error)

let restore_conn_with_scope path =
  try
    let storage, scope = storage_with_scope path in
    match Ds.restore_conn storage with
    | Some conn -> Ok (conn, scope)
    | None -> Error "graph storage has no DataScript root"
  with error ->
    Error
      ("restore graph DataScript connection: " ^ Printexc.to_string error)

let restore_conn path =
  Result.map fst (restore_conn_with_scope path)
