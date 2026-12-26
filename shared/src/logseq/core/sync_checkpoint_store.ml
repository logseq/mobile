module Db = Sqlite3

type read_error =
  | Corrupt_database of Db.Rc.t * string
  | Read_failure of string

let read_error_message = function
  | Corrupt_database (_, message) | Read_failure message -> message

let rc_result db rc =
  if Db.Rc.is_success rc then Ok () else Error (Db.errmsg db)

let rc_read_result db rc =
  if Db.Rc.is_success rc then Ok ()
  else
    let message = Db.errmsg db in
    match rc with
    | Db.Rc.CORRUPT | Db.Rc.NOTADB -> Error (Corrupt_database (rc, message))
    | _ -> Error (Read_failure message)

let exception_read_error db message =
  match Db.errcode db with
  | (Db.Rc.CORRUPT | Db.Rc.NOTADB) as rc -> Corrupt_database (rc, message)
  | _ -> Read_failure message

let create_sql =
  "CREATE TABLE IF NOT EXISTS sync_meta(singleton INTEGER PRIMARY KEY \
   CHECK(singleton = 1),format_version INTEGER NOT NULL \
   CHECK(format_version = 1),graph_id TEXT NOT NULL CHECK(length(graph_id) > \
   0),schema_version TEXT NOT NULL CHECK(length(schema_version) > 0),\
   applied_server_t INTEGER NOT NULL CHECK(applied_server_t >= 0))"

let expected_columns =
  [
    (Some "singleton", Some "INTEGER", Some "0", Some "1");
    (Some "format_version", Some "INTEGER", Some "1", Some "0");
    (Some "graph_id", Some "TEXT", Some "1", Some "0");
    (Some "schema_version", Some "TEXT", Some "1", Some "0");
    (Some "applied_server_t", Some "INTEGER", Some "1", Some "0");
  ]

let table_contract db =
  let columns = ref [] in
  match
    rc_read_result db
      (Db.exec db "PRAGMA table_info(sync_meta)" ~cb:(fun row _ ->
         if Array.length row >= 6 then
           columns := (row.(1), row.(2), row.(3), row.(5)) :: !columns))
  with
  | Error _ as error -> error
  | Ok () ->
    if List.rev !columns = expected_columns then Ok ()
    else Error (Read_failure "unexpected sync_meta table contract")

let table_exists db =
  let found = ref false in
  match
    Db.exec db
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = \
       'sync_meta'"
      ~cb:(fun _ _ -> found := true)
  with
  | rc when Db.Rc.is_success rc -> Ok !found
  | rc -> rc_read_result db rc |> Result.map (fun () -> !found)

let ensure_schema db =
  match rc_result db (Db.exec db create_sql) with
  | Error _ as error -> error
  | Ok () -> table_contract db |> Result.map_error read_error_message

let read_database_typed db =
  let ( let* ) = Result.bind in
  let* exists = table_exists db in
  if not exists then Ok None
  else
    let* () = table_contract db in
    let statement =
      Db.prepare
        db
        "SELECT format_version, graph_id, schema_version, applied_server_t \
         FROM sync_meta WHERE singleton = 1"
    in
    Fun.protect
      ~finally:(fun () -> ignore (Db.finalize statement))
      (fun () ->
        match Db.step statement with
        | Db.Rc.ROW ->
          let format_version = Db.column_int statement 0 in
          let graph_id = Db.column_text statement 1 in
          let schema_version = Db.column_text statement 2 in
          let applied_server_t =
            match Db.column statement 3 with
            | Db.Data.INT value ->
              if Int64.compare value 0L >= 0
                 && Int64.compare value (Int64.of_int max_int) <= 0
              then Ok (Int64.to_int value)
              else Error (Read_failure "sync_meta cursor is negative or too large")
            | _ -> Error (Read_failure "sync_meta cursor is not an integer")
          in
          let* applied_server_t = applied_server_t in
          if format_version <> 1 then
            Error (Read_failure "unsupported sync_meta format version")
          else if graph_id = "" then
            Error (Read_failure "sync_meta graph id is empty")
          else if schema_version = "" then
            Error (Read_failure "sync_meta schema version is empty")
          else
            (match Db.step statement with
             | Db.Rc.DONE ->
               Ok
                 (Some
                    (Sync_checkpoint.create graph_id schema_version
                       applied_server_t))
             | Db.Rc.ROW ->
               Error (Read_failure "sync_meta must contain exactly one row")
             | rc ->
               (match rc_read_result db rc with
                | Error _ as error -> error
                | Ok () -> Error (Read_failure "sync_meta must contain exactly one row")))
        | Db.Rc.DONE -> Ok None
        | rc ->
          (match rc_read_result db rc with
           | Error _ as error -> error
           | Ok () -> Ok None))

