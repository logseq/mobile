(* Logseq markdown mirror format, pinned to upstream 7b80180b. This reads raw
   datoms: native presentation text intentionally has different reference rules. *)
module D = Datascript
module G = Graph_read
module V = Datascript_value
let get = G.value
let scalars s =
  let result=ref [] and i=ref 0 in
  while !i < String.length s do let d=String.get_utf_8_uchar s !i in
    result:=Uchar.utf_decode_uchar d :: !result; i:= !i + Uchar.utf_decode_length d done;
  List.rev !result
let uppercase s =
  let b=Buffer.create (String.length s) in
  List.iter (fun c -> match Uucp.Case.Map.to_upper c with `Self -> Buffer.add_utf_8_uchar b c | `Uchars cs -> List.iter (Buffer.add_utf_8_uchar b) cs) (scalars s);
  Buffer.contents b
let whitespace c = match Uchar.to_int c with
  | 0x09 | 0x0a | 0x0b | 0x0c | 0x0d | 0x20 | 0xa0 | 0x1680 | 0x2028 | 0x2029 | 0x202f | 0x205f | 0x3000 | 0xfeff -> true
  | n -> n >= 0x2000 && n <= 0x200a
let utf16_units s = List.fold_left (fun units c -> let n=Uchar.to_int c in
  if n <= 0xffff then n::units else let n=n-0x10000 in (0xdc00 + (n land 0x3ff)) :: (0xd800 + (n lsr 10)) :: units) [] (scalars s) |> List.rev
let text = function Some (D.String s) -> s | _ -> ""
let name s = match String.rindex_opt s '/' with None -> s | Some n -> String.sub s (n + 1) (String.length s - n - 1)
let scalar = function
  | D.String s | D.Uuid s -> s | D.Keyword s -> name s
  | D.Int64 n | D.Instant n -> Int64.to_string n
  | D.Bool b -> string_of_bool b | D.Float f -> if Float.is_integer f then Printf.sprintf "%.0f" f else string_of_float f
  | D.Nil -> "" | _ -> ""
let ident db id = match get db id "db/ident" with Some (D.Keyword s) -> s | _ -> ""
let uuid db id = Option.value ~default:"" (G.uuid_for_eid db id)
let is_page db id = get db id "block/name" <> None
let tag db id kind = List.exists (fun t -> ident db t = kind) (G.ref_eids db id "block/tags")
let title db id = text (get db id "block/title")
let replace re f s = Re.replace ~all:true (Re.compile re) ~f s
let literal a b s = replace (Re.str a) (fun _ -> b) s
let ref_re = Re.Perl.re "(#?)\\[\\[([0-9a-fA-F-]{36})\\]\\]"
let resolve_title db s =
  let rec loop depth s =
    if depth = 10 then s else
    let next = replace ref_re (fun m ->
      let prefix = Re.Group.get m 1 and id = Re.Group.get m 2 in
      match D.entid db "block/uuid" (D.Uuid id) with
      | Some eid when is_page db eid && get db eid "block/title" <> None ->
        let t = title db eid in
        if prefix = "#" && not (String.contains t ' ') then "#" ^ t
        else prefix ^ "[[" ^ t ^ "]]"
      | _ -> Re.Group.get m 0) s in
    if next = s then s else loop (depth + 1) next in
  loop 0 s
let order db id = G.string_value (get db id "block/order")
let compare_nodes db a b =
  let optional a b = match a,b with None,None -> 0 | None,_ -> 1 | _,None -> -1 | Some a,Some b -> String.compare a b in
  let n = optional (order db a) (order db b) in
  if n <> 0 then n else Int.compare a b
let property_derived db id = get db id "logseq.property/created-from-property" <> None || get db id "block/closed-value-property" <> None
let children ?(property_values=false) db id =
  V.datoms_by_ref db D.Aevt "block/parent" id |> Seq.map (fun (d:D.datom) -> d.e)
  |> Seq.filter (fun id -> property_values || not (property_derived db id))
  |> List.of_seq |> List.sort (compare_nodes db)
let mirrorable db id = is_page db id
  && (get db id "logseq.property/built-in?" <> Some (D.Bool true) || text (get db id "block/name") = "contents")
  && not (tag db id "logseq.class/Property") && not (G.page_is_hidden db id)
  && get db id "logseq.property.user/email" = None
let pages db = D.Db.datoms db D.Aevt ~a:"block/name" () |> Seq.map (fun (d:D.datom) -> d.e) |> List.of_seq
let entity_content db id = match get db id "block/title" with Some v -> scalar v | None -> Option.fold ~none:"" ~some:scalar (get db id "logseq.property/value")
let property_type db id = Option.fold ~none:"" ~some:scalar (get db id "logseq.property/type")
let property_title db id = match get db id "block/title", get db id "block/raw-title" with
  | Some v,_ | _,Some v -> scalar v | _ -> name (ident db id)
