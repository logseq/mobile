open Test_util

module Mobile = Mobile_graph
module Checkpoint = Sync_checkpoint
module Store = Graph_store
module Sqlite = Graph_sqlite
module Bootstrap = Graph_bootstrap
module Ds = Datascript

let expect_ok ?(msg = "expected Ok") = function
  | Ok value -> value
  | Error message -> fail (msg ^ ": " ^ message)

let expect_error = function
  | Error _ -> ()
  | Ok _ -> fail "expected Error"

let remove_if_exists path =
  if Sys.file_exists path then Sys.remove path

let write_file path contents =
  let channel = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr channel)
    (fun () -> output_string channel contents)

let create_graph_db dir graph_id applied_server_t =
  let active = Filename.concat dir "graph.sqlite" in
  Sqlite.prepare_staging active;
  ignore
    (Ds.store
       (Ds.empty_db ~schema:Bootstrap.native_schema
          ~storage:(Store.storage active) ()));
  expect_ok
    (Store.write_checkpoint active
       (Checkpoint.create graph_id "1" applied_server_t));
  active

let legacy_path dir = Filename.concat dir "checkpoint"

let ledger_path dir = Filename.concat dir "migration.sqlite"

let migration_names path =
  let db = Sqlite3.db_open ~mode:`NO_CREATE path in
  Fun.protect
    ~finally:(fun () -> ignore (Sqlite3.db_close db))
    (fun () ->
      let names = ref [] in
      let rc =
        Sqlite3.exec db "SELECT name FROM migrations ORDER BY name"
          ~cb:(fun row _ -> names := Option.value ~default:"" row.(0) :: !names)
      in
      if not (Sqlite3.Rc.is_success rc) then
        fail ("read migration ledger: " ^ Sqlite3.errmsg db);
      List.rev !names)

let legacy_checkpoint_migrates_once_and_restart_uses_sqlite () =
  Mobile_graph_test.with_directory (fun dir ->
      Mobile_graph_test.prepare_graph dir;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_path dir in
      let host = Mobile_graph_test.host () in
      expect_ok (Mobile.open_graph host (Mobile_graph_test.open_payload dir false));
      check_eq
        (Option.map
           (fun (opened : Mobile.mobile_graph_runtime) -> opened.graph_id)
           !(host.current))
        (Some "graph");
      check ~msg:"legacy file is removed after the SQLite checkpoint commits"
        (not (Sys.file_exists legacy));
      check_eq ~msg:"legacy file no longer holds the moved checkpoint"
        (Checkpoint.load_checkpoint legacy) (Ok None);
      check_eq ~msg:"SQLite holds the migrated checkpoint"
        (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 7)));
      check_eq ~msg:"named migration ledger records the step"
        (migration_names (ledger_path dir))
        [ Graph_migrations.checkpoint_migration ];
      (* Restart reuses SQLite and does not reimport a legacy file recreated
         by an older build. *)
      expect_ok
        (Checkpoint.save_checkpoint_atomic legacy
           (Checkpoint.create "graph" "1" 99));
      let restarted = Mobile_graph_test.host () in
      expect_ok
        (Mobile.open_graph restarted (Mobile_graph_test.open_payload dir false));
      check_eq ~msg:"stale legacy bytes never replace the newer SQLite cursor"
        (Mobile.sync_cursor restarted) (Some 7);
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 7))))

let valid_sqlite_wins_over_malformed_legacy_without_ledger () =
  Mobile_graph_test.with_directory (fun dir ->
      let active = create_graph_db dir "graph" 8 in
      let legacy = legacy_path dir in
      write_file legacy "not a checkpoint";
      check ~msg:"no ledger exists before the first open"
        (not (Sys.file_exists (ledger_path dir)));
      let host = Mobile_graph_test.host () in
      expect_ok (Mobile.open_graph host (Mobile_graph_test.open_payload dir false));
      check_eq (Mobile.sync_cursor host) (Some 8);
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 8)));
      check ~msg:"malformed leftover legacy file is removed"
        (not (Sys.file_exists legacy));
      check_eq (migration_names (ledger_path dir))
        [ Graph_migrations.checkpoint_migration ])

let migration_is_idempotent_after_partial_completion () =
  Mobile_graph_test.with_directory (fun dir ->
      Mobile_graph_test.prepare_graph dir;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_path dir in
      let run () =
        Graph_migrations.run ~active_path:active
          ~legacy_checkpoint_path:legacy ~graph_id:"graph"
      in
      expect_ok (run ());
      check_eq (migration_names (ledger_path dir))
        [ Graph_migrations.checkpoint_migration ];
      (* Simulate a crash after the SQLite commit but before the ledger
         record: the ledger file has no row, while SQLite has a newer cursor
         and a stale legacy file remains. *)
      remove_if_exists (ledger_path dir);
      write_file legacy
        (Checkpoint.encode (Checkpoint.create "graph" "1" 5));
      expect_ok
        (Store.write_checkpoint active
           (Checkpoint.create "graph" "1" 9));
      expect_ok (run ());
      check_eq ~msg:"retry never reimports the older legacy cursor"
        (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 9)));
      check ~msg:"retry removes the stale legacy file"
        (not (Sys.file_exists legacy));
      check_eq (migration_names (ledger_path dir))
        [ Graph_migrations.checkpoint_migration ];
      expect_ok (run ()))

let failed_migration_rolls_back_and_retries () =
  Mobile_graph_test.with_directory (fun dir ->
      Mobile_graph_test.prepare_graph dir;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_path dir in
      Sqlite.with_db active (fun connection ->
          expect_ok (Sync_checkpoint_store.ensure_schema connection);
          match
            Sqlite3.exec connection
              "CREATE TRIGGER reject_checkpoint BEFORE INSERT ON sync_meta \
               BEGIN SELECT RAISE(ABORT, 'injected checkpoint failure'); END"
          with
          | Sqlite3.Rc.OK -> ()
          | _ -> fail "could not create checkpoint failure trigger");
      expect_error
        (Graph_migrations.run ~active_path:active
           ~legacy_checkpoint_path:legacy ~graph_id:"graph");
      check ~msg:"failed migration keeps the legacy source"
        (Sys.file_exists legacy);
      check_eq ~msg:"failed migration writes no SQLite checkpoint"
        (Sync_checkpoint_store.read_path active) (Ok None);
      check_eq ~msg:"failed migration is not recorded"
        (migration_names (ledger_path dir)) [];
      Sqlite.with_db active (fun connection ->
          match Sqlite3.exec connection "DROP TRIGGER reject_checkpoint" with
          | Sqlite3.Rc.OK -> ()
          | _ -> fail "could not drop checkpoint failure trigger");
      expect_ok
        (Graph_migrations.run ~active_path:active
           ~legacy_checkpoint_path:legacy ~graph_id:"graph");
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 7)));
      check ~msg:"successful retry removes the legacy source"
        (not (Sys.file_exists legacy));
      check_eq (migration_names (ledger_path dir))
        [ Graph_migrations.checkpoint_migration ])

let orphan_legacy_checkpoint_never_creates_graph_database () =
  Mobile_graph_test.with_directory (fun dir ->
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_path dir in
      write_file legacy
        (Checkpoint.encode (Checkpoint.create "graph" "1" 7));
      let host = Mobile_graph_test.host () in
      check_eq
        (Mobile.open_graph host (Mobile_graph_test.open_payload dir false))
        (Error "graph database is missing for legacy sync checkpoint");
      check ~msg:"orphan legacy checkpoint must not create graph.sqlite"
        (not (Sys.file_exists active));
      write_file legacy
        (Checkpoint.encode (Checkpoint.create "other" "1" 7));
      check_eq
        (Mobile.open_graph host (Mobile_graph_test.open_payload dir false))
        (Error "graph checkpoint belongs to another graph");
      check ~msg:"wrong-graph orphan also leaves graph.sqlite absent"
        (not (Sys.file_exists active)))

let active_paths_in_one_directory_migrate_independently () =
  Mobile_graph_test.with_directory (fun dir ->
      let make name graph_id cursor =
        let active = Filename.concat dir (name ^ ".sqlite") in
        let legacy = Filename.concat dir (name ^ ".checkpoint") in
        Sqlite.prepare_staging active;
        ignore
          (Ds.store
             (Ds.empty_db ~schema:Bootstrap.native_schema
                ~storage:(Store.storage active) ()));
        write_file legacy
          (Checkpoint.encode
             (Checkpoint.create graph_id "1" cursor));
        active, legacy
      in
      let active_a, legacy_a = make "graph-a" "graph-a" 7 in
      let active_b, legacy_b = make "graph-b" "graph-b" 9 in
      let open_graph graph_id active legacy =
        let host = Mobile_graph_test.host () in
        let payload =
          Yojson.Basic.to_string
            (`Assoc
               [
                 ("graphId", `String graph_id);
                 ("activePath", `String active);
                 ("checkpointPath", `String legacy);
                 ("isEncrypted", `Bool false);
               ])
        in
        expect_ok (Mobile.open_graph host payload);
        check_eq (Mobile.sync_cursor host) (Some (if graph_id = "graph-a" then 7 else 9));
        host
      in
      ignore (open_graph "graph-a" active_a legacy_a);
      ignore (open_graph "graph-b" active_b legacy_b);
      check_eq (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "graph-a" "1" 7)));
      check_eq (Sync_checkpoint_store.read_path active_b)
        (Ok (Some (Checkpoint.create "graph-b" "1" 9)));
      check_eq ~msg:"graph A ledger is scoped by its database name"
        (migration_names
           (Filename.concat dir "graph-a.sqlite.migration.sqlite"))
        [ Graph_migrations.checkpoint_migration ];
      check_eq ~msg:"graph B ledger is scoped by its database name"
        (migration_names
           (Filename.concat dir "graph-b.sqlite.migration.sqlite"))
        [ Graph_migrations.checkpoint_migration ];
      check (not (Sys.file_exists legacy_a));
      check (not (Sys.file_exists legacy_b));
      check_eq
        (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "graph-a" "1" 7))))

