open Test_util

module Mobile = Mobile_graph
module Checkpoint = Sync_checkpoint
module Store = Graph_store
module Graph_db = Graph_sqlite
module Bootstrap = Graph_bootstrap
module Ds = Datascript
module Migrations = App_migrations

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

let create_graph_db ?(checkpoint = None) path graph_id =
  Graph_db.prepare_staging path;
  ignore
    (Ds.store
       (Ds.empty_db ~schema:Bootstrap.native_schema
          ~storage:(Store.storage path) ()));
  match checkpoint with
  | None -> ()
  | Some applied_server_t ->
    expect_ok
      (Store.write_checkpoint path
         (Checkpoint.create graph_id "1" applied_server_t))

let ledger_path root = Filename.concat root "migration.sqlite"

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

let ledger_version path =
  let db = Sqlite3.db_open ~mode:`NO_CREATE path in
  Fun.protect
    ~finally:(fun () -> ignore (Sqlite3.db_close db))
    (fun () ->
      let statement = Sqlite3.prepare db "PRAGMA user_version" in
      Fun.protect
        ~finally:(fun () -> ignore (Sqlite3.finalize statement))
        (fun () ->
          match Sqlite3.step statement with
          | Sqlite3.Rc.ROW -> Sqlite3.column_int statement 0
          | _ -> fail "could not read migration ledger version"))

let legacy_checkpoint_path directory =
  Filename.concat directory "sync.checkpoint"

let make_legacy_graph directory graph_id applied_server_t =
  Unix.mkdir directory 0o755;
  let active = Filename.concat directory "graph.sqlite" in
  let legacy = legacy_checkpoint_path directory in
  create_graph_db active graph_id;
  write_file legacy
    (Checkpoint.encode (Checkpoint.create graph_id "1" applied_server_t));
  active, legacy

let open_request path =
  Yojson.Basic.to_string
    (`Assoc
       [
         ("apiVersion", `Int 1);
         ("method", `String "open");
         ("params", `Assoc [ ("path", `String path) ]);
       ])

