module Ds = Datascript
module Model = Cache_model
module Ds_value = Datascript_value
module S = String_kit

type sidebar_pages =
  { favorites : Model.entity_summary list
  ; recent_pages : Model.entity_summary list
  }

let value db eid attr =
  match
    List.of_seq (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:attr ())
  with
  | datom :: _ -> Some datom.Ds.v
  | [] -> None

let string_value = function
  | Some (Ds.String value) -> Some value
  | _ -> None

let latest_code_language db =
  Option.bind (Ds.entid db "db/ident" (Ds.Keyword "logseq.kv/latest-code-lang"))
    (fun id -> match value db id "kv/value" with
      | Some (Ds.String language) when String.trim language <> "" -> Some language
      | _ -> None)

let uuid_value = function
  | Some (Ds.Uuid value) | Some (Ds.String value) -> Some value
  | _ -> None

let int_value = function
  | Some (Ds.Int64 value) -> Some (Int64.to_int value)
  | Some (Ds.Instant value) -> Some (Int64.to_int value)
  | _ -> None

let protected_string decrypt_title value =
  match string_value value with
  | Some value ->
    (match decrypt_title value with
     | Ok value -> Some value
     | Error message -> failwith ("decrypt graph title: " ^ message))
  | None -> None

let entity_title decrypt_title db eid =
  match int_value (value db eid "block/journal-day") with
  | Some day when Journal.valid_day day -> Some (Journal.title db day)
  | _ -> protected_string decrypt_title (value db eid "block/title")

let uuid_for_eid db eid = uuid_value (value db eid "block/uuid")

let has_ref db eid attr target_eid =
  Seq.exists
    (fun (datom : Ds.datom) ->
      Ds_value.ref_eid db attr datom.v = Some target_eid)
    (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:attr ())

let ref_eids db eid attr =
  List.of_seq (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:attr ())
  |> List.filter_map (fun (datom : Ds.datom) -> Ds_value.ref_eid db attr datom.v)

let has_tag db eid ident =
  Option.exists (has_ref db eid "block/tags")
    (Ds.entid db "db/ident" (Ds.Keyword ident))

let list_type_attr = "logseq.property/order-list-type"

let list_type db eid =
  let label = function
    | Some (Ds.String value | Ds.Keyword value) -> Some (String.lowercase_ascii value)
    | _ -> None in
  match value db eid list_type_attr with
  | None -> None
  | Some value_ ->
    match Ds_value.ref_eid db list_type_attr value_ with
    | Some id -> (match label (value db id "block/title") with
        | Some _ as title -> title
        | None -> label (value db id "block/name"))
    | None -> label (Some value_)

let outline_list_item db eid =
  value db eid "block/order" <> None
  && value db eid "block/closed-value-property" = None
  && value db eid "logseq.property/created-from-property" = None

let has_numbered_lists db =
  Seq.uncons (Ds.Db.datoms db Ds.Aevt ~a:list_type_attr ()) <> None

let numbered_list_markers db =
  let numbers = Hashtbl.create 8 in
  let styles = Hashtbl.create 8 in
  let numbered eid = list_type db eid = Some "number" in
  let style parent =
    let seen = Hashtbl.create 4 in
    let rec depth count eid =
      match Hashtbl.find_opt styles eid with
      | Some cached -> (count + cached) mod 3
      | None ->
        if Hashtbl.mem seen eid || not (numbered eid) then count mod 3
        else begin
          Hashtbl.add seen eid ();
          match ref_eids db eid "block/parent" with
          | next :: _ -> depth (count + 1) next
          | [] -> (count + 1) mod 3
        end in
    let result = depth 0 parent in
    Hashtbl.replace styles parent result;
    result in
  let rec alphabetic n =
    let letter = String.make 1 (Char.chr (Char.code 'a' + (n - 1) mod 26)) in
    if n <= 26 then letter else alphabetic ((n - 1) / 26) ^ letter in
  let roman n =
    let result = Buffer.create 8 in
    ignore (List.fold_left (fun remaining (value, numeral) ->
      for _ = 1 to remaining / value do Buffer.add_string result numeral done;
      remaining mod value) n
      [1000, "M"; 900, "CM"; 500, "D"; 400, "CD"; 100, "C"; 90, "XC"; 50, "L";
       40, "XL"; 10, "X"; 9, "IX"; 5, "V"; 4, "IV"; 1, "I"]);
    Buffer.contents result in
  let table parent =
    match Hashtbl.find_opt numbers parent with
    | Some table -> table
    | None ->
      let table = Hashtbl.create 16 in
      let siblings = Ds_value.datoms_by_ref db Ds.Aevt "block/parent" parent
        |> Seq.filter_map (fun (d : Ds.datom) ->
             if outline_list_item db d.e then
               Option.map (fun order -> order, d.e) (string_value (value db d.e "block/order"))
             else None)
        |> List.of_seq |> List.sort compare in
      let style = style parent in
      ignore (List.fold_left (fun count (_, eid) ->
        if numbered eid then begin
          let marker = match style with
            | 1 -> alphabetic count | 2 -> roman count | _ -> string_of_int count in
          Hashtbl.add table eid (count, marker ^ ".");
          count + 1
        end else 1) 1 siblings);
      Hashtbl.add numbers parent table;
      table in
  fun eid ->
    if not (numbered eid) then None
    else match ref_eids db eid "block/parent" with
      | [] -> Some (1, "1.")
      | parent :: _ -> Hashtbl.find_opt (table parent) eid

let is_comments_area db eid = has_tag db eid "logseq.class/Comments"

let is_comment db eid =
  has_tag db eid "logseq.class/Comment"
  || List.exists (is_comments_area db) (ref_eids db eid "block/parent")

let block_classes_provide_property db eid attr =
  match Ds.entid db "db/ident" (Ds.Keyword attr) with
  | None -> false
  | Some property ->
    let visited = Hashtbl.create 8 in
    let rec provides tag =
      if Hashtbl.mem visited tag then false else (
        Hashtbl.add visited tag ();
        has_ref db tag "logseq.property.class/properties" property
        || List.exists provides (ref_eids db tag "logseq.property.class/extends")) in
    List.exists provides (ref_eids db eid "block/tags")

let class_descendants db root_eid =
  let rec loop pending seen =
    match pending with
    | [] -> seen
    | eid :: rest ->
      if List.mem eid seen then loop rest seen
      else
        loop
          (List.of_seq
             (Ds_value.datoms_by_ref db Ds.Aevt "logseq.property.class/extends"
                eid)
          |> List.map (fun (datom : Ds.datom) -> datom.e)
          |> fun children -> children @ rest)
          (eid :: seen)
  in
  loop [ root_eid ] []

let entity_is_instance_of db eid class_ident =
  match ref_eids db eid "block/tags" with
  | [] -> false
  | tags ->
    (match Ds.entid db "db/ident" (Ds.Keyword class_ident) with
     | Some class_eid ->
       let accepted = class_descendants db class_eid in
       List.exists (fun eid -> List.mem eid accepted) tags
     | None -> false)

