(* Only paths recorded in the manifest are owned by this derived-file writer.
   Pending paths stay in the durable manifest until the host acknowledges Git. *)
module D = Datascript
module G = Graph_read
module E = Markdown_export
module V = Datascript_value
module IS = Set.Make(Int)
module SS = Set.Make(String)
module CS = Set.Make(struct type t=int * string let compare=compare end)
type report = {path:string; changed:string list; files:string list; errors:string list; has_changes:bool; revision:int; pending:bool}
type invalidation = {
  before:D.db;after:D.db;changes:CS.t;
  mutable changed:int list;pending:int Queue.t;mutable visited:IS.t;mutable edges:int Seq.t option;
}
type plan = { paths:(int * string) list; errors:string list;invalid:IS.t;ids:IS.t;by_id:(int,string) Hashtbl.t }
type t = {
  directory:string; path:string;
  mutable revision:int; mutable unacked:SS.t;
  mutable files:(int * string) list; mutable assets:SS.t; mutable page_assets:(int * SS.t) list; mutable dirty:IS.t; mutable full:bool;
  mutable changed_at:float; mutable indexed:bool; mutable load_error:string option;
  deps:(int,IS.t) Hashtbl.t; inverse:(int,IS.t) Hashtbl.t;
  uuid_deps:(int,SS.t) Hashtbl.t; uuid_inverse:(string,IS.t) Hashtbl.t;
  mutable queued:(D.db * D.db * CS.t) option;mutable invalidation:invalidation option;
  mutable plan_cache:plan option;mutable reconcile:bool;mutable deleted_pages:(int * string) list;
  mutable blocked:IS.t; mutable index_pending:(D.datom Seq.t * int option) option;mutable reset_index:bool;
  mutable file_list:string list;mutable change_list:string list;mutable owned_paths:SS.t;file_id_map:(int,string) Hashtbl.t;clock:unit -> float;budget_clock:unit -> float;after_plan_persist:unit -> unit;
  cache:E.cache; mutable active:(int * string * E.render_job) option;
  mutable errors:string list; mutable force_scan:bool;mutable changed_entities:IS.t;page_errors:(int,string) Hashtbl.t;

}
let current_path t = t.path
let manifest_name = ".mirror-state.json"
let safe_relative p =
  let parts = String.split_on_char '/' p in
  match parts with
  | [kind; file] when List.mem kind ["pages";"journals";"assets"] ->
    file <> "" && file <> "." && file <> ".." && not (String.contains file '\\')
    && not (String.contains file '\000')
  | _ -> false
let rec mkdir path =
  if path = "." || path = "/" then () else
  match Unix.lstat path with
  | {Unix.st_kind=Unix.S_DIR;_} -> mkdir (Filename.dirname path)
  | _ -> failwith ("mirror directory is not a real directory: " ^ path)
  | exception Unix.Unix_error(Unix.ENOENT,_,_) -> mkdir (Filename.dirname path); Unix.mkdir path 0o700
let check_file path = match Unix.lstat path with
  | {Unix.st_kind=Unix.S_REG;_} -> ()
  | _ -> failwith ("mirror refuses nonregular file: " ^ path)
  | exception Unix.Unix_error(Unix.ENOENT,_,_) -> ()
let read path = check_file path; match open_in_bin path with
  | ch -> Fun.protect ~finally:(fun () -> close_in_noerr ch) (fun () -> Some (really_input_string ch (in_channel_length ch)))
  | exception Sys_error _ when not (Sys.file_exists path) -> None
let sync_directory path =
  let fd=Unix.openfile path [Unix.O_RDONLY] 0 in
  Fun.protect ~finally:(fun () -> Unix.close fd)
    (fun () -> try Unix.fsync fd with Unix.Unix_error((Unix.EINVAL | Unix.EOPNOTSUPP),_,_) -> ())
let atomic path content =
  mkdir (Filename.dirname path); check_file path;
  let tmp, ch = Filename.open_temp_file ~temp_dir:(Filename.dirname path) ".mirror-" ".tmp" in
  Fun.protect ~finally:(fun () -> close_out_noerr ch; if Sys.file_exists tmp then Sys.remove tmp)
    (fun () -> output_string ch content; flush ch; Unix.fsync (Unix.descr_of_out_channel ch); close_out ch; Unix.rename tmp path;
      sync_directory (Filename.dirname path))
