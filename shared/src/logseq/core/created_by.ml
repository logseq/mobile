module Ds = Datascript
module Ops = Pending_ops

type identity = { uuid : string; username : string; email : string; full_name : string; avatar : string }

type graph_profile = { display_name : string; hide_photo : bool }

let empty_graph_profile = { display_name = ""; hide_photo = false }

let profile_key actor_uuid = "logseq.kv/graph-profile." ^ actor_uuid

let property = "logseq.property/created-by-ref"

let decode_payload text =
  let buffer = Buffer.create (String.length text * 3 / 4) in
  let bits = ref 0 and count = ref 0 in
  String.iter (fun character ->
    let value = match character with
      | 'A'..'Z' -> Char.code character - Char.code 'A'
      | 'a'..'z' -> Char.code character - Char.code 'a' + 26
      | '0'..'9' -> Char.code character - Char.code '0' + 52
      | '-' -> 62 | '_' -> 63 | '=' -> -1
      | _ -> invalid_arg "invalid JWT payload encoding" in
    if value >= 0 then begin
      bits := (!bits lsl 6) lor value;
      count := !count + 6;
      if !count >= 8 then begin
        count := !count - 8;
        Buffer.add_char buffer (Char.chr ((!bits lsr !count) land 255));
        bits := !bits land ((1 lsl !count) - 1)
      end
    end) text;
  Buffer.contents buffer

let of_token token =
  (* Authentication validates the token; this only reads the local actor claims. *)
  try
    match String.split_on_char '.' token with
    | [_; payload; _] ->
      let json = Yojson.Basic.from_string (decode_payload payload) in
      let string name = match Yojson.Basic.Util.member name json with
        | `String value -> value | _ -> "" in
      let uuid = String.lowercase_ascii (string "sub") in
      let valid = Ref_text.is_uuid uuid in
      if valid then Some { uuid; username = string "cognito:username"; email = string "email";
        full_name = String.trim (string "name"); avatar = string "picture" }
      else None
    | _ -> None
  with Yojson.Json_error _ | Yojson.Basic.Util.Type_error _ | Invalid_argument _ -> None

let value db eid attr =
  Option.bind (Ds.entity db (Ds.Entity_id eid)) (fun entity ->
    match Ds.Entity.entity_attr_raw entity attr with
    | Some (Ds.One_value value) -> Some value | _ -> None)

let set_graph_profile actor_uuid profile =
  let value = Ops.Map_value [
    "displayName", Ops.String_value profile.display_name;
    "hidePhoto", Ops.Bool_value profile.hide_photo] in
  Ops.Set_key_value {key = profile_key actor_uuid; value = Some value; expected = None}

let graph_profile db actor_uuid =
  let eid = Ds.entid db "db/ident" (Ds.Keyword (profile_key actor_uuid)) in
  match Option.bind eid (fun id -> value db id "kv/value") with
  | Some (Ds.Map fields) ->
    let display_name = match List.assoc_opt (Ds.Keyword "displayName") fields with
      | Some (Ds.String name) -> String.trim name | _ -> "" in
    { display_name; hide_photo = List.assoc_opt (Ds.Keyword "hidePhoto") fields = Some (Ds.Bool true) }
  | _ -> empty_graph_profile

let touches_profile db key (datom : Ds.datom) =
  match datom.a, datom.v with
  | "db/ident", Ds.Keyword ident -> ident = key
  | "kv/value", _ -> value db datom.e "db/ident" = Some (Ds.Keyword key)
  | _ -> false

let additions identity (report : Ds.tx_report) =
  let targets = Hashtbl.create 8 in
  let actor_eid = Ds.entid report.db_after "block/uuid" (Ds.Uuid identity.uuid) in
  let key = profile_key identity.uuid in
  let authored_reaction = ref false in
  let profile_changed = ref false in
  List.iter (fun (datom : Ds.datom) ->
    if touches_profile report.db_after key datom then profile_changed := true;
    if datom.added then begin
      let newly_created = datom.a = "block/uuid" && value report.db_before datom.e "block/uuid" = None in
      if newly_created && value report.db_after datom.e "logseq.property.reaction/target" <> None
         && Option.exists (Graph_read.has_ref report.db_after datom.e property) actor_eid then
        authored_reaction := true;
      let first_text = datom.a = "block/title" && (match datom.v with
        | Ds.String title when not (String_kit.is_blank title) ->
          (match value report.db_before datom.e "block/title" with
           | None -> true | Some (Ds.String old) -> String_kit.is_blank old | _ -> false)
        | _ -> false) in
      if (newly_created && value report.db_after datom.e property = None) || first_text then
        Hashtbl.replace targets datom.e ()
    end) report.tx_data;
  let has_authorship = Hashtbl.length targets <> 0 || !authored_reaction in
  if not has_authorship && (not !profile_changed || actor_eid = None) then [] else
  let profile = graph_profile report.db_after identity.uuid in
  let account_name = if identity.full_name = "" then String.trim identity.username else identity.full_name in
  let display_name = if profile.display_name = "" then account_name else profile.display_name in
  let avatar = if profile.hide_photo then "" else identity.avatar in
  let actor, create = match actor_eid with
    | Some eid ->
      let actor = Ds.Entity_id eid in
      let changed attr contents =
        match value report.db_after eid attr, contents with
        | None, "" -> None
        | Some (Ds.String current), contents when current = contents -> None
        | _, "" -> Some (Ds.Retract (actor, attr, None))
        | _ -> Some (Ds.Add (actor, attr, Ds.String contents)) in
      let name = "logseq.property.user/name" in
      let names = if display_name = "" && not !profile_changed then [] else
        if value report.db_after eid "block/title" = value report.db_after eid name
        then ["block/title"; name] else [name] in
      actor, List.filter_map (fun attr -> changed attr display_name) names
        @ Option.to_list (changed "logseq.property.user/avatar" avatar)
    | None ->
      let actor = Ds.Temp_id "created-by" in
      let now = Int64.of_float (Unix.gettimeofday () *. 1000.) in
      let attributes = ["block/uuid", Ds.One_value (Ds.Uuid identity.uuid);
        "block/name", Ds.One_value (Ds.String identity.username);
        "block/title", Ds.One_value (Ds.String display_name);
        "block/created-at", Ds.One_value (Ds.Int64 now);
        "block/updated-at", Ds.One_value (Ds.Int64 now);
        "logseq.property.user/name", Ds.One_value (Ds.String display_name);
        "logseq.property.user/email", Ds.One_value (Ds.String identity.email)] in
      let attributes = if avatar = "" then attributes
        else ("logseq.property.user/avatar", Ds.One_value (Ds.String avatar)) :: attributes in
      let attributes = match Ds.entid report.db_after "db/ident" (Ds.Keyword "logseq.class/Page") with
        | Some page -> ("block/tags", Ds.Many_values [Ds.Ref page]) :: attributes
        | None -> attributes in
      actor, [Ds.Entity { db_id = Some actor; attrs = attributes }] in
  Hashtbl.fold (fun eid () tx -> Ds.Add (Ds.Entity_id eid, property, Ds.Ref_to actor) :: tx) targets create