let property_attr a = match String.index_opt a '/' with
  | None -> false
  | Some n -> String_kit.index_of ~sub:".property" ~start:0 (String.sub a 0 n) <> None
let properties db id =
  let groups = Hashtbl.create 8 in
  D.Db.datoms db D.Eavt ~e:id () |> Seq.iter (fun (d:D.datom) ->
    if property_attr d.a && d.a <> "logseq.property/status" then
      match D.entid db "db/ident" (D.Keyword d.a) with
      | Some p when get db p "logseq.property/hide?" <> Some (D.Bool true) ->
        Hashtbl.replace groups p (d.v :: Option.value ~default:[] (Hashtbl.find_opt groups p))
      | _ -> ());
  Hashtbl.to_seq groups |> List.of_seq |> List.sort (fun (a,_) (b,_) ->
    let n=match order db a,order db b with None,None -> 0 | None,_ -> 1 | _,None -> -1 | Some a,Some b -> String.compare a b in
    if n<>0 then n else String.compare (uuid db a) (uuid db b))
let value_eid db p v = V.ref_eid db (ident db p) v
let datetime db n =
  if n >= 10000101L && n <= 99991231L then Journal.title db (Int64.to_int n)
  else if n >= 100000000000L then
    let t = Unix.localtime (Int64.to_float n /. 1000.) in
    Journal.formatter_of_date (Journal.format db) (t.Unix.tm_year + 1900,t.tm_mon + 1,t.tm_mday)
    ^ Printf.sprintf " %02d:%02d" t.tm_hour t.tm_min
  else Int64.to_string n
let value_text db p v = match value_eid db p v with
  | Some id -> let s = entity_content db id in
    if property_type db p = "node" && Dev_query.Unicode.trim s <> "" then "[[" ^ s ^ "]]" else s
  | None -> (match v with D.Int64 n when property_type db p = "datetime" -> datetime db n | _ -> scalar v)
let sorted_values db p vs = List.sort (fun a b ->
  let key v = match Option.bind (value_eid db p v) (order db) with
    | Some o -> 0,utf16_units o | None -> 1,utf16_units (value_text db p v) in compare (key a) (key b)) vs
let display_type db id = match get db id "logseq.property.node/display-type" with
  | Some v -> scalar v
  | None -> Option.value ~default:"" (G.display_type_for_eid db id)
let lines s = let xs = String.split_on_char '\n' (literal "\r\n" "\n" s) in
  (* cljs split-lines discards trailing empty lines. *)
  List.rev (let rec drop = function ""::xs -> drop xs | xs -> xs in drop (List.rev xs))
let format db id level content =
  match display_type db id with
  | "quote" -> String.concat "\n" (List.map (fun s -> if Dev_query.Unicode.trim s = "" then ">" else "> " ^ s) (if content = "" then [""] else lines content))
  | "code" ->
    let max_run = ref 0 and run = ref 0 in String.iter (fun c -> if c = '`' then (incr run; max_run := max !max_run !run) else run := 0) content;
    let fence = String.make (max 3 (!max_run + 1)) '`' in
    fence ^ text (get db id "logseq.property.code/lang") ^ "\n" ^ content ^ "\n" ^ fence
  | "math" -> "$$\n" ^ content ^ "\n$$"
  | _ -> match get db id "logseq.property/heading" with
    | Some (D.Int64 n) -> String.make (max 1 (min 6 (Int64.to_int n))) '#' ^ " " ^ replace (Re.Perl.re "^\\s?#+(?:\\s+|$)") (fun _ -> "") content
    | Some (D.Bool true) -> String.make (min (level + 1) 6) '#' ^ " " ^ replace (Re.Perl.re "^\\s?#+(?:\\s+|$)") (fun _ -> "") content
    | _ -> content
let tag_token t =
  if not (List.exists whitespace (scalars t)) && Re.execp (Re.Perl.compile_pat "^[^\\s#\\[\\](),.;:'\"`]+$") t then "#" ^ t else "#[[" ^ t ^ "]]"
