open Test_util
module D = Datascript
module E = Markdown_export
module M = Markdown_mirror
module R = Graph_read_test
let u n = Printf.sprintf "aaaaaaaa-aaaa-4aaa-8aaa-%012d" n
let f = R.field
let ref_ a id = f a (D.Ref_to (D.Temp_id (u id)))
let str a s = f a (D.String s)
let kw a s = f a (D.Keyword s)
let entity n title attrs = R.entity (u n) title attrs
let page n title attrs = entity n title (str "block/name" (String.lowercase_ascii title)::attrs)
let block ?(parent=1) n title attrs = entity n title (ref_ "block/page" 1::ref_ "block/parent" parent::str "block/order" (Printf.sprintf "%06d" n)::attrs)
let property n name kind attrs = entity n name (kw "db/ident" ("user.property/" ^ name)::kw "logseq.property/type" kind::attrs)
let conn () = D.create_conn ~schema:(R.schema @ ["user.property/notes",R.ref_attr;"user.property/friend",R.ref_attr;"logseq.property/status",R.ref_attr]) ()
let tx c ops = D.transact_conn c ops
let db c = D.conn_db c
let eid c n = Option.get (D.entid (db c) "block/uuid" (D.Uuid (u n)))
let render c = E.render_page (db c) (eid c 1)
let golden c body = Alcotest.(check string) "upstream golden bytes" ("id:: " ^ u 1 ^ body) (render c)
let semantic_golden () =
  let c=conn () in ignore(tx c [page 1 "Formats" [];
    block 2 "Heading block" [f "logseq.property/heading" (D.Int64 2L)];
    block 3 "quote line 1\nquote line 2" [kw "logseq.property.node/display-type" "quote"];
    block 4 "(println \"hi\")\n(+ 1 2)" [kw "logseq.property.node/display-type" "code";str "logseq.property.code/lang" "clojure"]]);
  golden c "\n\n- ## Heading block\n- > quote line 1\n  > quote line 2\n- ```clojure\n  (println \"hi\")\n  (+ 1 2)\n  ```"
let property_children_golden () =
  let c=conn () in ignore(tx c [property 20 "notes" "default" [];
    page 1 "Text Prop Children" [ref_ "user.property/notes" 21];
    entity 21 "page value" [ref_ "logseq.property/created-from-property" 20];
    block ~parent:21 22 "page value child" [];
    block 2 "body" [ref_ "user.property/notes" 23];
    entity 23 "block value" [ref_ "logseq.property/created-from-property" 20];
    block ~parent:23 24 "child of value" [];
    block ~parent:24 25 "grandchild" []; block 3 "after" []]);
  golden c "\n* notes::\n  - page value\n    - page value child\n\n- body\n  * notes::\n    - block value\n      - child of value\n        - grandchild\n- after"
let numbering_golden () =
  let c=conn () in ignore(tx c [page 1 "Ordered" [];page 20 "Project" [];
    entity 30 "Todo" [kw "db/ident" "logseq.property/status.todo"];
    block 2 "first" [R.refs "block/tags" [u 20];ref_ "logseq.property/status" 30;str "logseq.property/order-list-type" "number"];
    block ~parent:2 6 "child" [];block 3 "second" [str "logseq.property/order-list-type" "number"];
    block 4 "separator" [];block 5 "new list" [str "logseq.property/order-list-type" "number"]]);
  golden c "\n\n1. TODO first #Project\n  - child\n2. second\n- separator\n1. new list"
let multiline_golden () =
  let c=conn () in ignore(tx c [page 1 "Numbered Content" [];page 20 "Project" [];page 21 "Snippet" [];page 22 "Next" [];
    entity 30 "Todo" [];
    block 2 "intro\n1. continuation" [R.refs "block/tags" [u 20]];
    block 3 "1. code line" [R.refs "block/tags" [u 21];kw "logseq.property.node/display-type" "code"];
    block 4 "second" [R.refs "block/tags" [u 22];ref_ "logseq.property/status" 30]]);
  golden c "\n\n- intro #Project\n  1. continuation\n- ``` #Snippet\n  1. code line\n  ```\n- TODO second #Next"