let persist t =
  let json = `Assoc ["revision",`Int t.revision;
    "unacked",`List (List.map (fun p -> `String p) (SS.elements t.unacked));
    "files",`List (List.map (fun (id,p) -> `List [`Int id;`String p]) t.files);
    "assets",`List (List.map (fun p -> `String p) (SS.elements t.assets));
    "pageAssets",`List (List.map (fun (id,ps) -> `List [`Int id;`List(List.map (fun p -> `String p) (SS.elements ps))]) t.page_assets)] in
  atomic (Filename.concat t.path manifest_name) (Yojson.Basic.to_string json)
let create ?mirror_root ?graph_id ?(clock=Unix.gettimeofday) ?(budget_clock=Unix.gettimeofday) ?(after_plan_persist=(fun () -> ())) directory =
  let path = match mirror_root,graph_id with Some root,Some id -> Filename.concat (Filename.concat root (Api.url_encode id)) "markdown" | _ -> Filename.concat directory "mirror/markdown" in
  let t = {directory;path;revision=0;unacked=SS.empty;files=[];assets=SS.empty;page_assets=[];dirty=IS.empty;full=true;changed_at=0.;indexed=false;load_error=None;deps=Hashtbl.create 128;inverse=Hashtbl.create 128;uuid_deps=Hashtbl.create 128;uuid_inverse=Hashtbl.create 128;queued=None;invalidation=None;plan_cache=None;reconcile=true;deleted_pages=[];blocked=IS.empty;index_pending=None;reset_index=false;file_list=[];change_list=[];owned_paths=SS.empty;file_id_map=Hashtbl.create 128;clock;budget_clock;after_plan_persist;cache=E.create_cache ();active=None;errors=[];force_scan=false;changed_entities=IS.empty;page_errors=Hashtbl.create 8} in
  (try match read (Filename.concat path manifest_name) with
   | None -> ()
   | Some s ->
     let open Yojson.Basic.Util in
     let j = Yojson.Basic.from_string s in
     t.revision <- j |> member "revision" |> to_int;
     t.unacked <- j |> member "unacked" |> to_list |> List.map to_string |> List.filter safe_relative |> SS.of_list;
     t.assets <- (match member "assets" j with `List ps -> ps |> List.map to_string |> List.filter safe_relative |> SS.of_list | _ -> SS.empty);
     t.page_assets <- (match member "pageAssets" j with `List entries -> List.filter_map (function
       | `List [`Int id;`List ps] -> Some(id,ps |> List.map to_string |> List.filter safe_relative |> SS.of_list) | _ -> None) entries | _ -> []);
     t.files <- j |> member "files" |> to_list |> List.filter_map (function
       | `List [`Int id;`String p] when safe_relative p -> Some(id,p) | _ -> None)
   with exn -> t.load_error <- Some ("Cannot read Markdown ownership manifest: " ^ Printexc.to_string exn));
  Hashtbl.clear t.file_id_map;List.iter(fun(id,path)->Hashtbl.replace t.file_id_map id path) t.files;
  t.owned_paths<-SS.of_list(List.map snd t.files);
  t.file_list<-SS.elements(SS.union t.assets t.owned_paths);
  t.change_list<-SS.elements t.unacked;
  t
let nfc text =
  let normalizer = Uunf.create `NFC and b = Buffer.create (String.length text) in
  let rec add v = match Uunf.add normalizer v with
    | `Uchar c -> Buffer.add_utf_8_uchar b c; add `Await | `Await | `End -> () in
  let i = ref 0 in
  while !i < String.length text do let d = String.get_utf_8_uchar text !i in
    add (`Uchar (Uchar.utf_decode_uchar d)); i := !i + Uchar.utf_decode_length d done;
  add `End; Buffer.contents b
let normalize_file_stem s =
  let s = nfc s in
  let b = Buffer.create (String.length s) in
  String.iter (fun c -> Buffer.add_char b (if Char.code c < 32 || String.contains "<>:\"|?*\\/" c then '_' else c)) s;
  let s = Buffer.contents b in
  let last = ref (String.length s) in
  while !last > 0 && (s.[!last-1] = ' ' || s.[!last-1] = '.') do decr last done;
  let i = ref 0 and units = ref 0 in
  while !i < !last && !units < 160 do
    let d = String.get_utf_8_uchar s !i in
    let n = if Uchar.to_int (Uchar.utf_decode_uchar d) > 0xffff then 2 else 1 in
    if !units + n > 160 then units := 160 else (units := !units + n; i := !i + Uchar.utf_decode_length d)
  done;
  let s = String.sub s 0 !i in
  let upper = String.uppercase_ascii s in
  let reserved = List.mem upper ["CON";"PRN";"AUX";"NUL"] ||
    (String.length upper = 4 && (String.starts_with ~prefix:"COM" upper || String.starts_with ~prefix:"LPT" upper) && upper.[3] >= '1' && upper.[3] <= '9') in
  if Dev_query.Unicode.trim s = "" || reserved then None else Some s
let page_plans db =
  let errors=ref [] in
  let error id message = errors := (id,message ^ ": " ^ E.uuid db id) :: !errors in
  let stems=Hashtbl.create 128 and journals=Hashtbl.create 16 in
  let all=E.pages db in
  List.iter (fun id -> match G.int_value (G.value db id "block/journal-day") with
    | Some day -> Hashtbl.replace journals day (id::Option.value ~default:[] (Hashtbl.find_opt journals day))
    | None -> match normalize_file_stem (E.title db id) with
      | Some stem -> Hashtbl.replace stems stem (id::Option.value ~default:[] (Hashtbl.find_opt stems stem))
      | None -> if E.mirrorable db id then error id "invalid-file-name") all;
  let plans=ref [] in
  let add id path = if E.mirrorable db id then (
    if String.length (Filename.basename path) > 255 then error id "filename-byte-limit"
    else plans := (id,path)::!plans) in
  Hashtbl.iter (fun stem ids -> List.sort (fun a b -> String.compare (E.uuid db a) (E.uuid db b)) ids
    |> List.iteri (fun n id -> add id ("pages/" ^ stem ^ (if n=0 then "" else Printf.sprintf " (%d)" (n+1)) ^ ".md"))) stems;
  Hashtbl.iter (fun day ids ->
    if List.length ids > 1 then List.iter (fun id -> if E.mirrorable db id then error id "duplicate-journal-day") ids
    else List.iter (fun id -> let day=string_of_int day in
      if String.length day=8 then add id (Printf.sprintf "journals/%s_%s_%s.md" (String.sub day 0 4) (String.sub day 4 2) (String.sub day 6 2))
      else if E.mirrorable db id then error id "invalid-journal-day") ids) journals;
  let grouped=Hashtbl.create 128 in
  List.iter (fun (id,path) -> Hashtbl.replace grouped path (id::Option.value ~default:[] (Hashtbl.find_opt grouped path))) !plans;
  let rejected=ref IS.empty in
  Hashtbl.iter (fun path ids -> if List.length ids > 1 then List.iter (fun id -> rejected:=IS.add id !rejected;error id ("duplicate-mirror-path " ^ path)) ids) grouped;
  List.filter (fun (id,_) -> not(IS.mem id !rejected)) !plans,List.rev !errors
let page_relative_paths db = fst(page_plans db)
let get_plan t db = match t.plan_cache with Some plan->plan | None->
  let paths,failures=page_plans db in
  let invalid=ref(List.fold_left(fun ids(id,_)->IS.add id ids) IS.empty failures) in
  let errors=ref(List.map snd failures) and paths=ref paths and stable=ref false in
  while not !stable do
    stable:=true;
    if not(IS.is_empty !invalid) then (
      let protected=Hashtbl.create 8 in List.iter(fun(id,path)->if IS.mem id !invalid then Hashtbl.replace protected path ()) t.files;
      paths:=List.filter(fun(id,path)->if Hashtbl.mem protected path && Hashtbl.find_opt t.file_id_map id<>Some path then (
        invalid:=IS.add id !invalid;stable:=false;errors:=("duplicate-mirror-path: " ^ path)::!errors;false) else true) !paths)
  done;
  let ids=List.fold_left(fun ids(id,_)->IS.add id ids) IS.empty !paths and by_id=Hashtbl.create(List.length !paths) in
  List.iter(fun(id,path)->Hashtbl.replace by_id id path) !paths;
  let plan={paths= !paths;errors= !errors;invalid= !invalid;ids;by_id} in
  t.plan_cache<-Some plan;t.reconcile<-true;plan
let page_for_entity db id =
  let seen = ref IS.empty and current = ref (Some id) and answer = ref None in
  while !current <> None do match !current with
  | None -> ()
  | Some id when IS.mem id !seen -> current := None
  | Some id -> seen := IS.add id !seen;
    if E.is_page db id then (answer := Some id;current := None)
    else match V.optional_ref_eid db "block/page" (G.value db id "block/page") with
      | Some p -> answer := Some p;current := None
      | None -> current := V.optional_ref_eid db "block/parent" (G.value db id "block/parent")
  done; !answer
let references db id =
  let refs = ref IS.empty in
  D.Db.datoms db D.Eavt ~e:id () |> Seq.iter (fun (d:D.datom) ->
    if d.a <> "block/parent" && d.a <> "block/page" then
      Option.iter (fun target -> refs := IS.add target !refs) (V.ref_eid db d.a d.v);
    (* A property-definition change also invalidates all users of that attr. *)
    Option.iter (fun p -> refs := IS.add p !refs) (D.entid db "db/ident" (D.Keyword d.a)));
  if G.entity_is_instance_of db id "logseq.class/Task" then (
    List.iter (fun attr -> Option.iter (fun p -> refs:=IS.add p !refs) (D.entid db "db/ident" (D.Keyword attr)))
      ["logseq.class/Task";"logseq.property/status"];
    Option.iter (fun p -> refs:=IS.add p !refs) (G.default_task_status_eid db));
  let content = E.title db id in
  let re = Re.compile E.ref_re in
  Re.all re content |> List.iter (fun m ->
    Option.iter (fun target -> refs := IS.add target !refs) (D.entid db "block/uuid" (D.Uuid (Re.Group.get m 2))));
  !refs
let index_entity t db id =
  let old=Option.value ~default:SS.empty (Hashtbl.find_opt t.uuid_deps id) in
  let fresh=Re.all (Re.compile E.ref_re) (E.title db id) |> List.fold_left (fun ids m -> SS.add (Re.Group.get m 2) ids) SS.empty in
  SS.iter (fun target -> let set=Option.value ~default:IS.empty (Hashtbl.find_opt t.uuid_inverse target) |> IS.remove id in
    if IS.is_empty set then Hashtbl.remove t.uuid_inverse target else Hashtbl.replace t.uuid_inverse target set) (SS.diff old fresh);
  SS.iter (fun target -> Hashtbl.replace t.uuid_inverse target (IS.add id (Option.value ~default:IS.empty (Hashtbl.find_opt t.uuid_inverse target)))) (SS.diff fresh old);
  Hashtbl.replace t.uuid_deps id fresh;
  let old = Option.value ~default:IS.empty (Hashtbl.find_opt t.deps id) in
  let fresh = references db id in
  IS.iter (fun target -> let set = Option.value ~default:IS.empty (Hashtbl.find_opt t.inverse target) |> IS.remove id in
    if IS.is_empty set then Hashtbl.remove t.inverse target else Hashtbl.replace t.inverse target set) (IS.diff old fresh);
  IS.iter (fun target -> Hashtbl.replace t.inverse target (IS.add id (Option.value ~default:IS.empty (Hashtbl.find_opt t.inverse target)))) (IS.diff fresh old);
  if IS.is_empty fresh then Hashtbl.remove t.deps id else Hashtbl.replace t.deps id fresh
let mark_changed t ~before ~after datoms =
  if datoms <> [] then (
    t.changed_at<-t.clock ();
    if not t.indexed then (t.full<-true;t.reset_index<-true;t.plan_cache<-None) else
    let changes=List.fold_left(fun changes(d:D.datom)->CS.add(d.e,d.a) changes) CS.empty datoms in
    t.queued<-Some(match t.queued with None -> before,after,changes | Some(first,_,previous)->first,after,CS.union previous changes))
let drain_changes t ~deadline =
  (match t.queued with None->() | Some(before,after,changes)->
    t.queued<-None;t.active<-None;
    let before,changes=match t.invalidation with None->before,changes | Some running->running.before,CS.union running.changes changes in
    if CS.exists(fun(_,a)->a=Journal.format_attr) changes then t.full<-true;
    if CS.exists(fun(id,a)->
      List.mem a ["block/title";"block/name";"block/uuid";"block/journal-day";"block/tags";"block/parent";"logseq.property/hide?";"logseq.property/deleted-at";"logseq.property/built-in?";"logseq.property.user/email"]
      && (E.is_page before id || E.is_page after id)) changes then t.plan_cache<-None;
    let ids=CS.fold(fun(id,_) ids->IS.add id ids) changes IS.empty in
    let pending=Queue.create () in IS.iter(fun id->Queue.add id pending) ids;
    t.invalidation<-Some{before;after;changes;changed=IS.elements ids;pending;visited=ids;edges=None});
  match t.invalidation with None->false | Some work->
    let steps=ref 0 in
    while (work.changed<>[] || work.edges<>None || not(Queue.is_empty work.pending)) && (!steps=0 || t.budget_clock ()<deadline) do
      incr steps;
      match work.changed,work.edges with
      | id::rest,_->work.changed<-rest;index_entity t work.after id
      | [],Some edges->(match Seq.uncons edges with
        | None->work.edges<-None
        | Some(next,rest)->work.edges<-Some rest;
          if not(IS.mem next work.visited) then (work.visited<-IS.add next work.visited;Queue.add next work.pending))
      | [],None ->
        let id=Queue.take work.pending in
        let sources=ref[IS.to_seq(Option.value ~default:IS.empty (Hashtbl.find_opt t.inverse id))] in
        List.iter(fun db->
          Option.iter(fun uuid->sources:=IS.to_seq(Option.value ~default:IS.empty (Hashtbl.find_opt t.uuid_inverse uuid))::!sources) (G.uuid_for_eid db id);
          List.iter(fun attr->sources:=(V.datoms_by_ref db D.Aevt attr id |> Seq.map(fun(d:D.datom)->d.e))::!sources)
            ["block/refs";"block/link";"logseq.property/created-from-property";"block/closed-value-property"];
          Option.iter(fun parent->sources:=List.to_seq[parent]::!sources) (V.optional_ref_eid db "block/parent" (G.value db id "block/parent"));
          Option.iter(fun page->t.dirty<-IS.add page t.dirty) (page_for_entity db id)) [work.before;work.after];
        index_entity t work.after id;
        work.edges<-Some(Seq.concat(List.to_seq !sources))
    done;
    if work.changed=[] && work.edges=None && Queue.is_empty work.pending then (
      E.invalidate t.cache (IS.elements work.visited);
      t.changed_entities<-IS.union t.changed_entities work.visited;t.invalidation<-None;t.reconcile<-true;false)
    else true
let refresh_inventory t =
  Hashtbl.clear t.file_id_map;List.iter(fun(id,path)->Hashtbl.replace t.file_id_map id path) t.files;
  t.owned_paths<-SS.of_list(List.map snd t.files);
  t.file_list<-SS.elements(SS.union t.assets t.owned_paths);
  t.change_list<-SS.elements t.unacked
let report t pending = {path=t.path;changed=t.change_list;files=t.file_list;errors=List.sort_uniq String.compare (t.errors @ List.of_seq(Hashtbl.to_seq_values t.page_errors));has_changes=not(SS.is_empty t.unacked);revision=t.revision;pending}
let progress_report t =
  let pending=not t.indexed || t.active<>None || not(IS.is_empty t.dirty) || t.queued<>None || t.invalidation<>None in
  if not pending then (t.force_scan<-false;t.changed_entities<-IS.empty);
  report t pending
let acknowledge t ~revision =
  if revision=t.revision && not(SS.is_empty t.unacked) then (t.unacked<-SS.empty;t.change_list<-[];persist t)
let files_equal a b =
  check_file a;check_file b;
  if not (Sys.file_exists a && Sys.file_exists b) then false
  else if (Unix.stat a).Unix.st_size <> (Unix.stat b).Unix.st_size then false else
  let ca=open_in_bin a and cb=open_in_bin b in
  Fun.protect ~finally:(fun () -> close_in_noerr ca;close_in_noerr cb) (fun () ->
    let ba=Bytes.create 65536 and bb=Bytes.create 65536 and equal=ref true and done_=ref false in
    while !equal && not !done_ do let na=input ca ba 0 65536 and nb=input cb bb 0 65536 in
      if na<>nb || Bytes.sub_string ba 0 na <> Bytes.sub_string bb 0 nb then equal:=false;
      if na=0 then done_:=true done; !equal)
let atomic_copy source destination =
  mkdir (Filename.dirname destination);check_file source;check_file destination;
  let temp,ch=Filename.open_temp_file ~temp_dir:(Filename.dirname destination) ".mirror-" ".tmp" in
  let input_=open_in_bin source in
  Fun.protect ~finally:(fun () -> close_in_noerr input_;close_out_noerr ch;if Sys.file_exists temp then Sys.remove temp) (fun () ->
    let bytes=Bytes.create 65536 and count=ref 1 in
    while !count<>0 do count:=input input_ bytes 0 65536;if !count<>0 then output ch bytes 0 !count done;
    flush ch;Unix.fsync(Unix.descr_of_out_channel ch);close_out ch;Unix.rename temp destination;sync_directory(Filename.dirname destination))
let prepare_asset ~verify asset_path t relative =
  if not(safe_relative relative) then failwith ("invalid-asset-path: " ^ relative);
  let file=Filename.basename relative in
  let id=match String.index_opt file '.' with Some n -> String.sub file 0 n | None -> file in
  let destination=Filename.concat t.path relative in
  if not verify && SS.mem relative t.assets && Sys.file_exists destination then (check_file destination;None) else
  match asset_path id with
  | Some source when Sys.file_exists source ->
    if files_equal source destination then None else if Sys.file_exists destination && not(SS.mem relative t.assets) then failwith ("unmanaged-file-collision: " ^ relative) else Some(relative,source)
  | _ -> if SS.mem relative t.assets && Sys.file_exists destination then (check_file destination;None) else failwith ("missing-asset: " ^ id)
let same_file a b =
  try let a=Unix.stat a and b=Unix.stat b in a.Unix.st_dev=b.Unix.st_dev && a.st_ino=b.st_ino with Unix.Unix_error(Unix.ENOENT,_,_) -> false
let rename_alias old_path new_path =
  (* A direct rename can be a no-op when case-insensitive lookup resolves both
     names to one inode. Going through our own temporary entry updates the name. *)
  let directory=Filename.dirname new_path in
  let temporary,channel=Filename.open_temp_file ~temp_dir:directory ".mirror-case-" ".tmp" in
  close_out channel;
  let moved=ref false and completed=ref false in
  Fun.protect ~finally:(fun () ->
    if (not !moved || !completed) && Sys.file_exists temporary then Sys.remove temporary;
    sync_directory directory)
    (fun () ->
      try
        Unix.rename old_path temporary;moved:=true;
        Unix.rename temporary new_path;completed:=true
      with exn ->
        if !moved && Sys.file_exists temporary && not(Sys.file_exists old_path) then
          (try Unix.rename temporary old_path;moved:=false with _ -> ());
        raise exn)
let flush ?(force=false) ?(asset_path=(fun _ -> None)) t db =
  try
    let budget_deadline=t.budget_clock () +. 0.008 in
    Option.iter failwith t.load_error;
    if not force && t.indexed && not t.full && t.queued=None && t.invalidation=None && IS.is_empty t.dirty && t.active=None then Ok(report t false)
    else if not force && not t.full && t.queued<>None && t.clock () -. t.changed_at < 1.5 then Ok(report t true)
    else (
      if force && not t.force_scan then (t.full<-true;t.force_scan<-true;t.reconcile<-true);
      if drain_changes t ~deadline:budget_deadline then Ok(report t true) else
      if t.indexed && not t.full && IS.is_empty t.dirty && t.active=None then Ok(report t false) else (
        mkdir t.path;List.iter (fun kind -> mkdir(Filename.concat t.path kind)) ["pages";"journals";"assets"];
        let plan=get_plan t db in
        let old=t.file_id_map and planned=plan.ids in
        if t.reconcile || t.full then (
          t.errors<-plan.errors;
          if t.full then (if not t.indexed then t.force_scan<-true;t.dirty<-IS.union t.dirty planned;t.full<-false);
          List.iter(fun(id,path)->if Hashtbl.find_opt old id<>Some path then t.dirty<-IS.add id t.dirty) plan.paths;
          t.blocked<-IS.union t.blocked (IS.diff t.dirty planned);
          t.dirty<-IS.union (IS.inter t.dirty planned) (IS.inter t.blocked planned);
          t.blocked<-IS.diff t.blocked planned;
          t.deleted_pages<-List.filter(fun(id,_)->not(IS.mem id planned) && not(IS.mem id plan.invalid)) t.files;
          t.reconcile<-false);
        Hashtbl.filter_map_inplace(fun id message -> if E.is_page db id then Some message else None) t.page_errors;
        if t.reset_index then (Hashtbl.clear t.deps;Hashtbl.clear t.inverse;Hashtbl.clear t.uuid_deps;Hashtbl.clear t.uuid_inverse;t.index_pending<-None;t.reset_index<-false);
        if not t.indexed then (
          let pending,last=Option.value ~default:(D.Db.datoms db D.Eavt (),None) t.index_pending in
          let pending=ref pending and last=ref last and done_=ref false and deadline=budget_deadline in
          let steps=ref 0 in
          while not !done_ && (!steps=0 || t.budget_clock ()<deadline) do
            incr steps;
            match Seq.uncons !pending with None->done_:=true | Some((d:D.datom),rest)->pending:=rest;
              if !last<>Some d.e then (index_entity t db d.e;last:=Some d.e)
          done;
          if !done_ then (t.indexed<-true;t.index_pending<-None) else t.index_pending<-Some(!pending,!last));
        let deadline=budget_deadline in
        let completed=ref [] and count=ref 0 and render_steps=ref 0 in
        while t.indexed && !count < 32 && (!render_steps=0 || t.budget_clock () < deadline) && (t.active<>None || not(IS.is_empty t.dirty)) do
          (match t.active with None -> let id=IS.min_elt t.dirty in
             (match Hashtbl.find_opt plan.by_id id with Some path -> t.active<-Some(id,path,E.start_page ~cache:t.cache db id) | None -> t.dirty<-IS.remove id t.dirty)
           | Some _ -> ());
          match t.active with None -> () | Some(id,path,job) ->
            incr render_steps;
            match E.advance ~clock:t.budget_clock ~budget_ms:(max 0.1 ((deadline -. t.budget_clock ()) *. 1000.)) job with
            | None -> ()
            | Some(content,assets) ->
              t.active<-None;t.dirty<-IS.remove id t.dirty;incr count;
              (try
                let existing=read(Filename.concat t.path path) in
                let owned=SS.mem path t.owned_paths || (existing<>None && SS.exists(fun old ->
                  same_file(Filename.concat t.path old)(Filename.concat t.path path)) t.owned_paths) in
                if not owned && Option.exists(fun bytes->bytes<>content) existing then failwith("unmanaged-file-collision: " ^ path);
                let copies=List.filter_map (fun path ->
                  let file=Filename.basename path in let uuid=match String.index_opt file '.' with Some n->String.sub file 0 n | None->file in
                  let verify=t.force_scan || Option.exists (fun id->IS.mem id t.changed_entities) (D.entid db "block/uuid" (D.Uuid uuid)) in
                  prepare_asset ~verify asset_path t path) assets in
                Hashtbl.remove t.page_errors id;
                completed:=(id,path,content,SS.of_list assets,copies)::!completed
               with exn -> Hashtbl.replace t.page_errors id (Printexc.to_string exn ^ " page=" ^ E.uuid db id))
        done;
        let completed=List.rev !completed in
        let deleted=t.deleted_pages in
        if completed=[] && deleted=[] then Ok(progress_report t) else (
        let changes=ref SS.empty in
        let writes=List.filter(fun(_,path,content,_,_) -> read(Filename.concat t.path path) <> Some content) completed in
        List.iter(fun(_,p,_,_,_) -> changes:=SS.add p !changes) writes;
        let copies=List.concat_map(fun(_,_,_,_,cs)->cs) completed |> List.sort_uniq compare in
        List.iter(fun(p,_)->changes:=SS.add p !changes) copies;
        let old_page_assets=Hashtbl.create(List.length t.page_assets) in List.iter(fun(id,ps)->Hashtbl.replace old_page_assets id ps) t.page_assets;
        let assets_by_page=Hashtbl.copy old_page_assets in
        List.iter(fun(id,_,_,ps,_)->Hashtbl.replace assets_by_page id ps) completed;
        let removed_ids=List.fold_left(fun ids(id,_)->IS.add id ids) IS.empty deleted in
        let completed_ids=List.fold_left(fun ids(id,_,_,_,_)->IS.add id ids) IS.empty completed in
        List.iter(fun(id,_)->Hashtbl.remove t.page_errors id) deleted;
        let next_files=List.filter(fun(id,_) -> not(IS.mem id removed_ids) && not(IS.mem id completed_ids)) t.files
          @ List.map(fun(id,path,_,_,_)->id,path) completed in
        let old_paths=SS.of_list(List.map snd t.files) and next_paths=SS.of_list(List.map snd next_files) in
        let path_deletes=SS.diff old_paths next_paths in
        changes:=SS.union !changes path_deletes;
        List.iter(fun(id,path,_,_,_)->if Hashtbl.find_opt old id<>Some path then changes:=SS.add path !changes) completed;
        let page_assets=List.map(fun(id,_) -> id,Option.value ~default:SS.empty (Hashtbl.find_opt assets_by_page id)) next_files in
        let assets=List.fold_left(fun all(_,ps)->SS.union all ps) SS.empty page_assets in
        let asset_deletes=SS.diff t.assets assets in
        changes:=SS.union !changes asset_deletes;
        let ownership_changed=List.length next_files<>List.length t.files
          || List.exists(fun(id,path)->Hashtbl.find_opt old id<>Some path) next_files
          || not(SS.equal assets t.assets)
          || List.exists(fun(id,ps)->not(SS.equal ps (Option.value ~default:SS.empty (Hashtbl.find_opt old_page_assets id)))) page_assets in
        let mutated=not(SS.is_empty !changes) || ownership_changed in
        if not(SS.is_empty !changes) then t.revision<-t.revision+1;
        t.unacked<-SS.union t.unacked !changes;
        t.files<-List.sort_uniq compare (t.files @ next_files);t.assets<-SS.union t.assets assets;if mutated then (persist t;t.after_plan_persist ());
        List.iter(fun(_,path,content,_,_)->atomic(Filename.concat t.path path) content) writes;
        List.iter(fun(path,source)->atomic_copy source (Filename.concat t.path path)) copies;
        let remove p = let path=Filename.concat t.path p in check_file path;if Sys.file_exists path then Sys.remove path;sync_directory(Filename.dirname path) in
        SS.iter(fun old ->
          match Seq.find(fun next->same_file(Filename.concat t.path old)(Filename.concat t.path next)) (SS.to_seq next_paths) with
          | Some next -> rename_alias (Filename.concat t.path old) (Filename.concat t.path next)
          | None -> remove old) path_deletes;
        SS.iter remove asset_deletes;
        t.files<-next_files;t.assets<-assets;t.page_assets<-page_assets;t.deleted_pages<-[];if mutated then persist t;
        if mutated then refresh_inventory t;
        Ok(progress_report t))))
  with exn -> t.full<-true;t.reconcile<-true;t.active<-None;Error(Printexc.to_string exn)

let own_serializations t = E.own_serializations t.cache