let compare_utf16 a b = compare (utf16_units a) (utf16_units b)
let decorate db id content =
  let status = match get db id "logseq.property/status" with
    | Some v -> Some v
    | None when G.entity_is_instance_of db id "logseq.class/Task" -> Option.map (fun id -> D.Ref id) (G.default_task_status_eid db)
    | None -> None in
  let status = Option.map (fun v -> match V.ref_eid db "logseq.property/status" v with
    | Some id when ident db id = "logseq.property/empty-placeholder" -> ""
    | Some id -> entity_content db id | None -> scalar v) status in
  let marker = Option.map (fun s ->
    let b=Buffer.create (String.length s) and previous_space=ref false in
    List.iter (fun c -> if whitespace c then (if not !previous_space then Buffer.add_char b '-';previous_space:=true)
      else (Buffer.add_utf_8_uchar b c;previous_space:=false)) (scalars (uppercase (Dev_query.Unicode.trim s)));
    Buffer.contents b) status in
  let content = match marker with
    | Some s when s <> "" && content <> s && not (String.starts_with ~prefix:(s ^ " ") content) -> if Dev_query.Unicode.trim content = "" then s else s ^ " " ^ content
    | _ -> content in
  let existing = ref [] in
  let add t = existing := Dev_query.Unicode.lowercase t :: !existing in
  Re.all (Re.Perl.compile_pat "#\\[\\[([^\\[\\]]+)\\]\\]") content |> List.iter (fun m -> add (Re.Group.get m 1));
  Re.all (Re.Perl.compile_pat "(?:^|\\s)#([^\\s#\\[\\](),.;:'\"`]+)") content |> List.iter (fun m -> add (Re.Group.get m 1));
  let tokens = G.ref_eids db id "block/tags" |> List.filter_map (fun t ->
    if get db t "logseq.property/built-in?" = Some (D.Bool true) || String.starts_with ~prefix:"logseq.class/" (ident db t) then None
    else let t = match get db t "block/title" with Some v -> scalar v | _ -> text (get db t "block/name") in
    if Dev_query.Unicode.trim t = "" || List.mem (Dev_query.Unicode.lowercase t) !existing then None else Some (tag_token t)) |> List.sort compare_utf16 in
  if tokens = [] then content else content ^ " " ^ String.concat " " tokens
let image_formats = ["png";"jpg";"jpeg";"gif";"svg";"webp";"bmp";"ico";"avif";"cr2";"jxl"]
let asset_title db id content =
  let ext = Option.fold ~none:"" ~some:scalar (get db id "logseq.property.asset/type") in
  if List.mem (String.lowercase_ascii ext) image_formats && (tag db id "logseq.class/Asset" || get db id "logseq.property.asset/type" <> None) then
    let url = match get db id "logseq.property.asset/external-url" with Some (D.String s) when Dev_query.Unicode.trim s <> "" -> s | _ -> "../assets/" ^ uuid db id ^ "." ^ ext in
    let label = content |> literal "\\" "\\\\" |> literal "]" "\\]" |> literal "\r\n" " " |> literal "\n" " " |> Dev_query.Unicode.trim in
    "![" ^ label ^ "](" ^ (url |> literal " " "%20" |> literal "(" "%28" |> literal ")" "%29") ^ ")"
  else content

let asset_reference db id =
  let ext=Option.fold ~none:"" ~some:scalar (get db id "logseq.property.asset/type") in
  if List.mem (String.lowercase_ascii ext) image_formats
     && Option.fold ~none:true ~some:(fun v -> Dev_query.Unicode.trim (scalar v) = "") (get db id "logseq.property.asset/external-url")
  then Some ("assets/" ^ uuid db id ^ "." ^ ext) else None

type cache = {
  own: (int, ((int * bool),(string * string option)) Hashtbl.t) Hashtbl.t;
  props: (int, (int * D.value list) list) Hashtbl.t;
  mutable serializations:int;
}
let create_cache () = {own=Hashtbl.create 128;props=Hashtbl.create 128;serializations=0}
let invalidate cache ids =
  List.iter(fun id->Hashtbl.remove cache.own id;Hashtbl.remove cache.props id) ids
let own_serializations cache = cache.serializations
let cached_properties cache db id = match Hashtbl.find_opt cache.props id with Some p -> p | None ->
  let p=properties db id in Hashtbl.replace cache.props id p;p
let own_content cache db id level decorated =
  let bucket=match Hashtbl.find_opt cache.own id with Some bucket->bucket | None->let bucket=Hashtbl.create 2 in Hashtbl.replace cache.own id bucket;bucket in
  match Hashtbl.find_opt bucket (level,decorated) with Some s -> s | None ->
  cache.serializations <- cache.serializations + 1;
  let content=format db id level (asset_title db id (resolve_title db (title db id))) |> Dev_query.Unicode.trim in
  let content=if not decorated then content else match lines content with
    | [] -> decorate db id "" | first::rest -> String.concat "\n" (decorate db id first::rest) in
  let value=content,asset_reference db id in
  Hashtbl.replace bucket (level,decorated) value; value

(* Explicit work stack keeps arbitrary outline depths off the OCaml call stack.
   Embeds use independent ancestor sets; a source can be embedded more than once. *)
