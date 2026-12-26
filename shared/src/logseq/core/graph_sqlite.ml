module Db = Sqlite3

let fail connection operation =
  failwith
    ("SQLite error while " ^ operation ^ ": " ^ Db.errmsg connection)

let check connection operation code =
  match code with
  | Db.Rc.OK | Db.Rc.DONE -> ()
  | _ -> fail connection operation

let open_db path =
  try
    let connection = Db.db_open path in
    Db.busy_timeout connection 5000;
    connection
  with Db.Error message ->
    failwith ("SQLite error while opening graph database: " ^ message)

let with_db path f =
  let connection = open_db path in
  Fun.protect
    ~finally:(fun () -> ignore (Db.db_close connection))
    (fun () -> f connection)

let execute connection sql =
  check connection "executing graph SQL" (Db.exec connection sql)

let prepare connection sql =
  try Db.prepare connection sql
  with Db.Error message ->
    failwith ("SQLite error while preparing graph SQL: " ^ message)

let with_statement connection sql f =
  let statement = prepare connection sql in
  Fun.protect
    ~finally:(fun () -> ignore (Db.finalize statement))
    (fun () -> f statement)

let bind_values connection statement values =
  check connection "binding graph SQL" (Db.bind_values statement values)

let transaction connection f =
  execute connection "BEGIN IMMEDIATE";
  try
    let result = f () in
    execute connection "COMMIT";
    result
  with error ->
    ignore (Db.exec connection "ROLLBACK");
    raise error

let command connection sql values =
  with_statement connection sql (fun statement ->
    bind_values connection statement values;
    check connection "executing graph statement" (Db.step statement))

let batch connection sql rows =
  transaction connection (fun () ->
    with_statement connection sql (fun statement ->
      List.iter
        (fun values ->
          bind_values connection statement values;
          check connection "writing graph row" (Db.step statement);
          check connection "resetting graph statement" (Db.reset statement);
          check connection "clearing graph bindings"
            (Db.clear_bindings statement))
        rows))

let query connection sql values decode =
  with_statement connection sql (fun statement ->
    bind_values connection statement values;
    let rec loop rows =
      match Db.step statement with
      | Db.Rc.ROW -> loop (decode statement :: rows)
      | Db.Rc.DONE -> List.rev rows
      | _ -> fail connection "reading graph rows"
    in
    loop [])

let ensure_app_schema connection =
  let existing =
    match
      query connection
        "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name IN \
         ('logseq_pending_ops', 'logseq_pending_op_dependencies', \
         'logseq_sync_state', 'logseq_pending_txs', 'logseq_local_properties')"
        []
        (fun row -> Db.column_int row 0)
    with
    | count :: _ -> count
    | [] -> 0
  in
  if existing < 5 then
    List.iter
      (execute connection)
      [
        "CREATE TABLE IF NOT EXISTS logseq_pending_ops (sequence INTEGER \
         PRIMARY KEY AUTOINCREMENT, operation_id TEXT NOT NULL UNIQUE, base_t \
         INTEGER NOT NULL, state TEXT NOT NULL, intent TEXT NOT NULL)";
        "CREATE TABLE IF NOT EXISTS logseq_pending_op_dependencies \
         (operation_id TEXT NOT NULL, depends_on_operation_id TEXT NOT NULL, \
         PRIMARY KEY (operation_id, depends_on_operation_id), FOREIGN KEY \
         (operation_id) REFERENCES logseq_pending_ops(operation_id) ON \
         DELETE CASCADE, FOREIGN KEY (depends_on_operation_id) REFERENCES \
         logseq_pending_ops(operation_id) ON DELETE CASCADE)";
        "CREATE TABLE IF NOT EXISTS logseq_sync_state (key TEXT PRIMARY \
         KEY, value TEXT NOT NULL)";
        "CREATE TABLE IF NOT EXISTS logseq_pending_txs (operation_id TEXT \
         PRIMARY KEY, tx TEXT NOT NULL, reversed_tx TEXT NOT NULL)";
        "CREATE TABLE IF NOT EXISTS logseq_local_properties (uuid TEXT NOT NULL, \
         attr TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (uuid, attr))";
      ]