let refs_embeds_and_node_property () =
  let c=conn () in ignore(tx c [property 20 "friend" "node" [];page 1 "Alice" [ref_ "user.property/friend" 30];page 30 "Bob" [];
    block 2 ("[[" ^ u 30 ^ "]] #[[" ^ u 30 ^ "]] [[" ^ u 3 ^ "]]") [];
    block 3 "Target" [];block 4 "" [ref_ "block/link" 3];block ~parent:3 5 "Target child" []]);
  golden c ("\n* friend:: [[Bob]]\n\n- [[Bob]] #Bob [[" ^ u 3 ^ "]]\n- Target\n  - Target child\n- Target\n  - Target child")
let filenames () =
  List.iter (fun (s,result) -> check_eq ~msg:s (M.normalize_file_stem s) result)
    ["A/B:C?",Some "A_B_C_";"CON",None;"lpt9",None;"A.  ",Some "A";"   ",None;"Cafe\204\129",Some "Café";"A\001B",Some "A_B"];
  check_eq (M.normalize_file_stem (String.make 200 'a')) (Some (String.make 160 'a'));
  check_eq (M.normalize_file_stem (String.concat "" (List.init 81 (fun _ -> "😀")))) (Some (String.concat "" (List.init 80 (fun _ -> "😀"))))
let with_dir fn =
  let path=Filename.temp_file "markdown-mirror-test" "" in Sys.remove path; Unix.mkdir path 0o700;
  let rec remove path = if Sys.is_directory path then (Sys.readdir path |> Array.iter (fun p -> remove (Filename.concat path p)); Unix.rmdir path) else Sys.remove path in
  Fun.protect ~finally:(fun () -> remove path) (fun () -> fn path)
let ok = function Ok x -> x | Error s -> Alcotest.fail s
let contents path = let c=open_in_bin path in Fun.protect ~finally:(fun () -> close_in c) (fun () -> really_input_string c (in_channel_length c))
let incremental_recovery () = with_dir (fun directory ->
  let c=conn () in ignore(tx c [page 1 "Source" [];page 30 "Target" [];block 2 ("[[" ^ u 30 ^ "]]") []]);
  let m=M.create directory in let first=ok (M.flush ~force:true m (db c)) in
  check (List.mem "pages/Source.md" first.changed); M.acknowledge m ~revision:first.revision;
  let path=Filename.concat first.path "pages/Source.md" in let stat=Unix.stat path in
  check_eq (ok (M.flush ~force:true m (db c))).changed [];
  check_eq (Unix.stat path).Unix.st_mtime stat.Unix.st_mtime;
  let before=db c in let r=tx c [D.Add(D.Entity_id(eid c 30),"block/title",D.String "Renamed")] in
  M.mark_changed m ~before ~after:(db c) r.tx_data;
  check (ok (M.flush m (db c))).pending;
  let report=ok (M.flush ~force:true m (db c)) in
  check (List.mem "pages/Target.md" report.changed && List.mem "pages/Renamed.md" report.changed && List.mem "pages/Source.md" report.changed);
  Alcotest.(check string) "renamed reference without block/refs" ("id:: " ^ u 1 ^ "\n\n- [[Renamed]]") (contents path);
  let restarted=M.create directory in let replay=ok (M.flush ~force:true restarted (db c)) in
  check_eq replay.changed report.changed;
  M.acknowledge restarted ~revision:replay.revision;
  check_eq (ok (M.flush ~force:true restarted (db c))).changed [];
  let before=db c in let r=tx c [D.RetractEntity (D.Entity_id(eid c 30))] in
  M.mark_changed restarted ~before ~after:(db c) r.tx_data;
  let deletion=ok(M.flush ~force:true restarted (db c)) in check (List.mem "pages/Renamed.md" deletion.changed);
  check (not(Sys.file_exists(Filename.concat first.path "pages/Renamed.md"))))