let dispatch_session host action fields =
  Mobile_session.call host
    (Yojson.Basic.to_string
       (`Assoc
          [
            ("apiVersion", `Int 1);
            ("method", `String "dispatch");
            ( "params",
              `Assoc
                [
                  ("action", `String action);
                  ( "payload",
                    `String (Yojson.Basic.to_string (`Assoc fields)) );
                ] );
          ]))
  |> Yojson.Basic.from_string

let open_graph host directory graph_id =
  let active = Filename.concat directory "graph.sqlite" in
  let payload =
    Yojson.Basic.to_string
      (`Assoc
         [
           ("graphId", `String graph_id);
           ("activePath", `String active);
           ("checkpointPath", `String (legacy_checkpoint_path directory));
           ("isEncrypted", `Bool false);
         ])
  in
  expect_ok (Mobile.open_graph host payload)

let with_session_host f =
  let host =
    Mobile_session.create (fun _ -> failwith "unexpected crypto call")
  in
  Fun.protect
    ~finally:(fun () -> Mobile_database.close host.Mobile_session.database)
    (fun () -> f host)

let with_host f =
  let host = Mobile_graph_test.host () in
  f host

let with_graphs_root f =
  Mobile_graph_test.with_directory (fun root ->
      let graphs = Filename.concat root "graphs" in
      Unix.mkdir graphs 0o755;
      f root graphs)

let install_failure_trigger active =
  Graph_db.with_db active (fun connection ->
      expect_ok (Sync_checkpoint_store.ensure_schema connection);
      match
        Sqlite3.exec connection
          "CREATE TRIGGER reject_checkpoint BEFORE INSERT ON sync_meta \
           BEGIN SELECT RAISE(ABORT, 'injected checkpoint failure'); END"
      with
      | Sqlite3.Rc.OK -> ()
      | _ -> fail "could not create checkpoint failure trigger")

let drop_install_failure_trigger active =
  Graph_db.with_db active (fun connection ->
      match
        Sqlite3.exec connection "DROP TRIGGER reject_checkpoint"
      with
      | Sqlite3.Rc.OK -> ()
      | _ -> fail "could not drop checkpoint failure trigger")

let fresh_startup_creates_only_installation_ledger () =
  Mobile_graph_test.with_directory (fun root ->
      let ledger = ledger_path root in
      let graphs = Filename.concat root "graphs" in
      expect_ok (Migrations.run ~application_support_directory:root);
      check ~msg:"fresh startup creates root migration ledger"
        (Sys.file_exists ledger);
      check_eq ~msg:"migration ledger is private" 0o600
        ((Unix.stat ledger).st_perm land 0o777);
      check_eq ~msg:"migration ledger is version 1" 1
        (ledger_version ledger);
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      check ~msg:"fresh startup does not create graph storage"
        (not (Sys.file_exists graphs));
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ])

let real_app_init_migrates_unopened_graphs_before_catalog () =
  with_graphs_root (fun root graphs ->
      let active_a, legacy_a =
        make_legacy_graph (Filename.concat graphs "graph-a") "graph-a" 3
      in
      let active_b, legacy_b =
        make_legacy_graph (Filename.concat graphs "graph-b") "graph-b" 5
      in
      let catalog_path = Filename.concat root "logseq.sqlite" in
      with_session_host (fun host ->
          let response =
            Mobile_session.call host (open_request catalog_path)
            |> Yojson.Basic.from_string
          in
          check_eq ~msg:"real app initialization succeeds"
            (Yojson.Basic.Util.member "ok" response)
            (`Bool true));
      let ledger = ledger_path root in
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "graph-a" "1" 3)));
      check_eq (Sync_checkpoint_store.read_path active_b)
        (Ok (Some (Checkpoint.create "graph-b" "1" 5)));
      check ~msg:"unopened graph A legacy file removed"
        (not (Sys.file_exists legacy_a));
      check ~msg:"unopened graph B legacy file removed"
        (not (Sys.file_exists legacy_b));
      check ~msg:"graph A has no per-graph ledger"
        (not
           (Sys.file_exists
              (Filename.concat (Filename.dirname active_a) "migration.sqlite")));
      check ~msg:"graph B has no per-graph ledger"
        (not
           (Sys.file_exists
              (Filename.concat (Filename.dirname active_b) "migration.sqlite"))))

let real_app_init_failure_retries_on_next_open () =
  with_graphs_root (fun root graphs ->
      let active, legacy =
        make_legacy_graph (Filename.concat graphs "graph-a") "graph-a" 3
      in
      install_failure_trigger active;
      let catalog_path = Filename.concat root "logseq.sqlite" in
      with_session_host (fun host ->
          let previous = !(host.Mobile_session.session) in
          let response =
            Mobile_session.call host (open_request catalog_path)
            |> Yojson.Basic.from_string
          in
          check_eq ~msg:"real app initialization fails on migration error"
            (Yojson.Basic.Util.member "ok" response)
            (`Bool false);
          check_eq
            (Yojson.Basic.Util.member "code"
               (Yojson.Basic.Util.member "error" response))
            (`String "app_migrations_failed");
          check ~msg:"failed initialization preserves the previous session"
            (previous == !(host.Mobile_session.session));
          check_eq ~msg:"failed step is not recorded"
            (migration_names (ledger_path root)) [];
          check ~msg:"failed migration keeps the legacy file"
            (Sys.file_exists legacy);
          check_eq ~msg:"failed migration writes no SQLite checkpoint"
            (Sync_checkpoint_store.read_path active)
            (Ok None);
          drop_install_failure_trigger active;
          let retried =
            Mobile_session.call host (open_request catalog_path)
            |> Yojson.Basic.from_string
          in
          check_eq ~msg:"next app initialization retries successfully"
            (Yojson.Basic.Util.member "ok" retried)
            (`Bool true));
      check_eq (migration_names (ledger_path root))
        [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph-a" "1" 3)));
      check ~msg:"successful retry removes the legacy file"
        (not (Sys.file_exists legacy)))

let multiple_graphs_share_one_installation_ledger () =
  with_graphs_root (fun root graphs ->
      let active_a, legacy_a =
        make_legacy_graph (Filename.concat graphs "a") "a" 3
      in
      let dir_b = Filename.concat graphs "b" in
      Unix.mkdir dir_b 0o755;
      let active_b = Filename.concat dir_b "graph.sqlite" in
      let legacy_b = legacy_checkpoint_path dir_b in
      create_graph_db ~checkpoint:(Some 11) active_b "b";
      write_file legacy_b
        (Checkpoint.encode (Checkpoint.create "b" "1" 4));
      expect_ok (Migrations.run ~application_support_directory:root);
      let ledger = ledger_path root in
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "a" "1" 3)));
      check_eq ~msg:"existing newer SQLite checkpoint wins"
        (Sync_checkpoint_store.read_path active_b)
        (Ok (Some (Checkpoint.create "b" "1" 11)));
      check (not (Sys.file_exists legacy_a));
      check (not (Sys.file_exists legacy_b));
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active_b)
        (Ok (Some (Checkpoint.create "b" "1" 11))))

let legacy_import_never_overwrites_existing_sync_meta () =
  with_graphs_root (fun root graphs ->
      let dir = Filename.concat graphs "g" in
      Unix.mkdir dir 0o755;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = legacy_checkpoint_path dir in
      create_graph_db ~checkpoint:(Some 11) active "g";
      write_file legacy "not a checkpoint";
      Graph_db.with_db active (fun connection ->
          match
            Sqlite3.exec connection
              "CREATE TRIGGER deny_insert BEFORE INSERT ON sync_meta \
               BEGIN SELECT RAISE(ABORT, 'unexpected overwrite'); END"
          with
          | Sqlite3.Rc.OK -> ()
          | _ -> fail "could not create insert rejection trigger");
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq ~msg:"existing newer SQLite row is preserved"
        (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "g" "1" 11)));
      check ~msg:"stale legacy file is removed" (not (Sys.file_exists legacy));
      check_eq ~msg:"insert-if-absent returns the existing newer checkpoint"
        (Sync_checkpoint_store.import_path_if_absent active
           (Checkpoint.create "g" "1" 2))
        (Ok (Sync_checkpoint_store.Existing (Checkpoint.create "g" "1" 11)));
      let missing = Filename.concat root "missing.sqlite" in
      expect_error
        (Sync_checkpoint_store.import_path_if_absent missing
           (Checkpoint.create "g" "1" 2));
      check ~msg:"import-if-absent never creates a missing database"
        (not (Sys.file_exists missing)))