let with_app_db path f =
  with_db path (fun connection ->
    ensure_app_schema connection;
    f connection)

let prepare_staging path =
  with_db path (fun connection ->
    execute connection
      "CREATE TABLE kvs (addr INTEGER PRIMARY KEY, content TEXT, addresses \
       JSON)";
    ensure_app_schema connection)

let copy_app_tables source destination =
  with_db source ensure_app_schema;
  with_app_db destination (fun connection ->
    command connection "ATTACH DATABASE ? AS app_source" [ Db.Data.TEXT source ];
    Fun.protect
      ~finally:(fun () -> execute connection "DETACH DATABASE app_source")
      (fun () ->
        transaction connection (fun () ->
          List.iter
            (execute connection)
            [
              "INSERT INTO main.logseq_pending_ops (sequence, \
               operation_id, base_t, state, intent) SELECT sequence, \
               operation_id, base_t, state, intent FROM \
               app_source.logseq_pending_ops ORDER BY sequence";
              "INSERT INTO main.logseq_pending_op_dependencies \
               (operation_id, depends_on_operation_id) SELECT operation_id, \
               depends_on_operation_id FROM \
               app_source.logseq_pending_op_dependencies";
              "INSERT INTO main.logseq_sync_state (key, value) SELECT \
               key, value FROM app_source.logseq_sync_state";
              "INSERT INTO main.logseq_pending_txs (operation_id, tx, reversed_tx) \
               SELECT operation_id, tx, reversed_tx FROM app_source.logseq_pending_txs";
              "INSERT INTO main.logseq_local_properties (uuid, attr, value) \
               SELECT uuid, attr, value FROM app_source.logseq_local_properties";
            ])))

let nullable_text value =
  match value with Some text -> Db.Data.TEXT text | None -> Db.Data.NULL

let decode_row statement =
  ( Db.column_text statement 0
  , match Db.column statement 1 with
    | Db.Data.NULL -> None
    | _ -> Some (Db.column_text statement 1) )

let append_staging_rows connection rows =
  with_statement connection
    "INSERT INTO kvs (addr, content, addresses) VALUES (?, ?, ?) ON \
     CONFLICT(addr) DO UPDATE SET content = excluded.content, addresses = \
     excluded.addresses"
    (fun statement ->
      List.iter
        (fun (row : Snapshot.snapshot_row) ->
          bind_values connection statement
            [
              Db.Data.INT (Int64.of_int row.addr);
              Db.Data.TEXT row.content;
              nullable_text row.addresses;
            ];
          check connection "writing graph row" (Db.step statement);
          check connection "resetting graph statement" (Db.reset statement);
          check connection "clearing graph bindings"
            (Db.clear_bindings statement))
        rows)

let append_staging_on connection rows =
  append_staging_rows connection rows

let append_staging path rows =
  with_db path (fun connection ->
    transaction connection (fun () -> append_staging_on connection rows))

let read_stored_row_on connection address =
  match
    query connection
      "SELECT content, addresses FROM kvs WHERE addr = ?"
      [ Db.Data.INT (Int64.of_int address) ]
      decode_row
  with
  | row :: _ -> Some row
  | [] -> None

let read_stored_row path address =
  with_db path (fun connection -> read_stored_row_on connection address)

let list_stored_addresses_on connection =
  query connection "SELECT addr FROM kvs ORDER BY addr" []
    (fun statement -> Db.column_int statement 0)

let list_stored_addresses path =
  with_db path (fun connection -> list_stored_addresses_on connection)

let delete_stored_addresses_on connection addresses =
  with_statement connection "DELETE FROM kvs WHERE addr = ?" (fun statement ->
    List.iter
      (fun address ->
        bind_values connection statement
          [ Db.Data.INT (Int64.of_int address) ];
        check connection "deleting graph row" (Db.step statement);
        check connection "resetting delete statement" (Db.reset statement);
        check connection "clearing delete bindings"
          (Db.clear_bindings statement))
      addresses)