let read_database db =
  read_database_typed db |> Result.map_error read_error_message

type checkpoint_import =
  | Existing of Sync_checkpoint.sync_checkpoint
  | Imported

let validate checkpoint =
  if checkpoint.Sync_checkpoint.graph_id = "" then
    Error "graph sync checkpoint graph id is empty"
  else if checkpoint.schema_version = "" then
    Error "graph sync checkpoint schema version is empty"
  else if checkpoint.applied_server_t < 0 then
    Error "invalid graph sync checkpoint"
  else Ok ()

let write_database db checkpoint =
  let ( let* ) = Result.bind in
  let* () = validate checkpoint in
  let* () = ensure_schema db in
  let statement =
    Db.prepare
      db
      "INSERT INTO sync_meta(singleton, format_version, graph_id, \
       schema_version, applied_server_t) VALUES(1, 1, ?, ?, ?) ON \
       CONFLICT(singleton) DO UPDATE SET format_version = \
       excluded.format_version, graph_id = excluded.graph_id, schema_version \
       = excluded.schema_version, applied_server_t = \
       excluded.applied_server_t"
  in
  Fun.protect
    ~finally:(fun () -> ignore (Db.finalize statement))
    (fun () ->
      let bind =
        Db.bind_text statement 1 checkpoint.graph_id
        |> fun rc ->
        if not (Db.Rc.is_success rc) then rc
        else
          Db.bind_text statement 2 checkpoint.schema_version
          |> fun rc ->
          if not (Db.Rc.is_success rc) then rc
          else
            Db.bind_int64 statement 3
              (Int64.of_int checkpoint.applied_server_t)
      in
      match bind with
      | rc when not (Db.Rc.is_success rc) -> Error (Db.errmsg db)
      | _ ->
        (match Db.step statement with
         | Db.Rc.DONE -> Ok ()
         | rc -> rc_result db rc))

let transaction db f =
  match rc_result db (Db.exec db "BEGIN IMMEDIATE") with
  | Error _ as error -> error
  | Ok () ->
    (match f () with
     | Ok value ->
       (match rc_result db (Db.exec db "COMMIT") with
        | Ok () -> Ok value
        | Error _ as error ->
          ignore (Db.exec db "ROLLBACK");
          error)
     | Error _ as error ->
       ignore (Db.exec db "ROLLBACK");
       error)

let import_path_if_absent path checkpoint =
  try
    let db = Db.db_open ~mode:`NO_CREATE path in
    Fun.protect
      ~finally:(fun () -> ignore (Db.db_close db))
      (fun () ->
        Db.busy_timeout db 5000;
        transaction db (fun () ->
            let ( let* ) = Result.bind in
            let* stored = read_database db in
            match stored with
            | Some existing -> Ok (Existing existing)
            | None ->
              let* () = write_database db checkpoint in
              Ok Imported))
  with
  | Db.Error message | Db.SqliteError message | Db.InternalError message ->
    Error ("write sync checkpoint " ^ path ^ ": " ^ message)
  | error ->
    Error ("write sync checkpoint " ^ path ^ ": " ^ Printexc.to_string error)

let read_path_typed path =
  if not (Sys.file_exists path) then Ok None
  else
    let prefix = "read sync checkpoint " ^ path ^ ": " in
    let prefixed = function
      | Corrupt_database (rc, message) ->
        Corrupt_database (rc, prefix ^ message)
      | Read_failure message -> Read_failure (prefix ^ message)
    in
    try
      let db = Db.db_open ~mode:`NO_CREATE path in
      let result =
        Fun.protect
          ~finally:(fun () -> ignore (Db.db_close db))
          (fun () ->
            try
              Db.busy_timeout db 5000;
              match rc_read_result db (Db.exec db "PRAGMA query_only = ON") with
              | Error _ as error -> error
              | Ok () -> read_database_typed db
            with
            | Db.Error message
            | Db.SqliteError message
            | Db.InternalError message ->
              Error (exception_read_error db message)
            | error -> Error (Read_failure (Printexc.to_string error)))
      in
      Result.map_error prefixed result
    with
    | Db.Error message | Db.SqliteError message | Db.InternalError message ->
      Error (Read_failure (prefix ^ message))
    | error ->
      Error (Read_failure (prefix ^ Printexc.to_string error))

let read_path path =
  read_path_typed path |> Result.map_error read_error_message