let partial_failure_retries_without_overwriting_newer_state () =
  with_graphs_root (fun root graphs ->
      let active_a, legacy_a =
        make_legacy_graph (Filename.concat graphs "a") "a" 3
      in
      let active_b, legacy_b =
        make_legacy_graph (Filename.concat graphs "b") "b" 5
      in
      install_failure_trigger active_b;
      expect_error (Migrations.run ~application_support_directory:root);
      let ledger = ledger_path root in
      check_eq ~msg:"failed step is not recorded" (migration_names ledger) [];
      check_eq ~msg:"earlier graph remains migrated"
        (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "a" "1" 3)));
      check ~msg:"earlier legacy file was removed"
        (not (Sys.file_exists legacy_a));
      check ~msg:"failed graph keeps its legacy file" (Sys.file_exists legacy_b);
      check_eq ~msg:"failed graph has no SQLite checkpoint"
        (Sync_checkpoint_store.read_path active_b)
        (Ok None);
      expect_ok (Store.write_checkpoint active_a
                   (Checkpoint.create "a" "1" 9));
      write_file legacy_a (Checkpoint.encode (Checkpoint.create "a" "1" 4));
      drop_install_failure_trigger active_b;
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      check_eq ~msg:"retry keeps the newer graph A checkpoint"
        (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "a" "1" 9)));
      check ~msg:"retry removes stale graph A legacy bytes"
        (not (Sys.file_exists legacy_a));
      check_eq ~msg:"retry finishes graph B"
        (Sync_checkpoint_store.read_path active_b)
        (Ok (Some (Checkpoint.create "b" "1" 5)));
      check (not (Sys.file_exists legacy_b)))