let node_icon db uuid =
  let descriptor = function
    | Ds.String id | Ds.Keyword id when String.trim id <> "" ->
      Some (`Assoc ["type", `String "tabler-icon"; "id", `String id])
    | Ds.Map fields ->
      let lookup key = List.assoc_opt (Ds.Keyword key) fields in
      let text = function Some (Ds.String value | Ds.Keyword value) -> Some value | _ -> None in
      (match text (lookup "type"), text (lookup "id") with
       | Some ("emoji" | "tabler-icon" as kind), Some id when String.trim id <> "" ->
         Some (`Assoc (["type", `String kind; "id", `String id]
           @ (match text (lookup "color") with Some color -> ["color", `String color] | None -> [])
           @ (match lookup "skin" with Some (Ds.Int64 skin) when skin >= 1L && skin <= 6L -> ["skin", `Int (Int64.to_int skin)] | _ -> [])))
       | _ -> None)
    | _ -> None in
  let own eid = Option.bind (value db eid "logseq.property/icon") descriptor in
  let default id = Some (`Assoc ["type", `String "tabler-icon"; "id", `String id]) in
  Option.bind (Ds.entid db "block/uuid" (Ds.Uuid uuid)) (fun eid ->
    match own eid with
    | Some _ as icon -> icon
    | None ->
      if entity_is_instance_of db eid "logseq.class/Tag" then default "hash"
      else if entity_is_instance_of db eid "logseq.class/Property" then default "letter-p"
      else if string_value (value db eid "logseq.property.asset/type") = Some "pdf" then default "book"
      else match List.find_map own (List.sort compare (ref_eids db eid "block/tags")) with
        | Some _ as icon -> icon
        | None -> None)

let tag_display_type db tag_eid =
  List.find_map (fun (ident, display) ->
    match Ds.entid db "db/ident" (Ds.Keyword ident) with
    | Some eid when List.mem tag_eid (class_descendants db eid) -> Some display
    | _ -> None)
    ["logseq.class/Math-block", "math";
     "logseq.class/Quote-block", "quote";
     "logseq.class/Code-block", "code"]

let display_type_for_eid db eid =
  match value db eid "logseq.property.node/display-type" with
  | Some (Ds.Keyword ("math" | "quote" | "code" as display)) -> Some display
  | _ -> List.find_map (tag_display_type db) (ref_eids db eid "block/tags")

let default_task_status_eid db =
  let configured =
    Option.bind (Ds.entid db "db/ident" (Ds.Keyword "logseq.property/status"))
      (fun eid -> Ds_value.optional_ref_eid db "logseq.property/default-value"
        (value db eid "logseq.property/default-value")) in
  match configured with
  | Some _ -> configured
  | None -> Ds.entid db "db/ident" (Ds.Keyword "logseq.property/status.todo")

let title_markup decrypt_title db title =
  let rec resolve seen depth title =
    if String_kit.is_large_title title then [Markup.Markup_text title] else
    let summaries = Ref_text.page_names title |> List.sort_uniq String.compare
      |> List.filter_map (fun uuid ->
        if not (Ref_text.is_uuid uuid) then None else
        match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
        | None -> None
        | Some eid -> Option.map (fun source ->
          let title = if depth >= 16 || List.mem uuid seen then "…"
            else Markup.plain_text (resolve (uuid :: seen) (depth + 1) source) in
          {Model.uuid; title}) (entity_title decrypt_title db eid)) in
    Markup.parse summaries summaries title
  in resolve [] 0 title

let display_title decrypt_title db title =
  Markup.plain_text (title_markup decrypt_title db title)

let entity_summary decrypt_title db eid =
  let uuid = uuid_for_eid db eid in
  let title = entity_title decrypt_title db eid in
  match (uuid, title) with
  | Some uuid, Some title -> Some { Model.uuid; title = display_title decrypt_title db title }
  | _ -> None

let entity_summaries decrypt_title db eid attr =
  List.of_seq (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:attr ())
  |> List.filter_map (fun (datom : Ds.datom) ->
    match Ds_value.ref_eid db attr datom.v with
    | Some eid -> entity_summary decrypt_title db eid
    | None -> None)

let tag_is_visible_in_node db eid =
  value db eid "db/ident" <> Some (Ds.Keyword "logseq.class/Task")
  && value db eid "logseq.property.class/hide-from-node"
     <> Some (Ds.Bool true)

let tag_summaries decrypt_title db eid visible =
  List.of_seq (Ds.Db.datoms db Ds.Eavt ~e:eid ~a:"block/tags" ())
  |> List.filter_map (fun (datom : Ds.datom) ->
    match Ds_value.ref_eid db "block/tags" datom.v with
    | Some tag_eid ->
      if
        visible tag_eid
        && entity_is_instance_of db tag_eid "logseq.class/Tag"
      then entity_summary decrypt_title db tag_eid
      else None
    | None -> None)

let visible_tag_summaries decrypt_title db eid =
  tag_summaries decrypt_title db eid (tag_is_visible_in_node db)

let rec breadcrumbs_loop decrypt_title db seen eid ancestors =
  if List.mem eid seen then ancestors
  else
    match
      Ds_value.optional_ref_eid db "block/parent"
        (value db eid "block/parent")
    with
    | Some parent_eid ->
      let ancestors =
        match entity_summary decrypt_title db parent_eid with
        | Some summary -> summary :: ancestors
        | None -> ancestors
      in
      breadcrumbs_loop decrypt_title db (eid :: seen) parent_eid ancestors
    | None -> ancestors

let breadcrumbs decrypt_title db eid =
  breadcrumbs_loop decrypt_title db [] eid []

let recycled db eid =
  let rec loop seen eid =
    if List.mem eid seen then false
    else if Option.is_some (value db eid "logseq.property/deleted-at") then true
    else match Ds_value.optional_ref_eid db "block/parent" (value db eid "block/parent") with
      | Some parent -> loop (eid :: seen) parent
      | None -> false
  in loop [] eid

let scope_closed_value_eids db ~owner choices =
  let tags = ref_eids db owner "block/tags" in
  let classes = match Ds.entid db "db/ident" (Ds.Keyword "logseq.class/Tag") with
    | Some tag when List.mem tag tags -> owner :: tags
    | _ -> tags in
  let excluded = List.concat_map (fun tag -> ref_eids db tag "logseq.property/choice-exclusions") tags in
  List.filter (fun eid -> match ref_eids db eid "logseq.property/choice-classes" with
    | [] -> not (List.mem eid excluded)
    | scopes -> List.exists (fun scope -> List.mem scope classes) scopes) choices

let closed_value_eids db property_eid = Datascript_value.datoms_by_ref db Ds.Aevt "block/closed-value-property" property_eid
    |> Seq.map (fun (datom : Ds.datom) -> datom.e)
    |> Seq.filter (fun eid -> not (recycled db eid))
    |> List.of_seq
    |> List.sort (fun a b -> compare (string_value (value db a "block/order"), a)
        (string_value (value db b "block/order"), b))

let choice_metadata decrypt_title db eid =
  let ident = match value db eid "db/ident" with Some (Ds.Keyword ident) -> Some ident | _ -> None in
  let uuid = Option.value ~default:(Option.value ~default:"" ident) (uuid_for_eid db eid) in
  if uuid = "" then None else
  let title = Option.value ~default:uuid (entity_title decrypt_title db eid) in
  let icon_field field = match value db eid "logseq.property/icon" with
    | Some (Ds.Map fields) -> (match List.assoc_opt (Ds.Keyword field) fields with
        | Some (Ds.String text) | Some (Ds.Keyword text) -> Some text | _ -> None)
    | _ -> None in
  Some {Model.uuid; ident; title; icon_type = icon_field "type";
    icon_id = icon_field "id"; icon_color = icon_field "color"}

let choice_for_eid decrypt_title db eid property =
  let selected = Ds_value.optional_ref_eid db property (value db eid property) in
  let selected =
    if selected = None && property = "logseq.property/status"
       && value db eid property = None
       && (entity_is_instance_of db eid "logseq.class/Task"
           || block_classes_provide_property db eid property)
    then default_task_status_eid db else selected in
  Option.bind selected (fun selected ->
    if value db selected "db/ident" = Some (Ds.Keyword "logseq.property/empty-placeholder")
    then None else choice_metadata decrypt_title db selected)

let property_choices decrypt_title db property =
  match Ds.entid db "db/ident" (Ds.Keyword property) with
  | None -> []
  | Some property_eid -> closed_value_eids db property_eid
    |> List.filter_map (choice_metadata decrypt_title db)

let status_for_eid decrypt_title db eid =
  choice_for_eid decrypt_title db eid "logseq.property/status"

let read_block ?(with_breadcrumbs = true) ?page_info ?fields decrypt_title db eid =
  let attributes = Hashtbl.create 24 in
  (match fields with
   | None ->
     Seq.iter (fun (datom : Ds.datom) ->
       if not (Hashtbl.mem attributes datom.a) then
         Hashtbl.add attributes datom.a datom.v)
       (Ds.Db.datoms db Ds.Eavt ~e:eid ())
   | Some fields ->
     List.iter (fun attr ->
       Option.iter (fun value -> Hashtbl.replace attributes attr value)
         (value db eid attr)) fields);
  let original_value = value in
  let value db entity attr =
    if entity = eid then Hashtbl.find_opt attributes attr
    else original_value db entity attr in
  let uuid = uuid_value (value db eid "block/uuid") in
  let title = entity_title decrypt_title db eid in
  let name = value db eid "block/name" in
  match name with
  | Some _ -> None
  | None ->
    (match (uuid, title) with
     | Some uuid, Some title ->
       let referenced_uuid attr =
         match
           Ds_value.optional_ref_eid db attr (value db eid attr)
         with
         | Some eid -> uuid_for_eid db eid
         | None -> None
       in
       let page_eid =
         Ds_value.optional_ref_eid db "block/page" (value db eid "block/page")
       in
       let page_id =
         match page_info with
         | Some info -> fst (Lazy.force info)
         | None -> Option.value ~default:""
           (match page_eid with
            | Some eid -> uuid_for_eid db eid
            | None -> None)
       in
       let ancestors =
         if with_breadcrumbs then breadcrumbs decrypt_title db eid else []
       in
       let journal =
         match page_info with
         | Some info -> snd (Lazy.force info)
         | None -> match page_eid with
         | Some page_eid ->
           let title =
             match ancestors with
             | [] ->
               entity_title decrypt_title db page_eid
             | _ ->
               List.find_map
                 (fun (summary : Model.entity_summary) ->
                   if summary.uuid = page_id then Some summary.title
                   else None)
                 ancestors
           in
           let day = int_value (value db page_eid "block/journal-day") in
           (match (title, day) with
            | Some title, Some day -> Some (title, day)
            | _ -> None)
         | None -> None
       in
       let created_at =
         Option.value ~default:0 (int_value (value db eid "block/created-at"))
       in
       Some
         {
           Model.uuid;
           title;
           page_id;
           parent_id = referenced_uuid "block/parent";
           order = string_value (value db eid "block/order");
           created_at;
           updated_at =
             Option.value ~default:created_at
               (int_value (value db eid "block/updated-at"));
           sync_status = "synced";
           tags = visible_tag_summaries decrypt_title db eid;
           references = entity_summaries decrypt_title db eid "block/refs";
           breadcrumbs = ancestors;
           priority = choice_for_eid decrypt_title db eid "logseq.property/priority";
           status = status_for_eid decrypt_title db eid;
           display_type = display_type_for_eid db eid;
           is_asset = entity_is_instance_of db eid "logseq.class/Asset";
           asset_type =
             string_value (value db eid "logseq.property.asset/type");
           asset_size =
             int_value (value db eid "logseq.property.asset/size");
           asset_checksum =
             string_value (value db eid "logseq.property.asset/checksum");
           local_path = None;
           journal;
         }
     | _ -> None)

let block ?with_breadcrumbs decrypt_title db eid =
  read_block ?with_breadcrumbs decrypt_title db eid

let page_is_hidden db eid =
  let rec loop seen eid =
    if List.mem eid seen then false
    else if value db eid "logseq.property/hide?" = Some (Ds.Bool true) then true
    else if Option.is_some (value db eid "logseq.property/deleted-at") then true
    else
      match
        Ds_value.optional_ref_eid db "block/parent"
          (value db eid "block/parent")
      with
      | Some parent_eid -> loop (eid :: seen) parent_eid
      | None -> false
  in
  loop [] eid

let namespace_children db eid =
  Ds_value.datoms_by_ref db Ds.Aevt "block/parent" eid
  |> Seq.filter_map (fun (datom : Ds.datom) ->
    match string_value (value db datom.e "block/name") with
    | Some _ when value db datom.e "logseq.property/deleted-at" = None -> Some datom.e
    | _ -> None)

let library_entity db eid =
  value db eid "logseq.property/built-in?" = Some (Ds.Bool true)
  && string_value (value db eid "block/title") = Some "Library"

let namespace_parent db eid =
  match ref_eids db eid "block/parent" with
  | [parent] when not (library_entity db parent) -> Some parent
  | _ -> None

let page_summary decrypt_title db eid =
  let uuid = uuid_for_eid db eid in
  let title = entity_title decrypt_title db eid in
  let name = match string_value (value db eid "block/name") with
    | Some _ as name -> name
    | None when List.exists (entity_is_instance_of db eid)
        ["logseq.class/Page"; "logseq.class/Tag"; "logseq.class/Property"; "logseq.class/Journal"] -> title
    | None -> None in
  match (uuid, title, name) with
  | Some uuid, Some title, Some name ->
    if
      S.trim title <> ""
      && not (library_entity db eid)
      && not (S.starts_with ~prefix:"$$$" name)
      && not (page_is_hidden db eid)
    then Some { Model.uuid; title = display_title decrypt_title db title }
    else None
  | _ -> None

let namespace_breadcrumbs decrypt_title db eid =
  let rec loop seen eid ancestors =
    match namespace_parent db eid with
    | Some parent when not (List.mem parent seen) && value db parent "block/name" <> None ->
      (match page_summary decrypt_title db parent with
       | Some page -> loop (parent :: seen) parent (page :: ancestors)
       | None -> ancestors)
    | _ -> ancestors
  in
  loop [eid] eid []

let favorite_page_eid db =
  match
    List.of_seq
      (Ds.Db.datoms db Ds.Aevt ~a:"block/name" ~v:(Ds.String "$$$favorites") ())
  with
  | datom :: _ -> Some datom.Ds.e
  | [] -> None

let recycle_page_eid db =
  match
    List.of_seq
      (Ds.Db.datoms db Ds.Aevt ~a:"block/name" ~v:(Ds.String "recycle") ())
  with
  | datom :: _ -> Some datom.Ds.e
  | [] -> None

let last_order db attr eid =
  let orders =
    List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt attr eid)
    |> List.filter_map (fun (datom : Ds.datom) ->
      string_value (value db datom.e "block/order"))
  in
  match orders with
  | first :: rest ->
    Some (List.fold_left (fun latest order -> if compare latest order >= 0 then latest else order) first rest)
  | [] -> None

let last_recycle_order db =
  match recycle_page_eid db with
  | Some eid -> last_order db "block/parent" eid
  | None -> None

let last_favorite_order db =
  match favorite_page_eid db with
  | Some eid -> last_order db "block/page" eid
  | None -> None

let favorite_block_eid db page_uuid =
  match (favorite_page_eid db, Ds.entid db "block/uuid" (Ds.Uuid page_uuid)) with
  | Some favorites_eid, Some page_eid ->
    List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt "block/page" favorites_eid)
    |> List.find_map (fun (datom : Ds.datom) ->
      if
        Ds_value.optional_ref_eid db "block/link"
          (value db datom.e "block/link")
        = Some page_eid
      then Some datom.e
      else None)
  | _ -> None

let favorite_block_uuid db page_uuid =
  match favorite_block_eid db page_uuid with
  | Some eid -> uuid_for_eid db eid
  | None -> None

let page_is_favorite db page_uuid =
  Option.is_some (favorite_block_eid db page_uuid)

let built_in_class db eid =
  match value db eid "db/ident" with
  | Some (Ds.Keyword ident) -> S.starts_with ~prefix:"logseq.class/" ident
  | _ -> false

let recent_page_limit = 15

let sidebar_pages decrypt_title db =
  let favorites =
    match favorite_page_eid db with
    | Some eid ->
      List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt "block/page" eid)
      |> List.filter_map (fun (datom : Ds.datom) ->
        match
          Ds_value.optional_ref_eid db "block/link"
            (value db datom.e "block/link")
        with
        | Some page_eid ->
          let summary = match string_value (value db page_eid "block/name") with
            | Some _ -> page_summary decrypt_title db page_eid
            | None when page_is_hidden db page_eid -> None
            | None ->
              Option.bind (entity_summary decrypt_title db page_eid) (fun node ->
                if S.trim node.Model.title = "" then None else Some node) in
          (match summary with
           | Some page ->
             Some
               ( Option.value ~default:""
                   (string_value (value db datom.e "block/order"))
               , page )
           | None -> None)
        | None -> None)
      |> List.sort (fun (left, _) (right, _) -> compare left right)
      |> List.map snd
    | None -> []
  in
  let favorite_uuids =
    List.fold_left (fun set (page : Model.entity_summary) -> page.uuid :: set) [] favorites
  in
  (* Set-scans instead of per-entity queries: collect the named eids
     once, then collect the sparse page metadata. Read updated-at directly
     for named entities because ordinary blocks also carry that attribute. *)
  let named =
    List.of_seq (Ds.Db.datoms db Ds.Aevt ~a:"block/name" ())
    |> List.filter_map (fun (datom : Ds.datom) ->
      match datom.v with
      | Ds.String name when not (S.starts_with ~prefix:"$$$" name) ->
        Some datom.e
      | _ -> None)
  in
  let named_set = Hashtbl.create (List.length named) in
  List.iter (fun eid -> Hashtbl.replace named_set eid ()) named;
  let for_named attr f =
    let table = Hashtbl.create 64 in
    Seq.iter
      (fun (datom : Ds.datom) ->
        if Hashtbl.mem named_set datom.e then f table datom)
      (Ds.Db.datoms db Ds.Aevt ~a:attr ());
    table
  in
  let mark attr pred =
    for_named attr (fun table (datom : Ds.datom) ->
      if pred datom.v then Hashtbl.replace table datom.e ())
  in
  let class_eids =
    mark "db/ident" (fun v ->
      match v with
      | Ds.Keyword ident -> S.starts_with ~prefix:"logseq.class/" ident
      | _ -> false)
  in
  let builtin_eids =
    mark "logseq.property/built-in?" (fun v -> v = Ds.Bool true)
  in
  let ints attr =
    for_named attr (fun table (datom : Ds.datom) ->
      match int_value (Some datom.v) with
      | Some value -> Hashtbl.replace table datom.e value
      | None -> ())
  in
  let day_map = ints "block/journal-day" in
  let candidates =
    List.filter_map
      (fun eid ->
        if Hashtbl.mem class_eids eid || Hashtbl.mem builtin_eids eid then None
        else
          Some
            ( Option.value ~default:0 (int_value (value db eid "block/updated-at"))
            , Option.value ~default:0 (Hashtbl.find_opt day_map eid)
            , eid ))
      named
  in
  let ranked =
    List.sort
      (fun (left_updated, left_day, left_eid) (right_updated, right_day, right_eid) ->
        let updated = compare right_updated left_updated in
        let day = compare right_day left_day in
        if updated <> 0 then updated
        else if day <> 0 then day
        else compare right_eid left_eid)
      candidates
  in

  (* Resolve and decrypt only enough ranked pages to fill the window:
     stay lazy like the original seq pipeline. *)
  let seq_distinct xs =
    let seen = Hashtbl.create 16 in
    let rec loop xs () =
      match xs () with
      | Seq.Nil -> Seq.Nil
      | Seq.Cons (x, rest) ->
        if Hashtbl.mem seen x then loop rest ()
        else (
          Hashtbl.replace seen x ();
          Seq.Cons (x, loop rest))
    in
    loop xs
  in
  let recent_seq =
    List.to_seq ranked
    |> Seq.map (fun (_, _, eid) -> eid)
    |> seq_distinct
    |> Seq.filter_map (fun eid ->
      match page_summary decrypt_title db eid with
      | Some page ->
        if List.mem page.Model.uuid favorite_uuids then None else Some page
      | None -> None)
  in
  let rec take n xs () =
    if n <= 0 then Seq.Nil
    else
      match xs () with
      | Seq.Nil -> Seq.Nil
      | Seq.Cons (x, rest) -> Seq.Cons (x, take (n - 1) rest)
  in
  { favorites; recent_pages = List.of_seq (take recent_page_limit recent_seq) }

let page_block decrypt_title db eid =
  match page_summary decrypt_title db eid with
  | Some page ->
    let created_at =
      Option.value ~default:0 (int_value (value db eid "block/created-at"))
    in
    Some
      {
        Model.uuid = page.uuid;
        title = page.title;
        page_id = page.uuid;
        parent_id = None;
        order = None;
        created_at;
        updated_at =
          Option.value ~default:created_at
            (int_value (value db eid "block/updated-at"));
        sync_status = "synced";
        tags = visible_tag_summaries decrypt_title db eid;
        references = [];
        breadcrumbs = [];
        priority = None;
        status = None;
        display_type = display_type_for_eid db eid;
        is_asset = false;
        asset_type = None;
        asset_size = None;
        asset_checksum = None;
        local_path = None;
        journal =
          (match int_value (value db eid "block/journal-day") with
           | Some day -> Some (page.title, day)
           | None -> None);
      }
  | None -> None

let tag_available_for_completion db eid =
  match value db eid "db/ident" with
  | Some (Ds.Keyword ident) ->
    not
      (List.mem ident
         [
           "logseq.class/Root";
           "logseq.class/Page";
           "logseq.class/Property";
           "logseq.class/Tag";
           "logseq.class/Asset";
           "logseq.class/Journal";
           "logseq.class/Whiteboard";
           "logseq.class/Pdf-annotation";
           "logseq.class/Comment";
           "logseq.class/Comments";
         ])
  | _ -> true

let search_page_tags decrypt_title db eid =
  if entity_is_instance_of db eid "logseq.class/Tag" then []
  else
    tag_summaries decrypt_title db eid (fun tag ->
      tag_available_for_completion db tag
      && value db tag "logseq.property.class/hide-from-node" <> Some (Ds.Bool true)
      && not (page_is_hidden db tag))

let tag_last_used db eid =
  List.fold_left
    (fun latest (datom : Ds.datom) -> max latest datom.tx)
    0
    (List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt "block/tags" eid))

let tag_pages decrypt_title db =
  match Ds.entid db "db/ident" (Ds.Keyword "logseq.class/Tag") with
  | Some eid ->
    List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt "block/tags" eid)
    |> List.filter_map (fun (datom : Ds.datom) ->
      if tag_available_for_completion db datom.e then
        match page_summary decrypt_title db datom.e with
        | Some page -> Some (tag_last_used db datom.e, page)
        | None -> None
      else None)
    |> List.sort
         (fun (left_used, (left : Model.entity_summary))
              (right_used, (right : Model.entity_summary)) ->
           let used = compare right_used left_used in
           let title = compare left.title right.title in
           if used <> 0 then used
           else if title <> 0 then title
           else compare left.uuid right.uuid)
    |> List.map snd
  | None -> []

let node_is_tag db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | Some eid -> entity_is_instance_of db eid "logseq.class/Tag"
  | None -> false

let node_is_property db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | Some eid -> entity_is_instance_of db eid "logseq.class/Property"
  | None -> false

let named_entities db name =
  let index = if Ds.Schema.schema_attr_is_avet_accessible db.Ds.schema "block/name"
    then Ds.Avet else Ds.Aevt in
  Ds.Db.datoms db index ~a:"block/name" ~v:(Ds.String name) ()
  |> Seq.filter_map (fun (d : Ds.datom) -> if page_is_hidden db d.e then None else Some d.e)
  |> List.of_seq

(* A lone tag remains linkable, but it must not obscure a unique page of
   the same name. Keep genuinely ambiguous matches ambiguous. *)
let prefer_page db = function
  | _ :: _ :: _ as matches ->
    (match List.filter (fun eid -> not (has_tag db eid "logseq.class/Tag")) matches with
     | [page] -> [page]
     | _ -> matches)
  | matches -> matches

let namespace_entities db parent name =
  named_entities db name
  |> List.filter (fun eid -> namespace_parent db eid = parent)

let namespace_matches db parent name =
  prefer_page db (namespace_entities db parent name)

(* Only prefer a page over a tag among branches containing the whole path.
   A child that already exists under the tag must keep its identity. *)
let rec resolve_path db parent = function
  | [] -> Option.bind parent (uuid_for_eid db)
  | part :: rest ->
    let paths = namespace_entities db parent (S.trim part)
      |> List.filter_map (fun eid ->
        Option.map (fun uuid -> eid, uuid) (resolve_path db (Some eid) rest)) in
    match prefer_page db (List.map fst paths) with
    | [eid] -> List.assoc_opt eid paths
    | _ -> None

(* Old mobile tags kept uppercase non-ASCII letters in block/name. Only
   consult the tag index on a miss for a name that can differ this way. *)
let legacy_named_tags db key =
  if not (String.exists (fun c -> Char.code c >= 128) key
          && List.exists (fun cp -> cp >= 128 && Uucp.Case.is_cased (Uchar.of_int cp))
               (Unicode_text.decode_utf8 key)) then []
  else match Ds.entid db "db/ident" (Ds.Keyword "logseq.class/Tag") with
    | None -> []
    | Some tag ->
      Ds_value.datoms_by_ref db Ds.Aevt "block/tags" tag
      |> Seq.filter_map (fun (d : Ds.datom) ->
        match string_value (value db d.e "block/name") with
        | Some name when Unicode_text.node_name name = key && not (page_is_hidden db d.e) -> Some d.e
        | _ -> None)
      |> List.of_seq

let unique_named_uuid ?(pending_tag = false) require_tag db name =
  let key = Unicode_text.node_name (S.trim name) in
  if key = "" then None
  else if not require_tag && String.contains key '/' then
    resolve_path db None (String.split_on_char '/' key)
  else (
    let matches = named_entities db key in
    let matches =
      if require_tag then
        let tags = List.filter (fun eid -> entity_is_instance_of db eid "logseq.class/Tag") matches in
        List.filter (tag_available_for_completion db) (if tags = [] then legacy_named_tags db key else tags)
      else if matches = [] then legacy_named_tags db key
      else
        (* Prefer an unqualified page when a namespace also has this leaf name. *)
        let roots = List.filter (fun eid -> namespace_parent db eid = None) matches in
        (if roots = [] then matches else roots) in
    match matches with
    | [ eid ] -> uuid_for_eid db eid
    (* Like master's get-first-page-by-name, a page/tag collision uses
       the oldest entity unless the editor already has a bound reference. *)
    | first :: rest when not require_tag
        && (pending_tag || List.exists (fun eid -> has_tag db eid "logseq.class/Tag") matches) ->
      uuid_for_eid db (List.fold_left min first rest)
    | _ -> None)

let known_title summaries name =
  let key = Unicode_text.node_name (S.trim name) in
  if key = "" then None
  else (
    let matches =
      List.filter
        (fun (summary : Model.entity_summary) ->
          Unicode_text.node_name summary.title = key)
        summaries
    in
    match matches with
    | [ summary ] -> Some summary.Model.uuid
    | _ -> None)

module Tag_names = Map.Make (String)

let normalize_title_text create_tag db uuid title =
  let refs, tags =
    match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
    | Some eid ->
      ( entity_summaries (fun value -> Ok value) db eid "block/refs"
      , entity_summaries (fun value -> Ok value) db eid "block/tags" )
    | None -> ([], [])
  in
  let live = function
    | Some uuid as found when Option.exists (fun eid -> not (recycled db eid))
        (Ds.entid db "block/uuid" (Ds.Uuid uuid)) -> found
    | _ -> None in
  let resolve_tag name =
    match live (known_title tags name) with
    | Some uuid -> Some uuid
    | None ->
      (match unique_named_uuid true db name with
       | Some uuid -> Some uuid
       | None -> create_tag name) in
  let adjacent = Ref_text.adjacent_tag_names title
    |> List.fold_left (fun names name ->
      match resolve_tag name with
      | None -> names
      | Some id -> Tag_names.add (Unicode_text.node_name name) id names) Tag_names.empty in
  Ref_text.to_ids
    (fun name ->
      match live (known_title refs name) with
      | Some uuid -> Some uuid
      | None ->
        (match Tag_names.find_opt (Unicode_text.node_name name) adjacent with
         | Some uuid -> Some uuid
         | None -> unique_named_uuid false db name))
    resolve_tag title

type created_tags =
  { entries : (string * string) list ref
  }

let normalize_titles_creating_tags db fresh_uuid uuid titles =
  let created = { entries = ref [] } in
  let create_tag name =
    let name = S.trim name in
    let key = Unicode_text.node_name name in
    if key = "" then None
    else
      match
        List.find_map
          (fun (uuid, existing) ->
            if Unicode_text.node_name existing = key then Some uuid else None)
          !(created.entries)
      with
      | Some uuid -> Some uuid
      | None ->
        let uuid = fresh_uuid () in
        created.entries := (uuid, name) :: !(created.entries);
        Some uuid
  in
  let titles = List.map (normalize_title_text create_tag db uuid) titles in
  (titles, List.rev !(created.entries))

let compare_blocks left right =
  match (left.Model.order, right.Model.order) with
  | Some left_order, Some right_order -> compare left_order right_order
  | Some _, None -> -1
  | None, Some _ -> 1
  | None, None -> compare left.Model.created_at right.Model.created_at

let journal_day (block : Model.block) =
  match block.journal with Some (_, day) -> day | None -> 0

let compare_journal_blocks left right =
  let order = compare (journal_day right) (journal_day left) in
  if order = 0 then compare_blocks left right else order

let outline_metadata_chain db =
  let cached = Hashtbl.create 64 in
  let discussion_classes =
    List.filter_map (fun ident -> Ds.entid db "db/ident" (Ds.Keyword ident))
      ["logseq.class/Comments"; "logseq.class/Comment"] in
  fun root ->
    let seen = Hashtbl.create 8 in
    let finish trail result =
      List.iter (fun eid -> Hashtbl.replace cached eid result) trail;
      result in
    let rec loop trail eid =
      match Hashtbl.find_opt cached eid with
      | Some result -> finish trail result
      | None when Hashtbl.mem seen eid -> finish trail false
      | None ->
        Hashtbl.add seen eid ();
        let trail = eid :: trail in
        if value db eid "logseq.property/created-from-property" <> None
           || value db eid "block/closed-value-property" <> None
           || List.exists (has_ref db eid "block/tags") discussion_classes then finish trail true
        else match Ds_value.optional_ref_eid db "block/parent" (value db eid "block/parent") with
          | Some parent -> loop trail parent
          | None -> finish trail false in
    loop [] root

let related_candidate_is_visible db =
  let is_metadata = outline_metadata_chain db in
  fun eid ->
    (not (page_is_hidden db eid))
    && not (is_metadata eid)
    && value db eid "logseq.property/view-for" = None

let read_blocks_referencing ?(with_breadcrumbs = true) ?page_info decrypt_title db attr
    target_uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid target_uuid) with
  | Some eid ->
    let is_visible = related_candidate_is_visible db in
    List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt attr eid)
    |> List.filter_map (fun (datom : Ds.datom) ->
      if is_visible datom.e then
        read_block ~with_breadcrumbs ?page_info decrypt_title db datom.e
      else None)
    |> List.sort compare_blocks
  | None -> []

let blocks_referencing ?with_breadcrumbs decrypt_title db attr uuid =
  read_blocks_referencing ?with_breadcrumbs decrypt_title db attr uuid

type page_window_row =
  { block : Model.block
  ; depth : int
  ; has_children : bool
  ; is_collapsed : bool
  }

type page_window =
  { rows : page_window_row list
  ; next_offset : int option
  }

module Page_uuid_set = Set.Make (String)

type page_metadata_row =
  { entity_id : int
  ; row_depth : int
  ; row_has_children : bool
  ; row_is_collapsed : bool
  ; has_following : bool
  }

type page_tree =
  { tree_db : Ds.db
  ; page_uuid : string
  ; page_eid : int option
  ; child_orders : (int, int list) Hashtbl.t
  ; visible_entities : (int, bool) Hashtbl.t
  ; child_presence : (int, bool) Hashtbl.t
  }

type page_reader =
  { tree : page_tree
  ; reader_collapsed : string list
  ; metadata_rows : page_metadata_row Seq.t
  }

let page_entity_visible tree eid =
  match Hashtbl.find_opt tree.visible_entities eid with
  | Some visible -> visible
  | None ->
    let db = tree.tree_db in
    let visible =
      Ds_value.optional_ref_eid db "block/page" (value db eid "block/page") = tree.page_eid
      && value db eid "block/name" = None
      && not (is_comments_area db eid || is_comment db eid)
      && value db eid "logseq.property/hide?" <> Some (Ds.Bool true)
      && value db eid "logseq.property/deleted-at" = None
      && value db eid "logseq.property/view-for" = None
      && value db eid "logseq.property/created-from-property" = None
      && value db eid "block/closed-value-property" = None in
    Hashtbl.replace tree.visible_entities eid visible;
    visible

let page_child_ids tree parent =
  Ds_value.datoms_by_ref tree.tree_db Ds.Aevt "block/parent" parent
  |> Seq.map (fun (datom : Ds.datom) -> datom.e)

let page_has_children tree parent =
  match Hashtbl.find_opt tree.child_presence parent with
  | Some present -> present
  | None ->
    let present = Seq.exists (page_entity_visible tree) (page_child_ids tree parent) in
    Hashtbl.replace tree.child_presence parent present;
    present

let ordered_block_ids db ids =
  let children = List.map (fun eid ->
    (eid, string_value (value db eid "block/order"),
     lazy (Option.value ~default:0 (int_value (value db eid "block/created-at"))),
     lazy (Option.value ~default:"" (uuid_for_eid db eid)))) ids in
  let compare_child (_, left, left_time, left_uuid) (_, right, right_time, right_uuid) =
    match left, right with
    | Some a, Some b when a <> b -> String.compare a b
    | Some _, None -> -1
    | None, Some _ -> 1
    | _ ->
      let order = Int.compare (Lazy.force left_time) (Lazy.force right_time) in
      if order <> 0 then order
      else String.compare (Lazy.force left_uuid) (Lazy.force right_uuid) in
  List.sort compare_child children |> List.map (fun (eid, _, _, _) -> eid)

let ordered_page_children tree parent =
  match Hashtbl.find_opt tree.child_orders parent with
  | Some ids -> ids
  | None ->
    let ids = ordered_block_ids tree.tree_db (List.of_seq (page_child_ids tree parent)) in
    Hashtbl.replace tree.child_orders parent ids;
    ids

type page_walk_frame =
  | Visit_children of int * int
  | Visit_siblings of int list * int

let page_reader_for_tree tree collapsed =
  let collapsed = List.sort_uniq String.compare collapsed in
  let collapsed_set = Page_uuid_set.of_list collapsed in
  let visited = Hashtbl.create 64 in
  let rec walk frames () =
    match frames with
    | [] -> Seq.Nil
    | Visit_children (parent, depth) :: rest ->
      walk (Visit_siblings (ordered_page_children tree parent, depth) :: rest) ()
    | Visit_siblings ([], _) :: rest -> walk rest ()
    | Visit_siblings (eid :: siblings, depth) :: rest ->
      let rest = if siblings = [] then rest else Visit_siblings (siblings, depth) :: rest in
      if Hashtbl.mem visited eid || not (page_entity_visible tree eid) then walk rest ()
      else begin
        Hashtbl.add visited eid ();
        let has_children = page_has_children tree eid in
        let is_collapsed =
          not (Page_uuid_set.is_empty collapsed_set)
          && (match uuid_for_eid tree.tree_db eid with
              | Some uuid -> Page_uuid_set.mem uuid collapsed_set
              | None -> false) in
        let enters_children = has_children && not is_collapsed in
        let next = if enters_children then Visit_children (eid, depth + 1) :: rest else rest in
        Seq.Cons (
          { entity_id = eid; row_depth = depth; row_has_children = has_children;
            row_is_collapsed = is_collapsed; has_following = enters_children || rest <> [] },
          walk next)
      end
  in
  let rows () =
    match tree.page_eid with
    | Some eid when not (page_is_hidden tree.tree_db eid) -> walk [Visit_children (eid, 0)] ()
    | _ -> Seq.Nil in
  { tree; reader_collapsed = collapsed; metadata_rows = Seq.memoize rows }

let page_reader ?(collapsed = []) db uuid =
  let tree = { tree_db = db; page_uuid = uuid;
    page_eid = Ds.entid db "block/uuid" (Ds.Uuid uuid);
    child_orders = Hashtbl.create 32; visible_entities = Hashtbl.create 64;
    child_presence = Hashtbl.create 64 } in
  page_reader_for_tree tree collapsed

let page_reader_with_collapsed reader collapsed =
  let collapsed = List.sort_uniq String.compare collapsed in
  if collapsed = reader.reader_collapsed then reader
  else page_reader_for_tree reader.tree collapsed

let window_block_fields =
  ["block/uuid"; "block/title"; "block/name"; "block/page"; "block/parent";
   "block/order"; "block/created-at"; "block/updated-at";
   "logseq.property.asset/type"; "logseq.property.asset/size";
   "logseq.property.asset/checksum"; "logseq.property.node/display-type"]

let read_page_window ?(offset = 0) ?(limit = 32) decrypt_title reader =
  if offset < 0 || limit < 0 || limit > 32 then
    invalid_arg "page window requires a nonnegative offset and a limit between 0 and 32";
  if limit = 0 then { rows = []; next_offset = None }
  else
    let tree = reader.tree in
    let db = tree.tree_db in
    let page_info = lazy (
      let journal = match tree.page_eid with
        | Some eid ->
          (match int_value (value db eid "block/journal-day") with
           | Some day -> Option.map (fun title -> title, day)
               (entity_title decrypt_title db eid)
           | None -> None)
        | None -> None in
      tree.page_uuid, journal) in
    let rec skip count rows =
      if count = 0 then rows
      else match rows () with Seq.Nil -> Seq.empty | Seq.Cons (_, rest) -> skip (count - 1) rest in
    let rec collect index count result rows =
      match rows () with
      | Seq.Nil -> { rows = List.rev result; next_offset = None }
      | Seq.Cons (metadata, rest) ->
        (match read_block ~with_breadcrumbs:false ~page_info ~fields:window_block_fields
          decrypt_title db metadata.entity_id with
         | None -> collect (index + 1) count result rest
         | Some block ->
           let row = { block; depth = metadata.row_depth;
             has_children = metadata.row_has_children; is_collapsed = metadata.row_is_collapsed } in
           let result = row :: result in
           if count = 1 then
             { rows = List.rev result;
               next_offset = if metadata.has_following then Some (index + 1) else None }
           else collect (index + 1) (count - 1) result rest)
    in
    collect offset limit [] (skip offset reader.metadata_rows)

(* Match master direct-child membership: property values and choices are
   metadata, not outline children. Traverse parent membership rather than
   treating every entity with the same block/page as rendered content. *)
let blocks_for_page decrypt_title db uuid =
  let reader = page_reader db uuid in
  let page_info = lazy (
    let journal = match reader.tree.page_eid with
      | Some eid ->
        (match int_value (value db eid "block/journal-day") with
         | Some day -> Option.map (fun title -> title, day)
             (entity_title decrypt_title db eid)
         | None -> None)
      | None -> None in
    uuid, journal) in
  reader.metadata_rows
  |> Seq.filter_map (fun row ->
       read_block ~with_breadcrumbs:false ~page_info decrypt_title db row.entity_id)
  |> List.of_seq

let children_for_block decrypt_title db (parent : Model.block) =
  match Ds.entid db "block/uuid" (Ds.Uuid parent.uuid) with
  | None -> []
  | Some eid ->
    let reader = page_reader db parent.page_id in
    let page_info = lazy (parent.page_id, parent.journal) in
    ordered_page_children reader.tree eid
    |> List.filter_map (fun child ->
      if page_entity_visible reader.tree child then
        read_block ~with_breadcrumbs:false ~page_info decrypt_title db child
      else None)

let references_for_node decrypt_title db uuid =
  (* Match master's unfiltered linked-reference membership, including aliases,
     page-level mentions and the exclusion of a class's own instances. *)
  let roots = match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
    | None -> []
    | Some target ->
      let ids = Hashtbl.create 8 in
      List.iter (fun id -> Hashtbl.replace ids id ()) (target :: ref_eids db target "block/alias");
      Seq.iter (fun (datom : Ds.datom) -> Hashtbl.replace ids datom.e ())
        (Ds_value.datoms_by_ref db Ds.Aevt "block/alias" target);
      let classes = Hashtbl.create 8 in
      if entity_is_instance_of db target "logseq.class/Tag" then
        List.iter (fun id -> Hashtbl.replace classes id ()) (class_descendants db target);
      let visible = related_candidate_is_visible db and found = Hashtbl.create 32 in
      Hashtbl.iter (fun id () -> Seq.iter (fun (datom : Ds.datom) ->
        let page = Ds_value.optional_ref_eid db "block/page" (value db datom.e "block/page") in
        if not (Hashtbl.mem found datom.e) && visible datom.e
           && not (Option.fold ~none:false ~some:(Hashtbl.mem ids) page)
           && not (Option.fold ~none:false ~some:(page_is_hidden db) page)
           && not (List.exists (Hashtbl.mem classes) (ref_eids db datom.e "block/tags")) then
          Hashtbl.add found datom.e ())
        (Ds_value.datoms_by_ref db Ds.Aevt "block/refs" id)) ids;
      Hashtbl.to_seq_keys found |> Seq.filter_map (fun eid ->
        match read_block decrypt_title db eid with
        | Some _ as block -> block
        | None -> page_block decrypt_title db eid)
      |> List.of_seq |> List.sort compare_blocks in
  let seen = Hashtbl.create 64 in
  let rec walk result = function
    | [] -> List.rev result
    | [] :: rest -> walk result rest
    | (block :: siblings) :: rest ->
      if Hashtbl.mem seen block.Model.uuid then walk result (siblings :: rest)
      else begin
        Hashtbl.add seen block.uuid ();
        let children = children_for_block decrypt_title db block in
        walk (block :: result) (children :: siblings :: rest)
      end in
  walk [] [roots]

let node_destination decrypt_title db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | Some eid ->
    if page_is_hidden db eid then None
    else (
      let is_page =
        Option.is_some (page_summary decrypt_title db eid)
      in
      let page_eid =
        if is_page then Some eid
        else
          Ds_value.optional_ref_eid db "block/page"
            (value db eid "block/page")
      in
      match page_eid with
      | Some page_eid ->
        (match page_summary decrypt_title db page_eid with
         | Some page -> Some (page, not is_page)
         | None -> None)
      | None -> None)
  | None -> None

let objects_for_tag decrypt_title db uuid =
  match Ds.entid db "block/uuid" (Ds.Uuid uuid) with
  | Some eid ->
    let is_visible = related_candidate_is_visible db in
    let ids =
      class_descendants db eid
      |> List.sort_uniq compare
      |> List.concat_map (fun eid ->
        List.of_seq (Ds_value.datoms_by_ref db Ds.Aevt "block/tags" eid)
        |> List.map (fun (datom : Ds.datom) -> datom.e))
      |> List.sort_uniq compare
    in
    ids
    |> List.filter_map (fun eid ->
      if is_visible eid then
        match block decrypt_title db eid with
        | Some block -> Some block
        | None -> page_block decrypt_title db eid
      else None)
    |> List.sort compare_journal_blocks
  | None -> []

let today () =
  Model.journal_day_for_ms (int_of_float (Unix.gettimeofday () *. 1000.))

let recent_journal_pages ?(through_day = today ()) limit db =
  List.of_seq (Ds.Db.datoms db Ds.Aevt ~a:"block/journal-day" ())
  |> List.filter_map (fun (datom : Ds.datom) ->
    match datom.v with
    | Ds.Int64 day when day <= Int64.of_int through_day -> Some (day, datom.e)
    | _ -> None)
  |> List.sort (fun (left, _) (right, _) -> compare right left)
  |> fun sorted ->
  let rec collect n acc entries =
    match (n, entries) with
    | 0, _ | _, [] -> List.rev acc
    | n, (day, eid) :: rest ->
      if page_is_hidden db eid then collect n acc rest
      else collect (n - 1) ((day, eid) :: acc) rest
  in
  collect limit [] sorted

let recent_journal_page_ids ?through_day limit db =
  List.map snd (recent_journal_pages ?through_day limit db)

let journal_page_count db =
  List.fold_left
    (fun count (datom : Ds.datom) ->
      if page_is_hidden db datom.e then count else count + 1)
    0
    (List.of_seq (Ds.Db.datoms db Ds.Aevt ~a:"block/journal-day" ()))

let journal_page_uuid db day =
  List.of_seq (Ds.Db.datoms db Ds.Aevt ~a:"block/journal-day" ())
  |> List.find_map (fun (datom : Ds.datom) ->
    match datom.v with
    | Ds.Int64 candidate ->
      if Int64.equal candidate (Int64.of_int day) && not (page_is_hidden db datom.e) then
        uuid_for_eid db datom.e
      else None
    | _ -> None)

let journal_page_block_ids db is_visible page_eid =
  let ids = Ds_value.datoms_by_ref db Ds.Aevt "block/page" page_eid
    |> Seq.filter_map (fun (datom : Ds.datom) ->
      let eid = datom.e in
      if is_visible eid && value db eid "block/name" = None && uuid_for_eid db eid <> None
         && (string_value (value db eid "block/title") <> None
             || Option.fold ~none:false ~some:Journal.valid_day
                  (int_value (value db eid "block/journal-day"))) then Some eid
      else None)
    |> List.of_seq in
  let members = Hashtbl.create (List.length ids) in
  List.iter (fun eid -> Hashtbl.add members eid ()) ids;
  let siblings = Hashtbl.create 16 in
  List.iter (fun eid ->
    let parent = match Ds_value.optional_ref_eid db "block/parent" (value db eid "block/parent") with
      | Some parent when Hashtbl.mem members parent -> parent
      | _ -> page_eid in
    let children = Option.value ~default:[] (Hashtbl.find_opt siblings parent) in
    Hashtbl.replace siblings parent (eid :: children)) ids;
  let children parent = match Hashtbl.find_opt siblings parent with
    | None -> []
    | Some ids -> ordered_block_ids db ids in
  let visited = Hashtbl.create 32 in
  let rec walk pending fallback () =
    match pending with
    | [] ->
      (* Keep the same page membership for legacy data with cyclic parents. *)
      (match fallback with [] -> Seq.Nil | eid :: rest -> walk [[eid]] rest ())
    | [] :: rest -> walk rest fallback ()
    | (eid :: siblings) :: rest ->
      let pending = if siblings = [] then rest else siblings :: rest in
      if Hashtbl.mem visited eid then walk pending fallback ()
      else begin
        Hashtbl.add visited eid ();
        Seq.Cons (eid, fun () -> walk (children eid :: pending) fallback ())
      end in
  walk [children page_eid] ids

let blocks ?block_limit ?through_day decrypt_title journal_limit db =
  let is_visible = related_candidate_is_visible db in
  let rows = recent_journal_pages ?through_day journal_limit db
    |> List.to_seq
    |> Seq.flat_map (fun (_, page_eid) -> journal_page_block_ids db is_visible page_eid)
    |> Seq.filter_map (block ~with_breadcrumbs:false decrypt_title db) in
  (* Order keys only compare siblings. Limit the preorder so loading more rows
     can extend the window without introducing an ancestor above visible rows. *)
  List.of_seq (match block_limit with Some limit -> Seq.take limit rows | None -> rows)