let collision_and_exclusions () =
  let c=conn () in ignore(tx c [page 1 "A/B" [];page 2 "A:B" [];page 3 "Contents" [f "logseq.property/built-in?" (D.Bool true)];
    page 4 "Internal" [f "logseq.property/built-in?" (D.Bool true)];page 5 "Hidden" [f "logseq.property/hide?" (D.Bool true)]]);
  let paths=M.page_relative_paths (db c) in
  check_eq (List.assoc (eid c 1) paths) "pages/A_B.md";
  check_eq (List.assoc (eid c 2) paths) "pages/A_B (2).md";
  check (List.mem_assoc (eid c 3) paths);check (not(List.mem_assoc (eid c 4) paths));check (not(List.mem_assoc (eid c 5) paths))
let deep_outline () =
  let c=conn () in ignore(tx c (page 1 "Deep" []::List.init 1500 (fun i -> block ~parent:(if i=0 then 1 else i+1) (i+2) "deep" [])));
  let s=render c in check (String.length s > 2000000)
let assets () = with_dir (fun directory ->
  let c=conn () in ignore(tx c [page 1 "Pictures" [];block 2 "cat]" [kw "logseq.property.asset/type" "png"]]);
  let m=M.create directory in check ((ok(M.flush ~force:true m (db c))).errors <> []);
  let file=Filename.concat directory "source.png" in let ch=open_out_bin file in output_string ch "image bytes";close_out ch;
  let r=ok(M.flush ~force:true ~asset_path:(fun id -> if id=u 2 then Some file else None) m (db c)) in
  check(List.mem ("assets/" ^ u 2 ^ ".png") r.changed);
  golden c ("\n\n- ![cat\\]](../assets/" ^ u 2 ^ ".png)"))
