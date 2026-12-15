open Test_util

module Mobile = Mobile_graph
module Database = Mobile_database
module Sqlite = Sqlite
module Model = Cache_model
module Runtime = Graph_runtime
module Cards = Flashcards
module Store = Graph_store
module Sqlite_store = Graph_sqlite
module Bootstrap = Graph_bootstrap
module Checkpoint = Sync_checkpoint
module Sync = Sync_session
module Json = Yojson.Basic
module Value = Transit_core.Json
module Transit = Transit_native.Transit.Json
module Ds = Datascript

let expect_ok result =
  match result with
  | Ok value -> value
  | Error message -> fail message

let error result = Result.is_error result

let rec remove_tree path =
  if Sys.file_exists path then
    if Sys.is_directory path then (
      Array.iter
        (fun name -> remove_tree (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path)
    else Sys.remove path

let with_directory f =
  let path = Filename.temp_file "logseq-mobile-graph" "" in
  Sys.remove path;
  Unix.mkdir path 0o755;
  Fun.protect ~finally:(fun () -> remove_tree path) (fun () -> f path)

let database () =
  Ds.empty_db ~schema:Bootstrap.native_schema
    ~storage:(Ds.memory_storage ())
    ()

let prepare_graph dir =
  let active = Filename.concat dir "graph.sqlite" in
  let saved = Filename.concat dir "checkpoint" in
  Sqlite_store.prepare_staging active;
  ignore
    (Ds.store
       (Ds.empty_db ~schema:Bootstrap.native_schema
          ~storage:(Store.storage active) ()));
  expect_ok
    (Checkpoint.save_checkpoint_atomic saved (Checkpoint.create "graph" "1" 7))

let open_fields dir encrypted =
  [
    ("graphId", `String "graph");
    ("activePath", `String (Filename.concat dir "graph.sqlite"));
    ("checkpointPath", `String (Filename.concat dir "checkpoint"));
    ("isEncrypted", `Bool encrypted);
  ]

let json_object fields = Json.to_string (`Assoc fields)
let open_payload dir encrypted = json_object (open_fields dir encrypted)

let crypto require_key : Mobile.graph_crypto =
  {
    require_key;
    encrypt_title = (fun _ title -> Ok title);
    decrypt_title = (fun _ title -> Ok title);
  }

let host () = Mobile.create (crypto (fun _ -> Ok ()))

let expect_opened value =
  match value with
  | Some value -> value
  | None -> fail "graph was not opened"

let asset_path_resolution_follows_the_current_graph () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      let relative = "assets/photo.jpg" in
      let absolute = Filename.concat dir "photo.jpg" in
      check_eq (Mobile.resolve_asset_path host relative) relative;
      check_eq (Mobile.resolve_asset_path host absolute) absolute;
      expect_ok (Mobile.open_graph host (open_payload dir false));
      check_eq
        (Mobile.resolve_asset_path host relative)
        (Filename.concat dir relative);
      check_eq (Mobile.resolve_asset_path host absolute) absolute;
      host.current := None;
      check_eq (Mobile.resolve_asset_path host relative) relative)

let unopened_host_preserves_query_and_command_defaults () =
  let host = host () in
  check_eq (Mobile.sync_cursor host) None;
  check_eq (Mobile.blocks host) None;
  check_eq (Mobile.authoritative_blocks host ["missing"]) None;
  check_eq (Mobile.sidebar_pages host) None;
  check_eq (Mobile.tag_pages host) None;
  check_eq (Mobile.blocks_for_page host "missing") None;
  check_eq (Mobile.node_destination host "missing") None;
  check_eq (Mobile.objects_for_tag host "missing") None;
  check_eq (Mobile.references_for_node host "missing") None;
  check (not (Mobile.node_is_tag host "missing"));
  check (not (Mobile.node_is_property host "missing"));
  check_eq
    (Mobile.normalize_titles host "missing" [ "one"; "two" ])
    ([ "one"; "two" ], []);
  check_eq (Mobile.search host "anything") [];
  check_eq (Mobile.due_flashcards host 0) [];
  check_eq (Mobile.pending_operations host) [];
  check_eq (Mobile.journal_page_uuid host 20260916) None;
  check (not (Mobile.has_older_journals host));
  Mobile.load_older_journals host;
  check_eq
    (Mobile.set_page_favorite host "missing" true "favorite" 0)
    (Error "graph runtime is not open");
  check_eq
    (Mobile.delete_page host "missing" "delete" 0)
    (Error "graph runtime is not open");
  check_eq
    (Mobile.review_flashcard host "missing" Cards.Good 0 "review")
    (Error "graph runtime is not open")

let unopened_graph_models_are_isolated_and_do_not_open_projections () =
  let database = Database.create (host ()) in
  Fun.protect
    ~finally:(fun () -> Database.close database)
    (fun () ->
      let first_model = Database.model_for_graph database "first" in
      Model.cache_local_message first_model "draft" "Local" 100;
      check
        (Option.is_some (Model.read_block first_model "draft"));
      check_eq
        (Model.read_block (Database.model_for_graph database "missing") "draft")
        None;
      check_eq !(database.projection) None)

let graph_projection_migrates_storage_but_keeps_catalog_metadata () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      let database = Database.create host in
      let catalog =
        Database.open_catalog database (Filename.concat dir "catalog.sqlite")
      in
      Fun.protect
        ~finally:(fun () -> Database.close database)
        (fun () ->
          let legacy = Model.create (Some (Sqlite.storage catalog)) in
          Model.cache_local_message legacy "draft" "From catalog" 100;
          Sqlite.store_string catalog "catalog-marker" "keep";
          expect_ok (Mobile.open_graph host (open_payload dir false));
          let projection_model =
            Database.model_for_graph database "graph"
          in
          check_eq
            (Option.map
               (fun (block : Model.block) -> block.title)
               (Model.read_block projection_model "draft"))
            (Some "From catalog");
          check_eq
            (Sqlite.restore_string catalog "catalog-marker")
            (Some "keep");
          check_eq (Sqlite.list_addresses catalog) [ "catalog-marker" ];
          check
            (Sys.file_exists (Filename.concat dir "projection.sqlite"))))

let existing_projection_is_reused_without_reimporting_catalog () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      let database = Database.create host in
      let catalog =
        Database.open_catalog database (Filename.concat dir "catalog.sqlite")
      in
      Fun.protect
        ~finally:(fun () -> Database.close database)
        (fun () ->
          expect_ok (Mobile.open_graph host (open_payload dir false));
          let first_model = Database.model_for_graph database "graph" in
          let first_projection = expect_opened !(database.projection) in
          Model.cache_local_message first_model "draft" "Keep projection" 100;
          check_eq
            (Model.read_block
               (Database.model_for_graph database "another-graph")
               "draft")
            None;
          check (not !(first_projection.closed));
          Model.cache_local_message
            (Model.create (Some (Sqlite.storage catalog)))
            "draft" "Do not overwrite" 100;
          let reopened = Database.model_for_graph database "graph" in
          check !(first_projection.closed);
          check_eq
            (Option.map
               (fun (block : Model.block) -> block.title)
               (Model.read_block reopened "draft"))
            (Some "Keep projection");
          check (Sqlite.list_addresses catalog <> [])))

let failed_catalog_open_leaves_no_closed_session_installed () =
  with_directory (fun dir ->
      let database = Database.create (host ()) in
      let previous =
        Database.open_catalog database (Filename.concat dir "catalog.sqlite")
      in
      Fun.protect
        ~finally:(fun () -> Database.close database)
        (fun () ->
          check
            (match
               Database.open_catalog database
                 (Filename.concat dir "missing/catalog.sqlite")
             with
             | exception Failure _ -> true
             | _ -> false);
          check !(previous.closed);
          check_eq !(database.catalog) None;
          check_eq !(database.projection) None))

let catalog_reopen_closes_connections_and_clears_the_open_graph () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      let database = Database.create host in
      let first_catalog =
        Database.open_catalog database (Filename.concat dir "first.sqlite")
      in
      Fun.protect
        ~finally:(fun () -> Database.close database)
        (fun () ->
          expect_ok (Mobile.open_graph host (open_payload dir false));
          ignore (Database.model_for_graph database "graph");
          let projection = expect_opened !(database.projection) in
          let second_catalog =
            Database.open_catalog database
              (Filename.concat dir "second.sqlite")
          in
          check !(first_catalog.closed);
          check !(projection.closed);
          check (not !(second_catalog.closed));
          check_eq !(database.projection) None;
          check_eq !(host.current) None))

let opened_host_reads_live_runtime_and_observes_close () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      expect_ok (Mobile.open_graph host (open_payload dir false));
      let opened = expect_opened !(host.current) in
      let current = opened.read_runtime in
      check_eq (Mobile.sync_cursor host) (Some 7);
      check_eq (Mobile.blocks host) (Some (Runtime.blocks current));
      check_eq (Mobile.authoritative_blocks host ["missing"]) (Some []);
      check_eq
        (Mobile.sidebar_pages host)
        (Some (Runtime.sidebar_pages current));
      check_eq (Mobile.tag_pages host) (Some (Runtime.tag_pages current));
      check_eq (Mobile.blocks_for_page host "missing") (Some []);
      check_eq (Mobile.objects_for_tag host "missing") (Some []);
      check_eq (Mobile.references_for_node host "missing") (Some []);
      check_eq (Mobile.search host "missing") (Runtime.search current "missing");
      check_eq
        (Mobile.due_flashcards host 0)
        (Runtime.due_flashcards current 0);
      check_eq
        (Mobile.pending_operations host)
        (Runtime.pending_operations current);
      let operation =
        expect_opened (List.nth_opt (Mobile.pending_operations host) 0)
      in
      host.current := None;
      check_eq (Mobile.blocks host) None;
      check_eq (Mobile.stage host operation)
        (Error "graph runtime is not open");
      check_eq
        (Mobile.prepare_sync host operation)
        (Error "graph runtime is not open"))

let event_payload event data =
  json_object
    [ ("type", `String event); ("data", `String (Transit.to_string data)) ]

let change_event _before after =
  json_object [ "type", `String "pull/ok"; "t", `Int after; "txs", `List [] ]

let snapshot_request dir encrypted db =
  let rows = expect_ok (Bootstrap.snapshot_rows db) in
  let download = Filename.concat dir "snapshot" in
  let channel = open_out_bin download in
  let metadata =
    json_object
      [
        ("ok", `Bool true);
        ("url", `String "snapshot");
        ("t", `Int 12);
        ("schema-version", `String "1");
        ("row-count", `Int (List.length rows));
      ]
  in
  Fun.protect
    ~finally:(fun () -> close_out channel)
    (fun () -> output_string channel (Bootstrap.frame_rows rows));
  json_object
    (open_fields dir encrypted
    @ [
        ("metadataBody", `String metadata);
        ("downloadPath", `String download);
      ])

let open_validates_checkpoint_before_accessing_keys () =
  with_directory (fun dir ->
      let calls = ref 0 in
      let host =
        Mobile.create
          (crypto (fun _ ->
               incr calls;
               Error "locked"))
      in
      let saved = Filename.concat dir "checkpoint" in
      check_eq
        (Mobile.open_graph host (open_payload dir true))
        (Error "graph checkpoint is missing");
      expect_ok
        (Checkpoint.save_checkpoint_atomic saved
           (Checkpoint.create "other" "1" 7));
      check_eq
        (Mobile.open_graph host (open_payload dir true))
        (Error "graph checkpoint belongs to another graph");
      check_eq !calls 0;
      check_eq !(host.current) None)

let plaintext_open_restores_cursor_search_and_today_without_key_access () =
  with_directory (fun dir ->
      prepare_graph dir;
      let calls = ref 0 in
      let host =
        Mobile.create
          (crypto (fun _ ->
               incr calls;
               Error "locked"))
      in
      expect_ok (Mobile.open_graph host (open_payload dir false));
      let opened = expect_opened !(host.current) in
      check_eq opened.graph_id "graph";
      check_eq (Sync.applied_server_t opened.state) 7;
      check_eq (Runtime.state opened.read_runtime).server_t 7;
      check (Runtime.pending_operations opened.read_runtime <> []);
      check (Sys.file_exists (Filename.concat dir "search/db.sqlite"));
      check_eq !calls 0)

let failed_reopen_keeps_the_previous_runtime () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = Mobile.create (crypto (fun _ -> Error "locked")) in
      expect_ok (Mobile.open_graph host (open_payload dir false));
      let opened = expect_opened !(host.current) in
      check_eq
        (Mobile.open_graph host (open_payload dir true))
        (Error "locked");
      check (expect_opened !(host.current) == opened);
      check (error (Mobile.open_graph host "{"));
      check (expect_opened !(host.current) == opened))

let restoring_a_broken_database_fails_before_key_access () =
  with_directory (fun dir ->
      let calls = ref 0 in
      let host =
        Mobile.create
          (crypto (fun _ ->
               incr calls;
               Error "locked"))
      in
      expect_ok
        (Checkpoint.save_checkpoint_atomic
           (Filename.concat dir "checkpoint")
           (Checkpoint.create "graph" "1" 7));
      Sqlite_store.prepare_staging (Filename.concat dir "graph.sqlite");
      check_eq
        (Mobile.open_graph host (open_payload dir true))
        (Error "graph storage has no DataScript root");
      check_eq !calls 0;
      check_eq !(host.current) None)

let encrypted_open_requires_the_selected_key_and_configures_title_encryption
    () =
  with_directory (fun dir ->
      prepare_graph dir;
      let keys = ref [] in
      let host =
        Mobile.create
          {
            require_key =
              (fun graph ->
                keys := graph :: !keys;
                Ok ());
            encrypt_title =
              (fun graph title -> Ok (graph ^ ":" ^ title));
            decrypt_title = (fun _ title -> Ok title);
          }
      in
      expect_ok (Mobile.open_graph host (open_payload dir true));
      check_eq !keys [ "graph" ];
      let opened = expect_opened !(host.current) in
      check opened.e2ee;
      check_eq
        (opened.read_runtime.encrypt_title "private")
        (Ok "graph:private"))

let reset_and_invalid_events_do_not_require_an_open_graph () =
  let host = host () in
  check_eq
    (Mobile.apply_sync_event host (change_event 7 8))
    (Error "graph runtime is not open");
  check_error
    (Mobile.apply_sync_event host (event_payload "reset" (Value.Map [])));
  check_error (Mobile.apply_sync_event host "null")

let sync_events_persist_cursor_and_rebase_the_read_runtime () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      expect_ok (Mobile.open_graph host (open_payload dir false));
      expect_ok (Mobile.apply_sync_event host (change_event 7 8));
      let opened = expect_opened !(host.current) in
      check_eq (Sync.applied_server_t opened.state) 8;
      check_eq (Runtime.state opened.read_runtime).server_t 8;
      check_eq
        (Checkpoint.load_checkpoint opened.checkpoint_path)
        (Ok (Some (Checkpoint.create "graph" "1" 8)));
      expect_ok (Mobile.apply_sync_event host (change_event 6 9));
      check_eq (Sync.applied_server_t opened.state) 9;
      check_eq (Runtime.state opened.read_runtime).server_t 9)

let authoritative_confirmation_is_not_limited_to_journals () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      expect_ok (Mobile.open_graph host (open_payload dir false));
      let opened = expect_opened !(host.current) in
      let page = "00000000-0000-0000-0000-000000000001" in
      let submitted = "00000000-0000-0000-0000-000000000002" in
      let pending = "00000000-0000-0000-0000-000000000003" in
      ignore (Ds.transact_conn opened.conn
        [ Ds.Add (Ds.Entity_id 1, "block/uuid", Ds.Uuid page)
        ; Ds.Add (Ds.Entity_id 1, "block/name", Ds.String "notes")
        ; Ds.Add (Ds.Entity_id 1, "block/title", Ds.String "Notes")
        ; Ds.Add (Ds.Entity_id 2, "block/uuid", Ds.Uuid submitted)
        ; Ds.Add (Ds.Entity_id 2, "block/title", Ds.String "Remote title")
        ; Ds.Add (Ds.Entity_id 2, "block/page", Ds.Ref 1)
        ; Ds.Add (Ds.Entity_id 2, "block/parent", Ds.Ref 1)
        ; Ds.Add (Ds.Entity_id 3, "block/uuid", Ds.Uuid pending)
        ; Ds.Add (Ds.Entity_id 3, "block/title", Ds.String "Remote title")
        ; Ds.Add (Ds.Entity_id 3, "block/page", Ds.Ref 1)
        ; Ds.Add (Ds.Entity_id 3, "block/parent", Ds.Ref 1) ]);
      let session = Rpc_session.create_session
        { Rpc_session.default_options with
          authoritative_graph_blocks = Some (Mobile.authoritative_blocks host);
          apply_sync_event = Some (Mobile.apply_sync_event host) } in
      let model = (Rpc_session.state session).model in
      Model.upsert_blocks model
        [ { (Model.local_block submitted "Local title" page (Some page) 1) with
            sync_status = "submitted" }
        ; Model.local_block pending "Unsent title" page (Some page) 1 ] 1;
      let response = Rpc_session.call session (json_object
        [ "apiVersion", `Int 1; "method", `String "dispatch";
          "params", `Assoc ["action", `String "applySyncEvent";
                             "payload", `String (change_event 7 8)] ]) in
      check_eq (Yojson.Basic.Util.member "ok" (Json.from_string response)) (`Bool true);
      check_eq (Option.map (fun (block : Model.block) -> block.sync_status)
        (Model.read_block model submitted)) (Some "synced");
      check_eq (Option.map (fun (block : Model.block) -> block.sync_status)
        (Model.read_block model pending)) (Some "pending");
      check_eq (Mobile.sync_cursor host) (Some 8))

let snapshot_import_activates_a_real_snapshot_and_reopens_it () =
  with_directory (fun dir ->
      let payload = snapshot_request dir false (database ()) in
      let host = host () in
      expect_ok (Mobile.import_snapshot host payload);
      check_eq
        (Sync.applied_server_t (expect_opened !(host.current)).state)
        12;
      ignore
        (expect_ok
           (Store.restore_db (Filename.concat dir "graph.sqlite")));
      let opened = expect_opened !(host.current) in
      check (error (Mobile.import_snapshot host "{}"));
      check (expect_opened !(host.current) == opened))

let encrypted_import_decrypts_before_opening_the_local_graph () =
  with_directory (fun dir ->
      let encrypted =
        Ds.db_with
          [
            Ds.Add
              (Ds.Entity_id 1, "block/title", Ds.String "cipher:Private");
          ]
          (database ())
      in
      let decryptions = ref [] in
      let host =
        Mobile.create
          {
            require_key = (fun _ -> Ok ());
            encrypt_title =
              (fun _ title -> Ok ("cipher:" ^ title));
            decrypt_title =
              (fun graph title ->
                decryptions := graph :: !decryptions;
                if String.starts_with ~prefix:"cipher:" title then
                  Ok (String.sub title 7 (String.length title - 7))
                else Error "invalid ciphertext");
          }
      in
      expect_ok
        (Mobile.import_snapshot host (snapshot_request dir true encrypted));
      check_eq !decryptions [ "graph" ];
      let db =
        expect_ok (Store.restore_db (Filename.concat dir "graph.sqlite"))
      in
      check_eq
        (List.map
           (fun (datom : Ds.datom) -> datom.v)
           (List.of_seq
              (Ds.Db.datoms db Ds.Eavt ~e:1 ~a:"block/title" ())))
        [ Ds.String "Private" ];
      check (expect_opened !(host.current)).e2ee)

let invalid_snapshot_does_not_replace_the_open_runtime_or_checkpoint () =
  with_directory (fun dir ->
      prepare_graph dir;
      let host = host () in
      let download = Filename.concat dir "invalid-snapshot" in
      let channel = open_out_bin download in
      let metadata =
        "{\"ok\":true,\"url\":\"snapshot\",\"t\":12,\"schema-version\":\"1\",\"row-count\":5}"
      in
      let payload =
        json_object
          (open_fields dir false
          @ [
              ("metadataBody", `String metadata);
              ("downloadPath", `String download);
            ])
      in
      Fun.protect
        ~finally:(fun () -> close_out channel)
        (fun () -> output_string channel "broken");
      expect_ok (Mobile.open_graph host (open_payload dir false));
      let opened = expect_opened !(host.current) in
      check (error (Mobile.import_snapshot host payload));
      check (expect_opened !(host.current) == opened);
      check_eq
        (Checkpoint.load_checkpoint opened.checkpoint_path)
        (Ok (Some (Checkpoint.create "graph" "1" 7)));
      ignore
        (expect_ok (Store.restore_db (Filename.concat dir "graph.sqlite"))
         : Ds.db))

let create_local_graph_and_recover_untracked_folders () =
  with_directory (fun dir ->
      let graphs_dir = Filename.concat dir "graphs" in
      Unix.mkdir graphs_dir 0o755;
      let local_id = "625e5ba9-fa25-4385-ad8b-f47d0f844387" in
      let local_dir = Filename.concat graphs_dir ("My_Notes-" ^ local_id) in
      Unix.mkdir local_dir 0o755;
      let local_active = Filename.concat local_dir "graph.sqlite" in
      let local_checkpoint = Filename.concat local_dir "sync.checkpoint" in
      let payload =
        json_object
          [
            ("graphId", `String local_id);
            ("name", `String "My Notes");
            ("activePath", `String local_active);
            ("checkpointPath", `String local_checkpoint);
          ]
      in
      let created_id, created_name, schema_version =
        expect_ok (Mobile.create_local_graph payload)
      in
      check_eq created_id local_id;
      check_eq created_name "My Notes";
      check_eq schema_version Bootstrap.schema_version;
      check (Sys.file_exists local_active);
      check (Sys.file_exists local_checkpoint);
      check (not (Sys.file_exists (Store.staging_path local_active)));
      check_eq
        (Checkpoint.load_checkpoint local_checkpoint)
        (Ok (Some (Checkpoint.create local_id Bootstrap.schema_version 0)));
      let db = expect_ok (Store.restore_db local_active) in
      check (Mobile.graph_is_local_only db);
      (* Duplicate creation at the same path fails without leaving a staging file. *)
      check (error (Mobile.create_local_graph payload));
      check (not (Sys.file_exists (Store.staging_path local_active)));
      (* Invalid UUID is rejected. *)
      check
        (error
           (Mobile.create_local_graph
              (json_object
                 [
                   ("graphId", `String "not-a-uuid");
                   ("name", `String "Bad");
                   ("activePath", `String (Filename.concat dir "bad.sqlite"));
                   ("checkpointPath", `String (Filename.concat dir "bad.checkpoint"));
                 ])));
      (* A remote synced graph with applied_server_t > 0 must be skipped without reading graph.sqlite. *)
      let synced_remote_id = "11111111-2222-4333-8444-555555555555" in
      let synced_dir = Filename.concat graphs_dir ("Cloud_Synced-" ^ synced_remote_id) in
      Unix.mkdir synced_dir 0o755;
      let synced_active = Filename.concat synced_dir "graph.sqlite" in
      let oc = open_out_bin synced_active in
      output_string oc "not-a-sqlite-db";
      close_out oc;
      expect_ok
        (Checkpoint.save_checkpoint_atomic
           (Filename.concat synced_dir "sync.checkpoint")
           (Checkpoint.create synced_remote_id Bootstrap.schema_version 5));
      (* A remote graph at applied_server_t = 0 is inspected once and marked non-local. *)
      let fresh_remote_id = "22222222-3333-4444-8555-666666666666" in
      let fresh_dir = Filename.concat graphs_dir ("Cloud_Fresh-" ^ fresh_remote_id) in
      Unix.mkdir fresh_dir 0o755;
      let fresh_active = Filename.concat fresh_dir "graph.sqlite" in
      let fresh_checkpoint = Filename.concat fresh_dir "sync.checkpoint" in
      let fresh_db =
        expect_ok (Bootstrap.database ~remote:true fresh_remote_id false (fun s -> Ok s))
      in
      let fresh_rows = expect_ok (Bootstrap.snapshot_rows fresh_db) in
      expect_ok (Store.begin_import fresh_active);
      expect_ok (Store.append_rows fresh_active fresh_rows);
      expect_ok (Store.activate fresh_active);
      expect_ok
        (Checkpoint.save_checkpoint_atomic fresh_checkpoint
           (Checkpoint.create fresh_remote_id Bootstrap.schema_version 0));
      let recovered, non_local = Mobile.recover_local_graphs graphs_dir [] in
      check_eq 1 (List.length recovered);
      let first = List.hd recovered in
      check_eq first.Api.id local_id;
      check_eq first.name "My Notes";
      check_eq first.origin Api.Local;
      check_eq first.e2ee false;
      check_eq first.ready true;
      check_eq (List.sort String.compare non_local)
        (List.sort String.compare [ synced_remote_id; fresh_remote_id ]);
      (* Already-known and previously checked non-local graph IDs are skipped cleanly. *)
      check_eq ([], [])
        (Mobile.recover_local_graphs graphs_dir
           [ local_id; synced_remote_id; fresh_remote_id ]))

let local_graph_commits_persist_directly_and_measure_kvs () =
  with_directory (fun dir ->
      let local_id = "8c5e5ba9-fa25-4385-ad8b-f47d0f844399" in
      let active = Filename.concat dir "graph.sqlite" in
      let checkpoint = Filename.concat dir "sync.checkpoint" in
      ignore
        (expect_ok
           (Mobile.create_local_graph
              (json_object
                 [
                   ("graphId", `String local_id);
                   ("name", `String "Local Measure");
                   ("activePath", `String active);
                   ("checkpointPath", `String checkpoint);
                 ])));
      let host = host () in
      let hook_calls = ref 0 in
      let hook_datoms = ref 0 in
      Mobile.set_on_authoritative_commit host
        (Some
           (fun ~graph_id ~before ~after tx_data ->
             check_eq graph_id local_id;
             ignore (before, after);
             incr hook_calls;
             hook_datoms := !hook_datoms + List.length tx_data));
      expect_ok (Mobile.open_paths host local_id active checkpoint false);
      (match Mobile.apply_sync_event host {|{"type":"pull/ok","t":44,"txs":[]}|} with
       | Ok () -> fail "local graph accepted a sync event"
       | Error _ -> ());
      let opened = expect_opened !(host.current) in
      check opened.read_runtime.commit_locally;
      check_eq (Pending_ops.list active) [];
      let blocks_initial = Option.value ~default:[] (Mobile.blocks host) in
      check (blocks_initial <> []);
      let anchor = List.hd blocks_initial in
      let rows_before = List.length (Graph_sqlite.list_stored_addresses active) in
      let initial_hook_calls = !hook_calls in
      for i = 1 to 100 do
        let op =
          Graph_runtime.queued_operation opened.read_runtime
            ("local-op-" ^ string_of_int i)
            (Pending_ops.Save_title
               {
                 uuid = anchor.uuid;
                 title = "Local edit #" ^ string_of_int i;
                 expected_title =
                   (if i = 1 then anchor.title
                    else "Local edit #" ^ string_of_int (i - 1));
               })
        in
        expect_ok (Mobile.stage host op)
      done;
      let rows_after_100 = List.length (Graph_sqlite.list_stored_addresses active) in
      check ~msg:"typing hot path defers KVS GC until idle or close"
        (!(opened.read_runtime.local_kvs_gc_pending) && rows_after_100 > rows_before);
      let runtime_state = opened.read_runtime.Graph_runtime.state in
      let settled = !runtime_state in
      runtime_state :=
        { settled with Graph_runtime.search_rebuild = Some (Graph_runtime.Pruning None) };
      check ~msg:"KVS GC waits while a search rebuild still reads an older index"
        (not (Mobile.collect_local_garbage host)
         && !(opened.read_runtime.local_kvs_gc_pending));
      runtime_state := settled;
      check ~msg:"idle/close KVS GC collects orphaned nodes"
        (Mobile.collect_local_garbage host);
      let rows_after_gc = List.length (Graph_sqlite.list_stored_addresses active) in
      check ~msg:"KVS GC reclaims orphaned nodes back to live floor"
        (rows_after_gc < rows_after_100 && rows_after_gc <= rows_before + 30);
      check ~msg:"second KVS GC call without new compaction is a no-op"
        (not (Mobile.collect_local_garbage host));
      expect_ok (Mobile.open_paths host local_id active checkpoint false);
      let reopened = expect_opened !(host.current) in
      check ~msg:"a new session checks for orphans left by an app kill"
        !(reopened.read_runtime.local_kvs_gc_pending);
      check_eq (!hook_calls - initial_hook_calls) 100;
      check (!hook_datoms >= 100);
      check_eq (Pending_ops.list active) [];
      check_eq
        (Checkpoint.load_checkpoint checkpoint)
        (Ok (Some (Checkpoint.create local_id Bootstrap.schema_version 0)));
      (* Reopen in a fresh host to confirm edits survive restart with zero pending ops. *)
      let fresh = Mobile.create host.crypto in
      expect_ok (Mobile.open_paths fresh local_id active checkpoint false);
      check_eq (Pending_ops.list active) [];
      let reopened_blocks = Option.value ~default:[] (Mobile.blocks fresh) in
      let updated =
        List.find_opt (fun (b : Cache_model.block) -> b.uuid = anchor.uuid) reopened_blocks
      in
      check_eq (Option.map (fun (b : Cache_model.block) -> b.title) updated)
        (Some "Local edit #100"))

let failed_local_write_rolls_back_conn_and_storage_tail () =
  with_directory (fun dir ->
      let local_id = "7c5e5ba9-fa25-4385-ad8b-f47d0f844377" in
      let active = Filename.concat dir "graph.sqlite" in
      let checkpoint = Filename.concat dir "sync.checkpoint" in
      ignore
        (expect_ok
           (Mobile.create_local_graph
              (json_object
                 [
                   ("graphId", `String local_id);
                   ("name", `String "Rollback Test");
                   ("activePath", `String active);
                   ("checkpointPath", `String checkpoint);
                 ])));
      let base = Store.storage active in
      let fail_writes = ref false in
      let fail_reads = ref false in
      let flaky_storage =
        {
          Ds.storage_store =
            (fun entries ->
              if !fail_writes then failwith "disk full";
              base.storage_store entries);
          storage_restore =
            (fun addr ->
              if !fail_reads then failwith "SQLITE_BUSY";
              base.storage_restore addr);
          storage_list_addresses = base.storage_list_addresses;
          storage_delete = base.storage_delete;
        }
      in
      let conn =
        match Ds.restore_conn flaky_storage with
        | Some c -> c
        | None -> fail "restore_conn returned None"
      in
      let runtime =
        Graph_runtime.create active 0 conn
          {
            Graph_runtime.default_options with
            auto_create_today = true;
            commit_locally = true;
          }
      in
      let anchor = List.hd (Graph_runtime.blocks runtime) in
      let title_in_db db uuid =
        Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (fun eid ->
            match Graph_read.value db eid "block/title" with
            | Some (Ds.String value) -> Some value
            | _ -> None)
      in
      (* Scenario 1: write fails while restore succeeds -> conn and tail roll back immediately. *)
      fail_writes := true;
      let failed_op =
        Graph_runtime.queued_operation runtime "fail-op-1"
          (Pending_ops.Save_title
             { uuid = anchor.uuid; title = "Should never persist"; expected_title = anchor.title })
      in
      check (error (Graph_runtime.stage runtime failed_op));
      check_eq ~msg:"in-memory conn does not retain failed edit"
        (title_in_db (Ds.conn_db runtime.conn) anchor.uuid)
        (Some anchor.title);
      check_eq ~msg:"projected snapshot does not retain failed edit"
        (title_in_db (Graph_runtime.db runtime) anchor.uuid)
        (Some anchor.title);
      (* Subsequent unrelated commit succeeds and must NOT flush the failed edit. *)
      fail_writes := false;
      let sibling_uuid = "11111111-aaaa-4aaa-8aaa-111111111111" in
      let sibling_op =
        Graph_runtime.queued_operation runtime "ok-op-1"
          (Pending_ops.Insert_block
             {
               uuid = sibling_uuid;
               title = "Surviving sibling";
               page_uuid = anchor.page_id;
               parent_uuid = anchor.page_id;
               order = "a1";
               created_at = 1_700_000_000_001;
             })
      in
      expect_ok (Graph_runtime.stage runtime sibling_op);
      let persisted = expect_ok (Store.restore_db active) in
      check_eq ~msg:"failed edit did not leak to disk via storage_tail"
        (title_in_db persisted anchor.uuid)
        (Some anchor.title);
      check_eq ~msg:"subsequent commit persisted cleanly"
        (title_in_db persisted sibling_uuid)
        (Some "Surviving sibling");
      (* Scenario 2: both write and rollback-read fail -> next commit reloads before writing. *)
      fail_writes := true;
      fail_reads := true;
      let failed_op_2 =
        Graph_runtime.queued_operation runtime "fail-op-2"
          (Pending_ops.Save_title
             { uuid = anchor.uuid; title = "Also never persists"; expected_title = anchor.title })
      in
      check (error (Graph_runtime.stage runtime failed_op_2));
      check !(runtime.conn_needs_reload);
      fail_writes := false;
      fail_reads := false;
      let sibling_uuid_2 = "22222222-bbbb-4bbb-8bbb-222222222222" in
      let sibling_op_2 =
        Graph_runtime.queued_operation runtime "ok-op-2"
          (Pending_ops.Insert_block
             {
               uuid = sibling_uuid_2;
               title = "Second sibling";
               page_uuid = anchor.page_id;
               parent_uuid = anchor.page_id;
               order = "a2";
               created_at = 1_700_000_000_002;
             })
      in
      expect_ok (Graph_runtime.stage runtime sibling_op_2);
      check (not !(runtime.conn_needs_reload));
      let persisted_2 = expect_ok (Store.restore_db active) in
      check_eq ~msg:"deferred reload prevented failed edit from leaking"
        (title_in_db persisted_2 anchor.uuid)
        (Some anchor.title);
      check_eq ~msg:"second sibling persisted cleanly after reload"
        (title_in_db persisted_2 sibling_uuid_2)
        (Some "Second sibling"))

let throwing_authoritative_hook_does_not_fail_committed_local_edit () =
  with_directory (fun dir ->
      let local_id = "7d5e5ba9-fa25-4385-ad8b-f47d0f844378" in
      let active = Filename.concat dir "graph.sqlite" in
      let checkpoint = Filename.concat dir "sync.checkpoint" in
      ignore
        (expect_ok
           (Mobile.create_local_graph
              (json_object
                 [
                   ("graphId", `String local_id);
                   ("name", `String "Hook Isolation");
                   ("activePath", `String active);
                   ("checkpointPath", `String checkpoint);
                 ])));
      let host = host () in
      let hook_calls = ref 0 in
      Mobile.set_on_authoritative_commit host
        (Some
           (fun ~graph_id:_ ~before:_ ~after:_ _ ->
             incr hook_calls;
             failwith "mirror listener crashed"));
      expect_ok (Mobile.open_paths host local_id active checkpoint false);
      let opened = expect_opened !(host.current) in
      let anchor = List.hd (Option.value ~default:[] (Mobile.blocks host)) in
      let before_calls = !hook_calls in
      let op =
        Graph_runtime.queued_operation opened.read_runtime "hook-fail-op"
          (Pending_ops.Save_title
             { uuid = anchor.uuid; title = "Committed despite hook error"; expected_title = anchor.title })
      in
      expect_ok (Mobile.stage host op);
      check_eq (!hook_calls - before_calls) 1;
      let persisted = expect_ok (Store.restore_db active) in
      let title =
        Option.bind (Ds.entid persisted "block/uuid" (Ds.Uuid anchor.uuid)) (fun eid ->
            match Graph_read.value persisted eid "block/title" with
            | Some (Ds.String value) -> Some value
            | _ -> None)
      in
      check_eq title (Some "Committed despite hook error"))

let local_graph_kvs_gc_on_large_graph () =
  with_directory (fun dir ->
      let local_id = "8e5e5ba9-fa25-4385-ad8b-f47d0f844390" in
      let active = Filename.concat dir "graph.sqlite" in
      let checkpoint = Filename.concat dir "sync.checkpoint" in
      ignore
        (expect_ok
           (Mobile.create_local_graph
              (json_object
                 [
                   ("graphId", `String local_id);
                   ("name", `String "Large Local");
                   ("activePath", `String active);
                   ("checkpointPath", `String checkpoint);
                 ])));
      (* Seed 3,000 blocks into the local graph to measure realistic GC latency. *)
      let () =
        let db = expect_ok (Store.restore_db active) in
        let page_uuid = "00000001-2026-0101-0000-000000000000" in
        let page_tx =
          [
            Ds.Add (Ds.Temp_id "-1", "block/uuid", Ds.Uuid page_uuid);
            Ds.Add (Ds.Temp_id "-1", "block/name", Ds.String "large-page");
            Ds.Add (Ds.Temp_id "-1", "block/title", Ds.String "Large Page");
            Ds.Add (Ds.Temp_id "-1", "block/created-at", Ds.Int64 1_700_000_000_000L);
            Ds.Add (Ds.Temp_id "-1", "block/updated-at", Ds.Int64 1_700_000_000_000L);
          ]
        in
        let db = Ds.db_with page_tx db in
        let page_eid = Option.get (Ds.entid db "block/uuid" (Ds.Uuid page_uuid)) in
        let block_ops =
          List.init 3000 (fun idx ->
              let tid = Ds.Temp_id (Printf.sprintf "-%d" (idx + 10)) in
              let uuid = Printf.sprintf "99999999-0000-4000-8000-%012d" (idx + 1) in
              [
                Ds.Add (tid, "block/uuid", Ds.Uuid uuid);
                Ds.Add (tid, "block/title", Ds.String (Printf.sprintf "Seeded block #%d" idx));
                Ds.Add (tid, "block/page", Ds.Ref page_eid);
                Ds.Add (tid, "block/parent", Ds.Ref page_eid);
                Ds.Add (tid, "block/order", Ds.String (Printf.sprintf "a%05d" idx));
                Ds.Add (tid, "block/created-at", Ds.Int64 (Int64.of_int (1_700_000_000_000 + idx)));
                Ds.Add (tid, "block/updated-at", Ds.Int64 (Int64.of_int (1_700_000_000_000 + idx)));
              ])
          |> List.flatten
        in
        let storage = Store.storage active in
        let db = Ds.db_with block_ops db in
        ignore (Ds.store ~storage db);
        Ds.collect_garbage storage
      in
      let host = host () in
      expect_ok (Mobile.open_paths host local_id active checkpoint false);
      let opened = expect_opened !(host.current) in
      let anchor = List.hd (Option.value ~default:[] (Mobile.blocks host)) in
      let rows_before = List.length (Graph_sqlite.list_stored_addresses active) in
      for i = 1 to 100 do
        let op =
          Graph_runtime.queued_operation opened.read_runtime
            ("large-edit-" ^ string_of_int i)
            (Pending_ops.Save_title
               {
                 uuid = anchor.uuid;
                 title = "Large graph edit #" ^ string_of_int i;
                 expected_title =
                   (if i = 1 then anchor.title
                    else "Large graph edit #" ^ string_of_int (i - 1));
               })
        in
        expect_ok (Mobile.stage host op)
      done;
      let rows_after_edits = List.length (Graph_sqlite.list_stored_addresses active) in
      check !(opened.read_runtime.local_kvs_gc_pending);
      let collected = Mobile.collect_local_garbage host in
      let rows_after_gc = List.length (Graph_sqlite.list_stored_addresses active) in
      check collected;
      check (rows_after_gc < rows_after_edits);
      check (rows_after_gc <= rows_before + 30);
      (* Confirm graph remains readable after GC on the 3,000-block graph. *)
      let fresh = Mobile.create host.crypto in
      expect_ok (Mobile.open_paths fresh local_id active checkpoint false);
      let persisted = Option.get (Mobile.authoritative_db fresh) in
      check_eq
        (Option.bind (Ds.entid persisted "block/uuid" (Ds.Uuid anchor.uuid)) (fun eid ->
             match Graph_read.value persisted eid "block/title" with
             | Some (Ds.String value) -> Some value
             | _ -> None))
        (Some "Large graph edit #100"))

let cases =
  [
    case "local graph kvs gc runs cleanly off hot path on large graph"
      local_graph_kvs_gc_on_large_graph;
    case "throwing authoritative hook does not fail committed local edit"
      throwing_authoritative_hook_does_not_fail_committed_local_edit;
    case "failed local write rolls back conn and storage tail"
      failed_local_write_rolls_back_conn_and_storage_tail;
    case "local graph commits persist directly and measure kvs"
      local_graph_commits_persist_directly_and_measure_kvs;
    case "create local graph and recover untracked folders"
      create_local_graph_and_recover_untracked_folders;
    case "asset path resolution follows the current graph"
      asset_path_resolution_follows_the_current_graph;
    case "unopened host preserves query and command defaults"
      unopened_host_preserves_query_and_command_defaults;
    case "unopened graph models are isolated and do not open projections"
      unopened_graph_models_are_isolated_and_do_not_open_projections;
    case "graph projection migrates storage but keeps catalog metadata"
      graph_projection_migrates_storage_but_keeps_catalog_metadata;
    case "existing projection is reused without reimporting catalog"
      existing_projection_is_reused_without_reimporting_catalog;
    case "failed catalog open leaves no closed session installed"
      failed_catalog_open_leaves_no_closed_session_installed;
    case "catalog reopen closes connections and clears the open graph"
      catalog_reopen_closes_connections_and_clears_the_open_graph;
    case "opened host reads live runtime and observes close"
      opened_host_reads_live_runtime_and_observes_close;
    case "open validates checkpoint before accessing keys"
      open_validates_checkpoint_before_accessing_keys;
    case
      "plaintext open restores cursor search and today without key access"
      plaintext_open_restores_cursor_search_and_today_without_key_access;
    case "failed reopen keeps the previous runtime"
      failed_reopen_keeps_the_previous_runtime;
    case "restoring a broken database fails before key access"
      restoring_a_broken_database_fails_before_key_access;
    case
      "encrypted open requires the selected key and configures title encryption"
      encrypted_open_requires_the_selected_key_and_configures_title_encryption;
    case "reset and invalid events do not require an open graph"
      reset_and_invalid_events_do_not_require_an_open_graph;
    case "sync events persist cursor and rebase the read runtime"
      sync_events_persist_cursor_and_rebase_the_read_runtime;
    case "authoritative confirmation is not limited to journals"
      authoritative_confirmation_is_not_limited_to_journals;
    case "snapshot import activates a real snapshot and reopens it"
      snapshot_import_activates_a_real_snapshot_and_reopens_it;
    case "encrypted import decrypts before opening the local graph"
      encrypted_import_decrypts_before_opening_the_local_graph;
    case
      "invalid snapshot does not replace the open runtime or checkpoint"
      invalid_snapshot_does_not_replace_the_open_runtime_or_checkpoint;
  ]
