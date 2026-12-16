module Ds = Datascript
let ( let* ) = Result.bind
let protect action = try Ok (action ()) with error -> Error (Printexc.to_string error)
let require condition message = if not condition then failwith message
let regular path = (Unix.lstat path).Unix.st_kind = Unix.S_REG
let copy source destination =
  require (regular source) ("Missing or unsafe backup file: " ^ source);
  require (not (Sys.file_exists destination)) "Backup destination already exists";
  let input = open_in_bin source in
  Fun.protect ~finally:(fun () -> close_in_noerr input) (fun () ->
    let output = open_out_gen [Open_wronly; Open_creat; Open_excl; Open_binary] 0o600 destination in
    Fun.protect ~finally:(fun () -> close_out_noerr output) (fun () ->
      let buffer = Bytes.create 65536 in
      let rec loop () = let count = Stdlib.input input buffer 0 (Bytes.length buffer) in
        if count > 0 then (Stdlib.output output buffer 0 count; loop ()) in loop ()))
let snapshot source destination =
  require (regular source) "Missing SQLite database";
  require (not (Sys.file_exists destination)) "Snapshot destination already exists";
  let src = Sqlite3.db_open ~mode:`READONLY source in
  Fun.protect ~finally:(fun () -> ignore (Sqlite3.db_close src)) (fun () ->
    let dst = Sqlite3.db_open destination in
    Fun.protect ~finally:(fun () -> ignore (Sqlite3.db_close dst)) (fun () ->
      let backup = Sqlite3.Backup.init ~dst ~dst_name:"main" ~src ~src_name:"main" in
      Fun.protect ~finally:(fun () -> ignore (Sqlite3.Backup.finish backup)) (fun () ->
        require (Sqlite3.Backup.step backup (-1) = Sqlite3.Rc.DONE) "SQLite snapshot failed");
      require (Sqlite3.exec dst "PRAGMA journal_mode=DELETE" = Sqlite3.Rc.OK) "Cannot finalize snapshot journal"))
let integrity path =
  require (regular path) "Missing SQLite database";
  let db = Sqlite3.db_open ~mode:`READONLY path in
  Fun.protect ~finally:(fun () -> ignore (Sqlite3.db_close db)) (fun () ->
    let rows = Graph_sqlite.query db "PRAGMA integrity_check" [] (fun stmt -> Sqlite3.column_text stmt 0) in
    require (rows = ["ok"]) "SQLite integrity check failed")
let relative_asset uuid kind = Filename.concat "Assets" (Api.url_encode uuid ^ "." ^ Api.url_encode (Api.normalize_asset_type kind))
let metadata db key = Option.bind (Ds.entid db "db/ident" (Ds.Keyword key)) (fun eid -> Graph_read.value db eid "kv/value")
let assets db =
  Ds.Db.datoms db Ds.Aevt ~a:"logseq.property.asset/type" ()
  |> Seq.filter (fun (datom : Ds.datom) ->
    match Graph_read.string_value (Graph_read.value db datom.e "logseq.property.asset/external-url") with
    | Some url when String.trim url <> "" -> false
    | _ -> true)
  |> Seq.map (fun (datom : Ds.datom) ->
    match Graph_read.block (fun s -> Ok s) db datom.e with
    | Some block -> block
    | None -> failwith "Invalid asset entity") |> List.of_seq
let canonical_projection staging blocks =
  let path = Filename.concat staging "projection.sqlite.fresh" in
  require (not (Sys.file_exists path)) "Projection staging already exists";
  let session = Sqlite.open_session path in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    let model = Cache_model.create (Some (Sqlite.storage session)) in
    Cache_model.upsert_blocks model blocks 0);
  Sys.rename path (Filename.concat staging "projection.sqlite")
let check_asset staging (block : Cache_model.block) =
  let kind = Option.value ~default:"" block.asset_type in
  require (kind <> "") ("Missing asset type: " ^ block.uuid);
  let relative = relative_asset block.uuid kind in
  let path = Filename.concat staging relative in
  require (regular path) ("Missing asset: " ^ block.uuid);
  Option.iter (fun size -> require ((Unix.stat path).Unix.st_size = size) ("Asset size mismatch: " ^ block.uuid)) block.asset_size;
  Option.iter (fun checksum -> require (Digest.to_hex (Digest.file path) = checksum) ("Asset checksum mismatch: " ^ block.uuid)) block.asset_checksum;
  {block with local_path = Some relative}