let delete_stored_addresses path addresses =
  with_db path (fun connection ->
    transaction connection (fun () ->
        delete_stored_addresses_on connection addresses))

type graph_reader =
  { connection : Db.db
  ; statement : Db.stmt
  }

let close_reader reader =
  ignore (Db.finalize reader.statement);
  ignore (Db.db_close reader.connection)

let open_reader path =
  let connection = open_db path in
  try
    let reader =
      {
        connection;
        statement =
          prepare connection
            "SELECT content, addresses FROM kvs WHERE addr = ?";
      }
    in
    Gc.finalise close_reader reader;
    reader
  with error ->
    ignore (Db.db_close connection);
    raise error

let reader_row reader address =
  let connection = reader.connection in
  let statement = reader.statement in
  Fun.protect
    ~finally:(fun () -> ignore (Db.reset statement))
    (fun () ->
      check connection "binding graph address" (Db.bind_int statement 1 address);
      match Db.step statement with
      | Db.Rc.ROW -> Some (decode_row statement)
      | Db.Rc.DONE -> None
      | _ -> fail connection "reading graph node")

let write_pending connection operation_id base_t state intent =
    command connection
      "INSERT INTO logseq_pending_ops (operation_id, base_t, state, \
       intent) VALUES (?, ?, ?, ?) ON CONFLICT(operation_id) DO UPDATE SET \
       base_t = excluded.base_t, state = excluded.state, intent = \
       excluded.intent"
      [
        Db.Data.TEXT operation_id;
        Db.Data.INT (Int64.of_int base_t);
        Db.Data.TEXT state;
        Db.Data.TEXT intent;
      ]

let store_pending path operation_id base_t state intent =
  with_app_db path (fun connection -> write_pending connection operation_id base_t state intent)

let find_pending path operation_id =
  with_app_db path (fun connection ->
    match
      query connection
        "SELECT operation_id, base_t, state, intent FROM \
         logseq_pending_ops WHERE operation_id = ? LIMIT 1"
        [ Db.Data.TEXT operation_id ]
        (fun statement ->
          ( Db.column_text statement 0
          , Db.column_int statement 1
          , Db.column_text statement 2
          , Db.column_text statement 3 ))
    with
    | row :: _ -> Some row
    | [] -> None)

let list_pending path =
  with_app_db path (fun connection ->
    query connection
      "SELECT operation_id, base_t, state, intent FROM \
       logseq_pending_ops ORDER BY sequence"
      []
      (fun statement ->
        ( Db.column_text statement 0
        , Db.column_int statement 1
        , Db.column_text statement 2
        , Db.column_text statement 3 )))

let set_pending_state path operation_id state =
  with_app_db path (fun connection ->
    command connection
      "UPDATE logseq_pending_ops SET state = ? WHERE operation_id = ?"
      [ Db.Data.TEXT state; Db.Data.TEXT operation_id ])

let record_sync_failure path operation_id message =
  with_app_db path (fun connection ->
    let key = "pending-sync-error/" ^ operation_id in
    match message with
    | Some message -> command connection
      "INSERT INTO logseq_sync_state (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value"
      [Db.Data.TEXT key; Db.Data.TEXT message]
    | None -> command connection "DELETE FROM logseq_sync_state WHERE key = ?" [Db.Data.TEXT key])

let sync_failures path =
  with_app_db path (fun connection ->
    query connection "SELECT key, value FROM logseq_sync_state WHERE key GLOB 'pending-sync-error/*' ORDER BY rowid DESC" []
      (fun statement ->
        let key = Db.column_text statement 0 in
        String.sub key 19 (String.length key - 19), Db.column_text statement 1))

let remove_pending path operation_id =
  with_app_db path (fun connection ->
    transaction connection (fun () ->
    command connection "DELETE FROM logseq_pending_txs WHERE operation_id = ?"
      [ Db.Data.TEXT operation_id ];
    command connection
      "DELETE FROM logseq_pending_ops WHERE operation_id = ?"
      [ Db.Data.TEXT operation_id ];
    command connection "DELETE FROM logseq_sync_state WHERE key = ?"
      [Db.Data.TEXT ("pending-sync-error/" ^ operation_id)]))