let snapshot_reset_replaces_sqlite_checkpoint_and_ignores_stale_file () =
  Mobile_graph_test.with_directory (fun dir ->
      Mobile_graph_test.prepare_graph dir;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_path dir in
      let host = Mobile_graph_test.host () in
      expect_ok (Mobile.open_graph host (Mobile_graph_test.open_payload dir false));
      check_eq (Mobile.sync_cursor host) (Some 7);
      write_file legacy
        (Checkpoint.encode (Checkpoint.create "graph" "1" 3));
      let snapshot =
        Mobile_graph_test.snapshot_request dir false
          (Mobile_graph_test.database ())
      in
      expect_ok (Mobile.import_snapshot host snapshot);
      check_eq ~msg:"snapshot import resets the cursor to its baseline"
        (Mobile.sync_cursor host) (Some 12);
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 12)));
      let restarted = Mobile_graph_test.host () in
      expect_ok
        (Mobile.open_graph restarted (Mobile_graph_test.open_payload dir false));
      check_eq ~msg:"restart after reset never reimports the stale file"
        (Mobile.sync_cursor restarted) (Some 12);
      check_eq ~msg:"legacy materialization is never recreated by import"
        (Sys.file_exists legacy) false)

let cases =
  [
    case "legacy checkpoint migrates once and restart uses SQLite"
      legacy_checkpoint_migrates_once_and_restart_uses_sqlite;
    case "valid SQLite checkpoint wins over malformed legacy bytes"
      valid_sqlite_wins_over_malformed_legacy_without_ledger;
    case "migration is idempotent after partial completion"
      migration_is_idempotent_after_partial_completion;
    case "failed migration rolls back and retries"
      failed_migration_rolls_back_and_retries;
    case "orphan legacy checkpoint never creates graph.sqlite"
      orphan_legacy_checkpoint_never_creates_graph_database;
    case "active paths in one directory migrate independently"
      active_paths_in_one_directory_migrate_independently;
    case "snapshot reset replaces SQLite checkpoint and ignores stale file"
      snapshot_reset_replaces_sqlite_checkpoint_and_ignores_stale_file;
  ]