type task = Block of int * int * string * int list | Props of int * int * int list | Siblings of int list * int * int * int list | Value of int * D.value * int * int list | Raw_block of int * int * int list | Raw_siblings of int list * int * int list | Emit of string
type render_job = {
  db:D.db; cache:cache; out:Buffer.t; first:bool ref; stack:task list ref;
  mutable assets:string list;
}
let start_page ?cache db page =
  let cache=match cache with Some c -> c | None -> create_cache () in
  let out=Buffer.create 1024 and first=ref true in
  let stack=ref [Emit ("id:: " ^ uuid db page); Props(page,0,[])] in
  let body=children db page in
  if body <> [] then stack := !stack @ [Emit "";Siblings(body,1,1,[])];
  {db;cache;out;first;stack;assets=[]}
let advance ?(budget_ms=8.) ?(clock=Unix.gettimeofday) job =
  let db=job.db and cache=job.cache and out=job.out and first=job.first and stack=job.stack in
  let deadline=clock () +. budget_ms /. 1000. in
  let use_asset = Option.iter (fun path -> job.assets <- path::job.assets) in
  let emit s = if not !first then Buffer.add_char out '\n'; first := false; Buffer.add_string out s in
  let push tasks = stack := tasks @ !stack in
  let steps=ref 0 in
  while !stack <> [] && (!steps=0 || clock () < deadline) do
    incr steps;
    match !stack with
    | [] -> ()
    | task::rest -> stack := rest;
      match task with
      | Emit s -> emit s
      | Siblings([],_,_,_) -> ()
      | Siblings(id::ids,level,number,seen) ->
        let ordered = G.list_type db id = Some "number" in
        push [Block(id,level,(if ordered then string_of_int number ^ "." else "-"),seen); Siblings(ids,level,(if ordered then number + 1 else 1),seen)]
      | Props(id,level,seen) ->
        let indent = String.make (2 * level) ' ' in
        let tasks = cached_properties cache db id |> List.concat_map (fun (p,vs) ->
          let vs = sorted_values db p vs in
          let as_blocks = property_type db p = "default" && not (List.exists (fun v -> Option.exists (fun id -> get db id "block/closed-value-property" <> None) (value_eid db p v)) vs) in
          if as_blocks then Emit(indent ^ "* " ^ property_title db p ^ "::") :: List.map (fun v -> Value(p,v,level + 2,seen)) vs
          else [Emit(indent ^ "* " ^ property_title db p ^ ":: " ^ String.concat ", " (List.map (value_text db p) vs))]) in
        push tasks
      | Value(p,v,level,seen) ->
        let value_id = value_eid db p v in
        let content = match value_id with Some id -> resolve_title db (title db id) | None -> value_text db p v in
        emit (String.make (2 * (level - 1)) ' ' ^ "- " ^ content);
        (match value_id with Some id when not (List.mem id seen) -> push [Props(id,level,id::seen); Raw_siblings(children ~property_values:true db id,level + 1,id::seen)] | _ -> ())
      | Raw_siblings([],_,_) -> ()
      | Raw_siblings(id::ids,level,seen) -> push [Raw_block(id,level,seen);Raw_siblings(ids,level,seen)]
      | Raw_block(id,level,seen) ->
        if not (List.mem id seen) then (
          let content,asset=own_content cache db id level false in use_asset asset;
          let indent = String.make (2 * (level - 1)) ' ' in
          let content = String.concat ("\n" ^ indent ^ "  ") (lines content) in
          emit (indent ^ "-" ^ (if Dev_query.Unicode.trim content = "" then "" else " " ^ content));
          push [Props(id,level,id::seen);Raw_siblings(children ~property_values:true db id,level + 1,id::seen)])
      | Block(id,level,marker,seen) ->
          let own_children = Siblings(children db id,level + 1,1,seen) in
          match V.optional_ref_eid db "block/link" (get db id "block/link") with
          | Some target when not (is_page db target) && not (List.mem target seen) ->
            let raw,_ = own_content cache db id level false in
            let tail = match lines raw with [] | [_] -> [] | _::rest ->
              let indent=String.make (2 * level) ' ' in [Emit(indent ^ String.concat ("\n" ^ indent) rest)] in
            push (Block(target,level,(if G.list_type db target = Some "number" then "1." else "-"),target::seen) :: tail @ [Props(id,level,seen);own_children])
          | _ ->
            let content,asset=own_content cache db id level true in use_asset asset;
            let indent = String.make (2 * (level - 1)) ' ' in
            let continuation = indent ^ "  " in
            let content = String.concat ("\n" ^ continuation) (lines content) in
            emit (indent ^ marker ^ (if Dev_query.Unicode.trim content = "" then "" else " " ^ content));
            push [Props(id,level,seen); own_children]
  done;
  if !stack = [] then Some (Buffer.contents out,List.sort_uniq String.compare job.assets) else None
let render_page ?cache db page =
  let job=start_page ?cache db page in
  let result=ref None in
  while !result=None do result:=advance ~budget_ms:infinity job done;
  fst (Option.get !result)