let failed_migration_rolls_back_and_retries () =
  with_graphs_root (fun root graphs ->
      let active, legacy =
        make_legacy_graph (Filename.concat graphs "g") "g" 7
      in
      install_failure_trigger active;
      expect_error (Migrations.run ~application_support_directory:root);
      let ledger = ledger_path root in
      check ~msg:"failed migration not recorded" (migration_names ledger = []);
      check ~msg:"failed migration keeps legacy source"
        (Sys.file_exists legacy);
      check_eq ~msg:"failed migration writes no SQLite checkpoint"
        (Sync_checkpoint_store.read_path active)
        (Ok None);
      drop_install_failure_trigger active;
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "g" "1" 7)));
      check ~msg:"successful retry removes the legacy source"
        (not (Sys.file_exists legacy));
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ])

let later_legacy_graph_migrates_on_open_without_named_runner () =
  with_graphs_root (fun root graphs ->
      let active_a, _ =
        make_legacy_graph (Filename.concat graphs "a") "a" 3
      in
      expect_ok (Migrations.run ~application_support_directory:root);
      let ledger = ledger_path root in
      check_eq (migration_names ledger) [ Migrations.checkpoint_migration ];
      let later_dir = Filename.concat graphs "later" in
      let active_later, legacy_later =
        make_legacy_graph later_dir "later" 13
      in
      expect_ok (Migrations.run ~application_support_directory:root);
      check_eq ~msg:"recorded step is skipped on restart"
        (Sync_checkpoint_store.read_path active_later)
        (Ok None);
      check ~msg:"later legacy graph remains for open fallback"
        (Sys.file_exists legacy_later);
      with_host (fun host ->
          open_graph host later_dir "later";
          check_eq ~msg:"later legacy graph opens with its cursor"
            (Mobile.sync_cursor host)
            (Some 13));
      check_eq (Sync_checkpoint_store.read_path active_later)
        (Ok (Some (Checkpoint.create "later" "1" 13)));
      check ~msg:"later graph legacy file removed after SQLite commit"
        (not (Sys.file_exists legacy_later));
      check ~msg:"later graph has no per-graph migration ledger"
        (not (Sys.file_exists (Filename.concat later_dir "migration.sqlite")));
      check_eq ~msg:"root ledger still has only the installation step"
        (migration_names ledger) [ Migrations.checkpoint_migration ];
      write_file legacy_later
        (Checkpoint.encode (Checkpoint.create "later" "1" 2));
      with_host (fun host ->
          open_graph host later_dir "later";
          check_eq ~msg:"stale later legacy bytes never replace newer SQLite"
            (Mobile.sync_cursor host)
            (Some 13));
      check ~msg:"stale later legacy file removed without overwrite"
        (not (Sys.file_exists legacy_later));
      check_eq (Sync_checkpoint_store.read_path active_a)
        (Ok (Some (Checkpoint.create "a" "1" 3))))