let write_pending_tx connection operation_id tx reversed_tx =
    command connection
      "INSERT INTO logseq_pending_txs (operation_id, tx, reversed_tx) VALUES (?, ?, ?) \
       ON CONFLICT(operation_id) DO UPDATE SET tx = excluded.tx, reversed_tx = excluded.reversed_tx"
      [ Db.Data.TEXT operation_id; Db.Data.TEXT tx; Db.Data.TEXT reversed_tx ]

let store_pending_tx path operation_id tx reversed_tx =
  with_app_db path (fun connection -> write_pending_tx connection operation_id tx reversed_tx)

let write_local_properties connection properties =
  List.iter (fun (uuid, attr, value) -> command connection
    "INSERT INTO logseq_local_properties (uuid, attr, value) VALUES (?, ?, ?) \
     ON CONFLICT(uuid, attr) DO UPDATE SET value = excluded.value"
    [Db.Data.TEXT uuid; Db.Data.TEXT attr; Db.Data.TEXT value]) properties

let store_local_properties path properties =
  with_app_db path (fun connection ->
    transaction connection (fun () -> write_local_properties connection properties))

let local_properties path =
  with_app_db path (fun connection -> query connection
    "SELECT uuid, attr, value FROM logseq_local_properties ORDER BY uuid, attr" []
    (fun statement -> Db.column_text statement 0, Db.column_text statement 1, Db.column_text statement 2))

let store_resolved_pending ?(local_properties = []) path operation_id base_t state intent tx reversed_tx =
  with_app_db path (fun connection ->
    transaction connection (fun () ->
      write_pending connection operation_id base_t state intent;
      write_pending_tx connection operation_id tx reversed_tx;
      write_local_properties connection local_properties))

let pending_tx path operation_id =
  with_app_db path (fun connection ->
    match query connection "SELECT tx, reversed_tx FROM logseq_pending_txs WHERE operation_id = ?"
            [ Db.Data.TEXT operation_id ]
            (fun statement -> Db.column_text statement 0, Db.column_text statement 1) with
    | [] -> None
    | value :: _ -> Some value)

let ensure_search_schema connection =
  let existing =
    match
      query connection
        "SELECT coalesce(sum(CASE WHEN name = 'blocks_title_nocase_idx' THEN -10 ELSE 1 END), 0) \
         FROM sqlite_master WHERE (type = 'table' AND name IN \
         ('search_metadata', 'blocks', 'blocks_fts')) OR (type = 'trigger' \
         AND name IN ('blocks_ad', 'blocks_ai', 'blocks_au')) OR (type = 'index' \
         AND name = 'blocks_title_nocase_idx')"
        []
        (fun row -> Db.column_int row 0)
    with
    | count :: _ -> count
    | [] -> 0
  in
  if existing < 6 then
    List.iter
      (execute connection)
      [
        "CREATE TABLE IF NOT EXISTS search_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)";
        "CREATE TABLE IF NOT EXISTS blocks (id TEXT NOT NULL PRIMARY KEY, \
         title TEXT NOT NULL, page TEXT)";
        "CREATE VIRTUAL TABLE IF NOT EXISTS blocks_fts USING fts5(id, title, \
         page, tokenize=\"trigram\")";
        "DROP INDEX IF EXISTS blocks_title_nocase_idx";
        "CREATE TRIGGER IF NOT EXISTS blocks_ad AFTER DELETE ON blocks BEGIN \
         DELETE FROM blocks_fts WHERE id = old.id; END";
        "CREATE TRIGGER IF NOT EXISTS blocks_ai AFTER INSERT ON blocks BEGIN \
         INSERT INTO blocks_fts (id, title, page) VALUES (new.id, new.title, \
         new.page); END";
        "CREATE TRIGGER IF NOT EXISTS blocks_au AFTER UPDATE ON blocks BEGIN \
         DELETE FROM blocks_fts WHERE id = old.id; INSERT INTO blocks_fts (id, \
         title, page) VALUES (new.id, new.title, new.page); END";
      ]

