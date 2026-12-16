open Test_util
module D = Datascript
let ok = function Ok value -> value | Error message -> failwith message
let old_id = "625e5ba9-fa25-4385-ad8b-f47d0f844387"
let new_id = "725e5ba9-fa25-4385-ad8b-f47d0f844388"
let audio_id = "825e5ba9-fa25-4385-ad8b-f47d0f844389"
let image_id = "925e5ba9-fa25-4385-ad8b-f47d0f844380"
let mkdir path = Unix.mkdir path 0o700; path
let write path text = ok (Asset_files.write_file path text)
let fixture root =
  let source = mkdir (Filename.concat root "source") in
  let active = Filename.concat source "graph.sqlite" in
  ignore (ok (Mobile_graph.create_local_graph (Yojson.Basic.to_string (`Assoc [
    "graphId",`String old_id; "name",`String "Source";
    "activePath",`String active; "checkpointPath",`String (Filename.concat source "sync.checkpoint")]))));
  let conn = ok (Graph_store.restore_conn active) in
  let asset uuid kind contents = D.Entity {D.db_id = None; attrs = [
    "block/uuid",D.One_value (D.Uuid uuid); "block/title",D.One_value (D.String uuid);
    "logseq.property.asset/type",D.One_value (D.String kind);
    "logseq.property.asset/checksum",D.One_value (D.String (Digest.to_hex (Digest.string contents)));
    "user/custom-property",D.One_value (D.String "Wert mit Ümlaut");
    "logseq.property.asset/size",D.One_value (D.Int64 (Int64.of_int (String.length contents)))]} in
  ignore (D.transact_conn conn [asset audio_id "mp3" "audio"; asset image_id "png" "image";
    D.Entity {D.db_id = None; attrs = ["block/uuid",D.One_value (D.Uuid "a25e5ba9-fa25-4385-ad8b-f47d0f844381");
      "block/title",D.One_value (D.String "Linked audio");
      "logseq.property.asset/type",D.One_value (D.String "mp3");
      "logseq.property.asset/external-url",D.One_value (D.String "https://example.invalid/audio.mp3")] }]);
  let db = D.conn_db conn in
  let block uuid = ok (match D.entid db "block/uuid" (D.Uuid uuid) with
    | Some eid -> (match Graph_read.block (fun s -> Ok s) db eid with Some b -> Ok b | None -> Error "block")
    | None -> Error "entity") in
  let assets = mkdir (Filename.concat source "Assets") in
  write (Filename.concat assets "foreign-prefix.mp3") "audio";
  write (Filename.concat assets (image_id ^ ".png")) "image";
  let projection = Filename.concat source "projection.sqlite" in
  let session = Sqlite.open_session projection in
  let model = Cache_model.create (Some (Sqlite.storage session)) in
  Cache_model.upsert_blocks model [{(block audio_id) with is_asset = true; sync_status = "pending"; local_path = Some "Assets/foreign-prefix.mp3"}] 0;
  source, active, projection, session, model
let complete_roundtrip () = Mobile_graph_test.with_directory (fun root ->
  let source,active,projection,session,model = fixture root in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    let before = ok (Graph_store.restore_db active) in
    let staging = mkdir (Filename.concat root "snapshot") in
    ok (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model);
    check_eq "audio" (ok (Asset_files.read_file (Filename.concat staging ("Assets/" ^ audio_id ^ ".mp3"))));
    check_eq "image" (ok (Asset_files.read_file (Filename.concat staging ("Assets/" ^ image_id ^ ".png"))));
    (* A foreign unsynced cache must never retain its original local path. *)
    write (Filename.concat staging "projection.sqlite") (ok (Asset_files.read_file projection));
    ok (Graph_backup.restore ~staging_path:staging ~graph_id:new_id ~original_graph_id:old_id ~name:"Restored");
    let restored = ok (Graph_store.restore_db (Filename.concat staging "graph.sqlite")) in
    List.iter (fun uuid ->
      let eid = Option.get (D.entid before "block/uuid" (D.Uuid uuid)) in
      check_eq (Some eid) (D.entid restored "block/uuid" (D.Uuid uuid));
      let data db = D.Db.datoms db D.Eavt ~e:eid () |> List.of_seq in
      check_eq (data before) (data restored)) [audio_id;image_id];
    let metadata db key = Option.bind (D.entid db "db/ident" (D.Keyword key)) (fun eid -> Graph_read.value db eid "kv/value") in
    check_eq (Some (D.Uuid new_id)) (metadata restored "logseq.kv/graph-uuid");
    check_eq (Some (D.Uuid old_id)) (metadata (ok (Graph_store.restore_db active)) "logseq.kv/graph-uuid");
    check_eq (metadata before "logseq.kv/graph-created-at") (metadata restored "logseq.kv/graph-created-at");
    check (Sys.file_exists (Filename.concat source "Assets/foreign-prefix.mp3"));
    let copied = Sqlite.open_session (Filename.concat staging "projection.sqlite") in
    Fun.protect ~finally:(fun () -> Sqlite.close copied) (fun () ->
      let restored_model = Cache_model.create (Some (Sqlite.storage copied)) in
      check_eq (Some ("Assets/" ^ audio_id ^ ".mp3")) (Option.bind (Cache_model.read_block restored_model audio_id) (fun b -> b.local_path)))))
let missing_and_corrupt_assets () = Mobile_graph_test.with_directory (fun root ->
  let source,active,projection,session,model = fixture root in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    write (Filename.concat source "Assets/foreign-prefix.mp3") "BAD";
    let staging = mkdir (Filename.concat root "bad") in
    check (Result.is_error (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model));
    Sys.remove (Filename.concat source "Assets/foreign-prefix.mp3");
    let staging = mkdir (Filename.concat root "missing") in
    check (Result.is_error (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model))))
let corrupt_restore () = Mobile_graph_test.with_directory (fun root ->
  let _,active,projection,session,model = fixture root in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    let staging = mkdir (Filename.concat root "snapshot") in
    ok (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model);
    write (Filename.concat staging ("Assets/" ^ image_id ^ ".png")) "BAD";
    check (Result.is_error (Graph_backup.restore ~staging_path:staging ~graph_id:new_id ~original_graph_id:old_id ~name:"Restored"));
    let db = ok (Graph_store.restore_db (Filename.concat staging "graph.sqlite")) in
    let eid = Option.get (D.entid db "db/ident" (D.Keyword "logseq.kv/graph-uuid")) in
    check_eq (Some (D.Uuid old_id)) (Graph_read.value db eid "kv/value")))
let fallback_uses_verified_canonical_asset () = Mobile_graph_test.with_directory (fun root ->
  let source,active,projection,session,model = fixture root in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    Sys.rename (Filename.concat source "Assets/foreign-prefix.mp3") (Filename.concat source ("Assets/" ^ audio_id ^ ".mp3"));
    let staging = mkdir (Filename.concat root "fallback") in
    ok (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model);
    check_eq "audio" (ok (Asset_files.read_file (Filename.concat staging ("Assets/" ^ audio_id ^ ".mp3"))))))
let invalid_local_state_is_rejected () =
  List.iter (fun invalid -> Mobile_graph_test.with_directory (fun root ->
    let source,active,projection,session,model = fixture root in
    Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
      let staging = mkdir (Filename.concat root "valid") in
      ok (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model);
      let corrupt directory =
        let checkpoint = Filename.concat directory "sync.checkpoint" in
        match invalid with
        | "e2ee" -> let conn = ok (Graph_store.restore_conn (Filename.concat directory "graph.sqlite")) in
          ignore (D.transact_conn conn [Graph_bootstrap.kv "logseq.kv/graph-rtc-e2ee?" (D.Bool true)])
        | "cursor" -> ok (Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create old_id Graph_bootstrap.schema_version 1))
        | "schema" -> ok (Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create old_id "0.0" 0))
        | _ -> ok (Sync_checkpoint.save_checkpoint_atomic checkpoint (Sync_checkpoint.create new_id Graph_bootstrap.schema_version 0)) in
      corrupt staging;
      check (Result.is_error (Graph_backup.restore ~staging_path:staging ~graph_id:new_id ~original_graph_id:old_id ~name:"Restored"));
      corrupt source;
      let rejected = mkdir (Filename.concat root "rejected") in
      check (Result.is_error (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:rejected ~model));
      check_eq [||] (Sys.readdir rejected)))) ["e2ee"; "cursor"; "schema"; "identity"]
let manifest_identity_is_rejected () = Mobile_graph_test.with_directory (fun root ->
  let _,active,projection,session,model = fixture root in
  Fun.protect ~finally:(fun () -> Sqlite.close session) (fun () ->
    let staging = mkdir (Filename.concat root "snapshot") in
    ok (Graph_backup.prepare ~active_path:active ~projection_path:projection ~graph_id:old_id ~staging_path:staging ~model);
    check (Result.is_error (Graph_backup.restore ~staging_path:staging ~graph_id:new_id ~original_graph_id:audio_id ~name:"Restored"))))
let cases = [
  Alcotest.test_case "local encryption cursor schema and checkpoint restrictions" `Quick invalid_local_state_is_rejected;
  Alcotest.test_case "manifest identity matches checkpoint before restore" `Quick manifest_identity_is_rejected;
  Alcotest.test_case "stale cache falls back to verified canonical asset" `Quick fallback_uses_verified_canonical_asset;
  Alcotest.test_case "restore rejects corrupt assets before identity activation" `Quick corrupt_restore;
  Alcotest.test_case "complete backup and independent portable restore" `Quick complete_roundtrip;
  Alcotest.test_case "missing and corrupt assets reject backup" `Quick missing_and_corrupt_assets]