let orphan_legacy_checkpoint_never_creates_graph_database () =
  with_graphs_root (fun root graphs ->
      let orphan = Filename.concat graphs "orphan" in
      Unix.mkdir orphan 0o755;
      let active = Filename.concat orphan "graph.sqlite" in
      let legacy = legacy_checkpoint_path orphan in
      write_file legacy
        (Checkpoint.encode (Checkpoint.create "orphan" "1" 7));
      expect_ok (Migrations.run ~application_support_directory:root);
      check ~msg:"installation scan skips orphan legacy without creating db"
        (not (Sys.file_exists active));
      check ~msg:"orphan legacy remains untouched"
        (Sys.file_exists legacy);
      with_host (fun host ->
          let payload graph_id =
            Yojson.Basic.to_string
              (`Assoc
                 [
                   ("graphId", `String graph_id);
                   ("activePath", `String active);
                   ("checkpointPath", `String legacy);
                   ("isEncrypted", `Bool false);
                 ])
          in
          check_eq
            (Mobile.open_graph host (payload "orphan"))
            (Error "graph database is missing for legacy sync checkpoint");
          check ~msg:"orphan legacy checkpoint must not create graph.sqlite"
            (not (Sys.file_exists active));
          write_file legacy
            (Checkpoint.encode (Checkpoint.create "other" "1" 7));
          check_eq
            (Mobile.open_graph host (payload "orphan"))
            (Error "graph checkpoint belongs to another graph");
          check ~msg:"wrong-graph orphan also leaves graph.sqlite absent"
            (not (Sys.file_exists active))))

let symlinked_graph_directories_are_not_followed () =
  with_graphs_root (fun root graphs ->
      let active_good, legacy_good =
        make_legacy_graph (Filename.concat graphs "good") "good" 2
      in
      let outside = Filename.concat root "outside" in
      let active_outside, legacy_outside =
        make_legacy_graph outside "outside" 9
      in
      Unix.symlink outside (Filename.concat graphs "linked");
      let link_db_dir = Filename.concat graphs "link-db" in
      Unix.mkdir link_db_dir 0o755;
      Unix.symlink active_outside (Filename.concat link_db_dir "graph.sqlite");
      write_file (legacy_checkpoint_path link_db_dir)
        (Checkpoint.encode (Checkpoint.create "linked-db" "1" 8));
      expect_ok (Migrations.run ~application_support_directory:root);
      check ~msg:"regular graph still migrates"
        (Sync_checkpoint_store.read_path active_good
        = Ok (Some (Checkpoint.create "good" "1" 2)));
      check (not (Sys.file_exists legacy_good));
      check_eq ~msg:"symlinked graph directory is not traversed"
        (Sync_checkpoint_store.read_path active_outside)
        (Ok None);
      check ~msg:"outside legacy checkpoint remains"
        (Sys.file_exists legacy_outside);
      check ~msg:"symlinked graph database is not written"
        (Sys.file_exists
           (legacy_checkpoint_path link_db_dir));
      let root_link = Filename.concat root "root-link" in
      Unix.mkdir root_link 0o755;
      Unix.symlink outside (Filename.concat root_link "graphs");
      expect_ok (Migrations.run ~application_support_directory:root_link);
      check_eq (migration_names (ledger_path root_link))
        [ Migrations.checkpoint_migration ];
      check_eq ~msg:"symlinked graphs root is not traversed"
        (Sync_checkpoint_store.read_path active_outside)
        (Ok None);
      List.iter
        (fun path -> try Unix.unlink path with _ -> ())
        [
          Filename.concat graphs "linked";
          Filename.concat link_db_dir "graph.sqlite";
          Filename.concat root_link "graphs";
        ])

let shortcut_listing_and_missing_catalog_stay_read_only () =
  Mobile_graph_test.with_directory (fun root ->
      let catalog_path = Filename.concat root "logseq.sqlite" in
      with_session_host (fun host ->
          let listing =
            dispatch_session host "shortcutGraphs"
              [ ("catalogPath", `String catalog_path) ]
          in
          check_eq ~msg:"missing catalog still lists nothing"
            (Yojson.Basic.Util.member "ok" listing)
            (`Bool true);
          check ~msg:"missing catalog listing creates no migration ledger"
            (not (Sys.file_exists (ledger_path root)));
          let cold =
            dispatch_session host "captureLocalShortcutText"
              [
                ("catalogPath", `String catalog_path);
                ("graphId", `String "plain");
                ("baseUrl", `String "https://example.com");
                ("token", `String "");
                ("uuid", `String "00000000-0000-4000-8000-000000000902");
                ("text", `String "Missing catalog");
                ("activePath", `String (Filename.concat root "missing.sqlite"));
                ("checkpointPath", `String (Filename.concat root "missing.checkpoint"));
              ]
          in
          check_eq ~msg:"missing catalog cold capture fails without opening"
            (Yojson.Basic.Util.member "ok" cold)
            (`Bool false);
          check ~msg:"missing catalog cold capture creates no migration ledger"
            (not (Sys.file_exists (ledger_path root)));
          let catalog = Sqlite.open_session catalog_path in
          Fun.protect
            ~finally:(fun () -> Sqlite.close catalog)
            (fun () ->
              Sqlite.store_string catalog Mobile_session.graph_catalog_address
                {|{"graphs":[{"graph-id":"plain","graph-name":"Plain","graph-e2ee?":false,"graph-ready-for-use?":true}]}|});
          let listing =
            dispatch_session host "shortcutGraphs"
              [ ("catalogPath", `String catalog_path) ]
          in
          check_eq ~msg:"existing catalog listing succeeds"
            (Yojson.Basic.Util.member "ok" listing)
            (`Bool true);
          check ~msg:"read-only listing creates no migration ledger"
            (not (Sys.file_exists (ledger_path root)))))