let with_search_db path f =
  with_db path (fun connection ->
    ensure_search_schema connection;
    f connection)

let search_open path = with_db path ensure_search_schema

let search_upsert path rows =
  with_search_db path (fun connection ->
    batch connection
      "INSERT INTO blocks (id, title, page) VALUES (?, ?, ?) ON \
       CONFLICT(id) DO UPDATE SET (title, page) = (excluded.title, \
       excluded.page)"
      (List.map
         (fun (id, title, page) ->
           [ Db.Data.TEXT id; Db.Data.TEXT title; Db.Data.TEXT page ])
         rows))

let search_delete path ids =
  with_search_db path (fun connection ->
    batch connection "DELETE FROM blocks WHERE id = ?"
      (List.map (fun id -> [ Db.Data.TEXT id ]) ids))

let search_query path sql binds =
  with_search_db path (fun connection ->
    query connection sql
      (List.map (fun bind -> Db.Data.TEXT bind) binds)
      (fun statement ->
        ( Db.column_text statement 0
        , Db.column_text statement 1
        , Db.column_text statement 2 )))

(* Root and tail identify the persisted graph without reading index nodes.
   Pending intents identify the optimistic projection layered on that graph.
   Bump the version when row contents or eligibility change. *)
let search_source_version path =
  with_app_db path (fun connection ->
    let roots = query connection
      "SELECT addr, content, addresses FROM kvs WHERE addr IN (0, 1) ORDER BY addr" []
      (fun row -> (Db.column_int row 0, Db.column_text row 1, Db.column row 2)) in
    if not (List.exists (fun (addr, _, _) -> addr = 0) roots) then None
    else
      let pending = query connection
        "SELECT operation_id, base_t, state, intent FROM logseq_pending_ops ORDER BY sequence" []
        (fun row -> (Db.column_text row 0, Db.column_int row 1,
          Db.column_text row 2, Db.column_text row 3)) in
      Some (Digest.to_hex (Digest.string
        (Marshal.to_string ("search-index-v4", roots, pending) []))))

let search_version path =
  with_search_db path (fun connection ->
    match query connection "SELECT value FROM search_metadata WHERE key = 'source'" []
      (fun row -> Db.column_text row 0) with
    | value :: _ -> Some value | [] -> None)

let set_search_version path version =
  with_search_db path (fun connection ->
    match version with
    | None -> command connection "DELETE FROM search_metadata WHERE key = 'source'" []
    | Some value -> command connection
        "INSERT INTO search_metadata(key, value) VALUES ('source', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value"
        [Db.Data.TEXT value])

let search_apply_and_set_version path ~removed ~updated ~version =
  with_search_db path (fun connection ->
    transaction connection (fun () ->
      if removed <> [] then
        with_statement connection "DELETE FROM blocks WHERE id = ?" (fun statement ->
          List.iter
            (fun id ->
              bind_values connection statement [ Db.Data.TEXT id ];
              check connection "deleting search row" (Db.step statement);
              check connection "resetting search statement" (Db.reset statement);
              check connection "clearing search bindings" (Db.clear_bindings statement))
            removed);
      if updated <> [] then
        with_statement connection
          "INSERT INTO blocks (id, title, page) VALUES (?, ?, ?) ON \
           CONFLICT(id) DO UPDATE SET (title, page) = (excluded.title, \
           excluded.page)"
          (fun statement ->
            List.iter
              (fun (id, title, page) ->
                bind_values connection statement
                  [ Db.Data.TEXT id; Db.Data.TEXT title; Db.Data.TEXT page ];
                check connection "upserting search row" (Db.step statement);
                check connection "resetting search statement" (Db.reset statement);
                check connection "clearing search bindings" (Db.clear_bindings statement))
              updated);
      match version with
      | None -> command connection "DELETE FROM search_metadata WHERE key = 'source'" []
      | Some value -> command connection
          "INSERT INTO search_metadata(key, value) VALUES ('source', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value"
          [ Db.Data.TEXT value ]))