let local_host_hook_and_external_root () = with_dir (fun directory ->
  let graph_id=u 99 in
  let active=Filename.concat directory "graph.sqlite" and checkpoint=Filename.concat directory "checkpoint" in
  ignore(ok(Mobile_graph.create_local_graph (Yojson.Basic.to_string (`Assoc ["graphId",`String graph_id;"name",`String "Mirror integration";"activePath",`String active;"checkpointPath",`String checkpoint]))));
  let host=Mobile_graph_test.host () in
  ok(Mobile_graph.open_paths host graph_id active checkpoint false);
  let mirror_root=Some(Filename.concat directory "ExternalFiles/mirror") in
  let finish force =
    let pair=ref(ok(Mobile_graph.flush_markdown_mirror host ~force ~mirror_root ~asset_path:(fun _ -> None))) in
    while (snd !pair).pending do
      pair:=ok(Mobile_graph.flush_markdown_mirror host ~force:false ~mirror_root ~asset_path:(fun _ -> None))
    done; !pair in
  let _,initial=finish true in
  check_eq initial.path (Filename.concat directory ("ExternalFiles/mirror/" ^ graph_id ^ "/markdown"));
  ok(Mobile_graph.acknowledge_markdown_mirror host ~graph_id ~revision:initial.revision);
  let opened=Option.get !(host.current) in
  let anchor=List.hd(Option.get(Mobile_graph.blocks host)) in
  let op=Graph_runtime.queued_operation opened.read_runtime "mirror-local-edit" (Pending_ops.Save_title {uuid=anchor.uuid;title="Locally mirrored";expected_title=anchor.title}) in
  ok(Mobile_graph.stage host op);
  let _,queued=ok(Mobile_graph.flush_markdown_mirror host ~force:false ~mirror_root ~asset_path:(fun _ -> None)) in
  check queued.pending;
  let _,updated=finish true in
  check(updated.changed <> []);
  check_error(Mobile_graph.acknowledge_markdown_mirror host ~graph_id:"other" ~revision:updated.revision);
  ok(Mobile_graph.acknowledge_markdown_mirror host ~graph_id ~revision:updated.revision);
  ())
let symlinks_are_not_owned () = with_dir (fun directory ->
  let outside=Filename.concat directory "outside" in Unix.mkdir outside 0o700;
  let graph=Filename.concat directory "graph" in Unix.mkdir graph 0o700;
  let c=conn () in ignore(tx c [page 1 "Safe" []]);
  let m=M.create graph in let initial=ok(M.flush ~force:true m (db c)) in
  let pages=Filename.concat initial.path "pages" in Sys.remove(Filename.concat pages "Safe.md");Unix.rmdir pages;
  Unix.symlink outside pages;
  let before=db c in let r=tx c [D.Add(D.Entity_id(eid c 1),"block/title",D.String "New")] in
  M.mark_changed m ~before ~after:(db c) r.tx_data;
  check_error(M.flush ~force:true m (db c));
  check_eq (Array.length(Sys.readdir outside)) 0;
  Unix.unlink pages)
let property_children_are_raw_and_embed_continuations_survive () =
  let c=conn () in ignore(tx c [property 20 "notes" "default" [];page 1 "Props" [ref_ "user.property/notes" 21];
    entity 21 "value" [ref_ "logseq.property/created-from-property" 20];page 30 "Project" [];
    entity 31 "Todo" [];block ~parent:21 22 "child" [ref_ "logseq.property/status" 31;R.refs "block/tags" [u 30]];
    block 2 "source\ncontinuation" [ref_ "block/link" 3];block 3 "target" []]);
  golden c "\n* notes::\n  - value\n    - child\n\n- target\n  continuation\n- target"
let cyclic_embeds_keep_upstream_context () =
  let c=conn () in ignore(tx c [page 1 "Cycle" [];block 2 "A" [ref_ "block/link" 3];block 3 "B" [ref_ "block/link" 2]]);
  golden c "\n\n- A\n- B"
let settle ?(force=true) ?asset_path m db =
  let report=ref(ok(M.flush ~force ?asset_path m db)) and count=ref 0 in
  while (!report).pending do incr count;if !count>1000 then fail "mirror job did not settle";
    report:=ok(M.flush ?asset_path m db) done; !report
let review_filename_failures_are_per_page () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "A/B" [];page 2 "A:B" [];page 3 "A_B (2)" [];page 4 "CON" [];page 5 (String.concat "" (List.init 90(fun _->"漢"))) [];page 6 "Healthy" []]);
  let m=M.create directory in let r=settle m (db c) in
  check(List.mem "pages/Healthy.md" r.files);check(List.length r.errors >= 4);
  check(not(List.mem "pages/A_B (2).md" r.files));
  check(Sys.file_exists(Filename.concat r.path "pages/Healthy.md")))
let review_assets_only_from_entities_and_force_repair () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "Assets" [];block 2 ("literal ../assets/" ^ u 99 ^ ".png") [];
    block 3 ("../assets/" ^ u 98 ^ ".png") [kw "logseq.property.node/display-type" "code"];
    block 4 "image" [kw "logseq.property.asset/type" "jxl"];block 5 "raw" [kw "logseq.property.asset/type" "heic"]]);
  let source=Filename.concat directory "source.jxl" in let ch=open_out_bin source in output_string ch (String.make 200000 'x');close_out ch;
  let asset_path id=if id=u 4 then Some source else None in
  let m=M.create directory in let r=settle ~asset_path m (db c) in
  check_eq r.errors [];check(List.mem ("assets/" ^ u 4 ^ ".jxl") r.files);check(not(List.mem ("assets/" ^ u 5 ^ ".heic") r.files));
  M.acknowledge m ~revision:r.revision;
  Sys.remove(Filename.concat r.path "pages/Assets.md");Sys.remove(Filename.concat r.path ("assets/" ^ u 4 ^ ".jxl"));
  let repaired=settle ~asset_path m (db c) in
  check(Sys.file_exists(Filename.concat repaired.path "pages/Assets.md"));check(Sys.file_exists(Filename.concat repaired.path ("assets/" ^ u 4 ^ ".jxl"))))
let review_dangling_uuid_and_bold_tag () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "References" [];page 20 "Project" [];
    block 2 ("[[" ^ u 30 ^ "]] **Text #Project hier**") [R.refs "block/tags" [u 20]]]);
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in ignore(settle m (db c));
  let before=db c in let r=tx c [page 30 "Created later" []] in
  M.mark_changed m ~before ~after:(db c) r.tx_data;
  now:=2.;let r=settle ~force:false m (db c) in
  Alcotest.(check string) "dangling UUID resolves and bold tag is not duplicated" ("id:: " ^ u 1 ^ "\n\n- [[Created later]] **Text #Project hier**") (contents(Filename.concat r.path "pages/References.md")))
let review_single_edit_is_incremental () = with_dir(fun directory ->
  let c=conn () in ignore(tx c (page 1 "Large" []::List.init 1003(fun i->block (i+2) ("row " ^ string_of_int i) [])));
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in ignore(settle m (db c));let count=M.own_serializations m in
  let before=db c in let r=tx c [D.Add(D.Entity_id(eid c 502),"block/title",D.String "revised")] in
  M.mark_changed m ~before ~after:(db c) r.tx_data;
  check_eq (M.own_serializations m) count;
  now:=2.;ignore(settle ~force:false m (db c));check(M.own_serializations m-count <= 8))
let block_on page_id id title = entity id title [ref_ "block/page" page_id;ref_ "block/parent" page_id;str "block/order" "a"]
let change m c now ops = let before=db c in let r=tx c ops in M.mark_changed m ~before ~after:(db c) r.tx_data;now:= !now+.2.;settle ~force:false m (db c)
let review_duplicate_shift_and_swap () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "A/B" [];page 30 "A:B" [];block_on 1 2 "first";block_on 30 31 "second"]);
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in ignore(settle m (db c));
  let r=change m c now [D.RetractEntity(D.Entity_id(eid c 1))] in
  check(Sys.file_exists(Filename.concat r.path "pages/A_B.md"));check(not(Sys.file_exists(Filename.concat r.path "pages/A_B (2).md")));
  check(String_kit.index_of ~sub:"second" ~start:0 (contents(Filename.concat r.path "pages/A_B.md"))<>None);
  ignore(change m c now [page 40 "Other" [];block_on 40 41 "third"]);
  let r=change m c now [D.Add(D.Entity_id(eid c 30),"block/title",D.String "Other");D.Add(D.Entity_id(eid c 40),"block/title",D.String "A:B")] in
  check(String_kit.index_of ~sub:"second" ~start:0 (contents(Filename.concat r.path "pages/Other.md"))<>None);
  check(String_kit.index_of ~sub:"third" ~start:0 (contents(Filename.concat r.path "pages/A_B.md"))<>None))
let review_collision_keeps_dirty_and_deleted_asset_error_clears () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "A/B" [];page 30 "A:B" [];block_on 30 31 "old"]);
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in ignore(settle m (db c));
  let blocked=change m c now [page 40 "A_B (2)" [];D.Add(D.Entity_id(eid c 31),"block/title",D.String "updated")] in
  check(blocked.errors<>[]);check(not blocked.pending);
  let r=change m c now [D.RetractEntity(D.Entity_id(eid c 40))] in
  check_eq r.errors [];check(String_kit.index_of ~sub:"updated" ~start:0 (contents(Filename.concat r.path "pages/A_B (2).md"))<>None);
  let r=change m c now [page 50 "Missing image" [];entity 51 "cat" [ref_ "block/page" 50;ref_ "block/parent" 50;kw "logseq.property.asset/type" "png"]] in
  check(r.errors<>[]);check(not r.pending);
  let r=change m c now [D.RetractEntity(D.Entity_id(eid c 50))] in check_eq r.errors [])
let review_crash_between_manifest_and_write () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "A" [];block 2 "body" []]);
  let armed=ref false and now=ref 0. in
  let m=M.create ~clock:(fun()-> !now) ~after_plan_persist:(fun()->if !armed then failwith "injected crash") directory in
  ignore(settle m (db c));armed:=true;
  let before=db c in let r=tx c [D.Add(D.Entity_id(eid c 1),"block/title",D.String "Z")] in M.mark_changed m ~before ~after:(db c) r.tx_data;
  check_error(M.flush ~force:true m (db c));
  let recovered=M.create directory in let r=settle recovered (db c) in
  check(Sys.file_exists(Filename.concat r.path "pages/Z.md"));check(not(Sys.file_exists(Filename.concat r.path "pages/A.md"))))
let review_unmanaged_collision_and_case_rename () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "Foo" [];block 2 "body" []]);
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in
  let pages=Filename.concat directory "mirror/markdown/pages" in M.(ignore(current_path m));
  let rec mkdir p=if Sys.file_exists p then () else (mkdir(Filename.dirname p);Unix.mkdir p 0o700) in mkdir pages;
  let target=Filename.concat pages "Foo.md" in let ch=open_out_bin target in output_string ch "private USB note";close_out ch;
  let r=settle m (db c) in check(r.errors<>[]);check_eq (contents target) "private USB note";check(not(List.mem "pages/Foo.md" r.files));
  Sys.remove target;let r=settle m (db c) in check_eq r.errors [];
  let r=change m c now [D.Add(D.Entity_id(eid c 1),"block/title",D.String "foo");D.Add(D.Entity_id(eid c 2),"block/title",D.String "new bytes")] in check(Sys.file_exists(Filename.concat r.path "pages/foo.md"));
  check(String_kit.index_of ~sub:"new bytes" ~start:0 (contents(Filename.concat r.path "pages/foo.md"))<>None))
let review_default_status_raw_journal_and_eid_order () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "Tasks" [];entity 40 "Status" [kw "db/ident" "logseq.property/status";ref_ "logseq.property/default-value" 30;f "logseq.property/hide?" (D.Bool true)];
    entity 41 "Task" [kw "db/ident" "logseq.class/Task"];entity 30 "Todo" [];entity 31 "Done" [];
    block 3 "first by EID" [str "block/order" "same";R.refs "block/tags" [u 41]];block 2 "second by EID" [str "block/order" "same"];
    page 50 "Stored journal title" [f "block/journal-day" (D.Int64 20261001L)];block 4 ("[[" ^ u 50 ^ "]]") [str "block/order" "z"]]);
  golden c "\n\n- TODO first by EID\n- second by EID\n- [[Stored journal title]]";
  let now=ref 0. in let m=M.create ~clock:(fun()-> !now) directory in ignore(settle m (db c));
  let r=change m c now [D.Add(D.Entity_id(eid c 40),"logseq.property/default-value",D.Ref(eid c 31))] in
  check(String_kit.index_of ~sub:"DONE first by EID" ~start:0 (contents(Filename.concat r.path "pages/Tasks.md"))<>None);
  let r=change m c now [D.Add(D.Entity_id(eid c 31),"block/title",D.String "Completed")] in
  check(String_kit.index_of ~sub:"COMPLETED first by EID" ~start:0 (contents(Filename.concat r.path "pages/Tasks.md"))<>None))
let review_expired_budget_still_makes_progress () = with_dir(fun directory ->
  let c=conn () in ignore(tx c [page 1 "Progress" [];block 2 "first" [];block 3 "second" []]);
  let tick=ref 0. and quiet=ref 0. in
  let budget_clock () = tick:= !tick+.100.; !tick in
  let m=M.create ~clock:(fun()-> !quiet) ~budget_clock directory in
  let initial=settle m (db c) in check(not initial.pending);
  let r=change m c quiet [D.Add(D.Entity_id(eid c 2),"block/title",D.String "changed after expired deadline")] in
  check(not r.pending);check(String_kit.index_of ~sub:"changed after expired deadline" ~start:0 (contents(Filename.concat r.path "pages/Progress.md"))<>None);
  let manifest=Filename.concat r.path ".mirror-state.json" in let before=Unix.stat manifest in
  for _=1 to 5 do ignore(ok(M.flush m (db c))) done;
  check_eq (Unix.stat manifest).Unix.st_mtime before.Unix.st_mtime)
let review_identical_case_rename_reports_both_paths () =
  List.iter(fun alias -> with_dir(fun directory ->
    let c=conn () in ignore(tx c [page 1 "Note" [];block 2 "unchanged body" []]);
    let quiet=ref 0. in let m=M.create ~clock:(fun()-> !quiet) directory in
    let initial=settle m (db c) in M.acknowledge m ~revision:initial.revision;
    let old_path=Filename.concat initial.path "pages/Note.md" and new_path=Filename.concat initial.path "pages/note.md" in
    let bytes=contents old_path in
    if alias then Unix.link old_path new_path;
    let r=change m c quiet [D.Add(D.Entity_id(eid c 1),"block/title",D.String "note")] in
    check(List.mem "pages/Note.md" r.changed);check(List.mem "pages/note.md" r.changed);
    check(List.mem "pages/note.md" r.files);check(not(List.mem "pages/Note.md" r.files));
    check_eq (contents new_path) bytes;
    let names=Array.to_list(Sys.readdir(Filename.dirname new_path)) in
    check(List.mem "note.md" names);check(not(List.mem "Note.md" names));
    check(not(List.exists(fun name->String.starts_with ~prefix:".mirror-case-" name) names));
    M.acknowledge m ~revision:r.revision;
    check_eq (ok(M.flush m (db c))).changed [])) [false;true]
let cases = [case "review identical case rename reports both paths" review_identical_case_rename_reports_both_paths;case "review expired budget always progresses" review_expired_budget_still_makes_progress;case "review duplicate shift and path swap" review_duplicate_shift_and_swap;case "review blocked dirty and deleted error" review_collision_keeps_dirty_and_deleted_asset_error_clears;case "review crash manifest replay cleanup" review_crash_between_manifest_and_write;case "review unmanaged file and case rename" review_unmanaged_collision_and_case_rename;case "review implicit status raw journal EID order" review_default_status_raw_journal_and_eid_order;case "review invalid filenames isolate pages" review_filename_failures_are_per_page;case "review actual assets and force repair" review_assets_only_from_entities_and_force_repair;case "review dangling UUID and bold tags" review_dangling_uuid_and_bold_tag;case "review one of 1003 edits serializes <=8 own blocks" review_single_edit_is_incremental;case "cyclic embeds terminate in independent contexts" cyclic_embeds_keep_upstream_context;case "raw property descendants and embed continuation" property_children_are_raw_and_embed_continuations_survive;case "local host hook and external USB root" local_host_hook_and_external_root;case "symlinks cannot escape managed directory" symlinks_are_not_owned;case "upstream semantic golden" semantic_golden;case "upstream property children golden" property_children_golden;
  case "upstream numbered status tag golden" numbering_golden;case "upstream multiline golden" multiline_golden;
  case "page and block refs / embeds / node property" refs_embeds_and_node_property;case "cross-platform UTF filenames" filenames;
  case "rename delete durable acknowledgement" incremental_recovery;case "collisions and page filters" collision_and_exclusions;
  case "iterative 1500-deep outline" deep_outline;case "assets require real bytes" assets]