let cold_shortcut_initializes_installation_migrations_once () =
  with_graphs_root (fun root graphs ->
      let graph_dir = Filename.concat graphs "later" in
      let active, legacy = make_legacy_graph graph_dir "later" 13 in
      let catalog_path = Filename.concat root "logseq.sqlite" in
      let catalog = Sqlite.open_session catalog_path in
      Fun.protect
        ~finally:(fun () -> Sqlite.close catalog)
        (fun () ->
          Sqlite.store_string catalog Mobile_session.graph_catalog_address
            {|{"graphs":[{"graph-id":"later","graph-name":"Later","graph-e2ee?":false,"graph-ready-for-use?":true}]}|});
      with_session_host (fun host ->
          let response =
            dispatch_session host "captureLocalShortcutText"
              [
                ("catalogPath", `String catalog_path);
                ("graphId", `String "later");
                ("baseUrl", `String "https://example.com");
                ("token", `String "");
                ("uuid", `String "00000000-0000-4000-8000-000000000901");
                ("text", `String "Cold shortcut");
                ("activePath", `String active);
                ("checkpointPath", `String legacy);
              ]
          in
          check_eq
            ~msg:("cold shortcut capture succeeds: "
                  ^ Yojson.Basic.to_string response)
            (Yojson.Basic.Util.member "ok" response)
            (`Bool true));
      check_eq (migration_names (ledger_path root))
        [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "later" "1" 13)));
      check ~msg:"cold shortcut removes migrated legacy checkpoint"
        (not (Sys.file_exists legacy));
      check ~msg:"cold shortcut creates no per-graph ledger"
        (not
           (Sys.file_exists
              (Filename.concat graph_dir "migration.sqlite"))))

let malformed_legacy_is_skipped_at_startup_but_errors_on_open () =
  with_graphs_root (fun root graphs ->
      let good_dir = Filename.concat graphs "good" in
      let active_good, legacy_good =
        make_legacy_graph good_dir "good" 2
      in
      let bad_dir = Filename.concat graphs "bad" in
      Unix.mkdir bad_dir 0o755;
      let active_bad = Filename.concat bad_dir "graph.sqlite" in
      let legacy_bad = legacy_checkpoint_path bad_dir in
      create_graph_db active_bad "bad";
      write_file legacy_bad "not a checkpoint";
      let catalog_path = Filename.concat root "logseq.sqlite" in
      with_session_host (fun host ->
          let response =
            Mobile_session.call host (open_request catalog_path)
            |> Yojson.Basic.from_string
          in
          check_eq ~msg:"malformed legacy payload does not brick startup"
            (Yojson.Basic.Util.member "ok" response)
            (`Bool true));
      check_eq (migration_names (ledger_path root))
        [ Migrations.checkpoint_migration ];
      check_eq (Sync_checkpoint_store.read_path active_good)
        (Ok (Some (Checkpoint.create "good" "1" 2)));
      check (not (Sys.file_exists legacy_good));
      check_eq ~msg:"malformed graph stays unmigrated"
        (Sync_checkpoint_store.read_path active_bad)
        (Ok None);
      check ~msg:"malformed legacy payload is preserved for explicit open"
        (Sys.file_exists legacy_bad);
      with_host (fun host ->
          let payload =
            Yojson.Basic.to_string
              (`Assoc
                 [
                   ("graphId", `String "bad");
                   ("activePath", `String active_bad);
                   ("checkpointPath", `String legacy_bad);
                   ("isEncrypted", `Bool false);
                 ])
          in
          expect_error (Mobile.open_graph host payload);
          check ~msg:"explicit open leaves malformed legacy payload untouched"
            (Sys.file_exists legacy_bad);
          open_graph host good_dir "good";
          check_eq (Mobile.sync_cursor host) (Some 2)))

let snapshot_reset_replaces_sqlite_checkpoint_and_ignores_stale_file () =
  Mobile_graph_test.with_directory (fun dir ->
      Mobile_graph_test.prepare_graph dir;
      let active = Filename.concat dir "graph.sqlite" in
      let legacy = Filename.concat dir "checkpoint" in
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
        (Mobile.sync_cursor host)
        (Some 12);
      check_eq (Sync_checkpoint_store.read_path active)
        (Ok (Some (Checkpoint.create "graph" "1" 12)));
      let restarted = Mobile_graph_test.host () in
      expect_ok
        (Mobile.open_graph restarted (Mobile_graph_test.open_payload dir false));
      check_eq ~msg:"restart after reset never reimports the stale file"
        (Mobile.sync_cursor restarted)
        (Some 12);
      check_eq ~msg:"stale legacy bytes are removed after reset"
        (Sys.file_exists legacy) false)

let cases =
  [
    case "fresh startup creates only the installation ledger"
      fresh_startup_creates_only_installation_ledger;
    case "real app init migrates unopened graphs before catalog"
      real_app_init_migrates_unopened_graphs_before_catalog;
    case "real app init failure retries on next open"
      real_app_init_failure_retries_on_next_open;
    case "multiple graphs share one installation ledger"
      multiple_graphs_share_one_installation_ledger;
    case "legacy import never overwrites existing sync_meta"
      legacy_import_never_overwrites_existing_sync_meta;
    case "partial failure retries without overwriting newer state"
      partial_failure_retries_without_overwriting_newer_state;
    case "failed migration rolls back and retries"
      failed_migration_rolls_back_and_retries;
    case "later legacy graph migrates on open without named runner"
      later_legacy_graph_migrates_on_open_without_named_runner;
    case "orphan legacy checkpoint never creates graph database"
      orphan_legacy_checkpoint_never_creates_graph_database;
    case "symlinked graph directories are not followed"
      symlinked_graph_directories_are_not_followed;
    case "shortcut listing and missing catalog stay read-only"
      shortcut_listing_and_missing_catalog_stay_read_only;
    case "cold shortcut initializes installation migrations once"
      cold_shortcut_initializes_installation_migrations_once;
    case "malformed legacy is skipped at startup but errors on open"
      malformed_legacy_is_skipped_at_startup_but_errors_on_open;
    case "snapshot reset replaces SQLite checkpoint and ignores stale file"
      snapshot_reset_replaces_sqlite_checkpoint_and_ignores_stale_file;
  ]