let validate_local db (saved : Sync_checkpoint.sync_checkpoint) graph_id =
  require (Mobile_graph.graph_is_local_only db) "Only local graph backups are supported";
  require (metadata db "logseq.kv/graph-rtc-e2ee?" <> Some (Ds.Bool true)) "Encrypted graphs cannot use unencrypted backups";
  require (saved.applied_server_t = 0) "Synced graphs cannot use local backups";
  require (saved.graph_id = graph_id && metadata db "logseq.kv/graph-uuid" = Some (Ds.Uuid graph_id)) "Checkpoint graph identity mismatch";
  let schema = match metadata db "logseq.kv/schema-version" with
    | Some (Ds.Map entries) ->
      let number key = Option.bind (List.assoc_opt (Ds.Keyword key) entries) (fun v -> Graph_read.int_value (Some v)) in
      (match number "major", number "minor" with
       | Some major, Some minor -> string_of_int major ^ "." ^ string_of_int minor
       | _ -> failwith "Invalid graph schema version")
    | _ -> failwith "Missing graph schema version" in
  require (saved.schema_version = schema) "Checkpoint schema mismatch"
let load_checkpoint path =
  require (regular path && (Unix.stat path).Unix.st_size <= 1024 * 1024) "Invalid checkpoint file";
  match Sync_checkpoint.load_checkpoint path with
  | Ok (Some saved) -> saved
  | Ok None -> failwith "Missing checkpoint"
  | Error message -> failwith message
let prepare ~active_path ~projection_path:_ ~graph_id ~staging_path ~(model : Cache_model.model) =
  protect (fun () ->
    require (Sys.is_directory staging_path && Array.length (Sys.readdir staging_path) = 0) "Backup staging must be empty";
    let checkpoint = Filename.concat (Filename.dirname active_path) "sync.checkpoint" in
    let db = match Graph_store.restore_db active_path with Ok db -> db | Error e -> failwith e in
    let saved = load_checkpoint checkpoint in
    validate_local db saved graph_id;
    snapshot active_path (Filename.concat staging_path "graph.sqlite");
    copy checkpoint (Filename.concat staging_path "sync.checkpoint");
    Unix.mkdir (Filename.concat staging_path "Assets") 0o700;
    let blocks = List.map (fun (block : Cache_model.block) ->
      let kind = Option.value ~default:"" block.asset_type in
      require (kind <> "") ("Missing asset type: " ^ block.uuid);
      let relative = relative_asset block.uuid kind in
      let local = Option.bind (Cache_model.read_block model block.uuid) (fun cached ->
        if cached.asset_checksum = block.asset_checksum then cached.local_path else None) in
      let resolve path = Asset_files.resolve_legacy_path ~migrate:false (Some checkpoint) graph_id path in
      let candidates = List.sort_uniq String.compare (List.map resolve (Option.to_list local @ [relative])) in
      let matches path = try
        regular path
        && Option.fold ~none:true ~some:(fun size -> (Unix.stat path).Unix.st_size = size) block.asset_size
        && Option.fold ~none:true ~some:(fun checksum -> Digest.to_hex (Digest.file path) = checksum) block.asset_checksum
        with _ -> false in
      let source = match List.find_opt matches candidates with Some path -> path | None -> failwith ("Missing or corrupt asset: " ^ block.uuid) in
      copy source (Filename.concat staging_path relative);
      check_asset staging_path block) (assets db) in
    canonical_projection staging_path blocks)
let restore ~staging_path ~graph_id ~original_graph_id ~name =
  let active = Filename.concat staging_path "graph.sqlite" in
  let checkpoint = Filename.concat staging_path "sync.checkpoint" in
  let* saved = protect (fun () -> load_checkpoint checkpoint) in
  let* () = protect (fun () -> require (Ref_text.is_uuid graph_id) "Invalid graph UUID"; integrity active) in
  let* conn = Graph_store.restore_conn active in
  let* () = protect (fun () ->
    validate_local (Ds.conn_db conn) saved original_graph_id;
    require (String.trim name <> "") "Missing restored graph name";
    require (metadata (Ds.conn_db conn) "logseq.kv/graph-uuid" = Some (Ds.Uuid saved.graph_id)) "Checkpoint graph identity mismatch";
    require (graph_id <> saved.graph_id) "Restore requires a new graph UUID";
    let blocks = List.map (check_asset staging_path) (assets (Ds.conn_db conn)) in
    canonical_projection staging_path blocks;
    let kv = Graph_bootstrap.kv in
    ignore (Ds.transact_conn conn [kv "logseq.kv/graph-uuid" (Ds.Uuid graph_id); kv "logseq.kv/graph-name" (Ds.String name);
      kv "logseq.kv/local-graph-uuid" (Ds.Uuid (Graph_bootstrap.fresh_local_graph_uuid ()));
      kv "logseq.kv/graph-remote?" (Ds.Bool false); kv "logseq.kv/graph-rtc-e2ee?" (Ds.Bool false)])) in
  Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create graph_id saved.schema_version 0)
