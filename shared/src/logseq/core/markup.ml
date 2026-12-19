module S = String_kit
module Inline = Mldoc.Inline

type markup_node =
  | Markup_text of string
  | Markup_emphasis of string * markup_node list
  | Markup_code of string
  | Markup_code_block of string option * string
  | Markup_quote of markup_node list
  | Markup_table of markup_node list list option * markup_node list list list
  | Markup_math of string * bool
  | Markup_video of string
  | Markup_iframe of string
  | Markup_html of string
  | Markup_image of string * string
  | Markup_youtube_timestamp of int * string
  | Markup_cloze of string
  | Markup_link of string * markup_node list
  | Markup_node_ref of string * string
  | Markup_tag_ref of string * string

let emphasis_string = function
  | "bold" -> "bold"
  | "italic" -> "italic"
  | "underline" -> "underline"
  | "strike-through" -> "strikeThrough"
  | "highlight" -> "highlight"
  | style -> style

let rec debug_string node =
  match node with
  | Markup_text value -> "Text(" ^ Printf.sprintf "%S" value ^ ")"
  | Markup_code value -> "Code(" ^ Printf.sprintf "%S" value ^ ")"
  | Markup_code_block (language, code) ->
    "CodeBlock(" ^ Printf.sprintf "%S" (Option.value ~default:"" language) ^ ","
    ^ Printf.sprintf "%S" code ^ ")"
  | Markup_quote children ->
    "Quote([" ^ String.concat ";" (List.map debug_string children) ^ "])"
  | Markup_table (header, rows) ->
    let row cells = "[" ^ String.concat ";" (List.map (fun nodes ->
      "[" ^ String.concat ";" (List.map debug_string nodes) ^ "]") cells) ^ "]" in
    "Table(" ^ (match header with None -> "None" | Some cells -> row cells)
    ^ ",[" ^ String.concat ";" (List.map row rows) ^ "])"
  | Markup_math (expression, display) ->
    "Math(" ^ string_of_bool display ^ "," ^ Printf.sprintf "%S" expression ^ ")"
  | Markup_video url -> "Video(" ^ Printf.sprintf "%S" url ^ ")"
  | Markup_html html -> "Html(" ^ Printf.sprintf "%S" html ^ ")"
  | Markup_image (url, _) -> "Image(" ^ Printf.sprintf "%S" url ^ ")"
  | Markup_iframe url -> "Iframe(" ^ Printf.sprintf "%S" url ^ ")"
  | Markup_youtube_timestamp (seconds, label) ->
    "YoutubeTimestamp(" ^ string_of_int seconds ^ "," ^ Printf.sprintf "%S" label
    ^ ")"
  | Markup_cloze value -> "Cloze(" ^ Printf.sprintf "%S" value ^ ")"
  | Markup_node_ref (uuid, title) ->
    "Node(" ^ Printf.sprintf "%S" uuid ^ "," ^ Printf.sprintf "%S" title ^ ")"
  | Markup_tag_ref (uuid, title) ->
    "Tag(" ^ Printf.sprintf "%S" uuid ^ "," ^ Printf.sprintf "%S" title ^ ")"
  | Markup_emphasis (_, children) ->
    "Emphasis([" ^ String.concat ";" (List.map debug_string children) ^ "])"
  | Markup_link (url, children) ->
    "Link(" ^ Printf.sprintf "%S" url ^ ",["
    ^ String.concat ";" (List.map debug_string children)
    ^ "])"

let rec node_to_yojson node =
  let fields =
    match node with
    | Markup_text text ->
      [ ("type", `String "text"); ("text", `String text) ]
    | Markup_code text ->
      [ ("type", `String "code"); ("text", `String text) ]
    | Markup_code_block (language, code) ->
      [
        ("type", `String "codeBlock");
        ("text", `String code);
        ("style", `String (Option.value ~default:"" language));
      ]
    | Markup_quote children ->
      [
        ("type", `String "quote");
        ("children", `List (List.map node_to_yojson children));
      ]
    | Markup_table (header, rows) ->
      let row cells = `List (List.map (fun nodes ->
        `List (List.map node_to_yojson nodes)) cells) in
      [ "type", `String "table";
        "header", (match header with None -> `Null | Some cells -> row cells);
        "rows", `List (List.map row rows) ]
    | Markup_math (expression, display) ->
      [
        ("type", `String "math");
        ("text", `String expression);
        ("style", `String (if display then "display" else "inline"));
      ]
    | Markup_video url ->
      [ ("type", `String "video"); ("url", `String url) ]
    | Markup_html html -> ["type", `String "html"; "text", `String html]
    | Markup_image (url, alt) -> ["type", `String "image"; "url", `String url; "text", `String alt]
    | Markup_iframe url ->
      [ ("type", `String "iframe"); ("url", `String url) ]
    | Markup_youtube_timestamp (seconds, label) ->
      [
        ("type", `String "youtubeTimestamp");
        ("text", `String label);
        ("style", `String (string_of_int seconds));
      ]
    | Markup_cloze text ->
      [ ("type", `String "cloze"); ("text", `String text) ]
    | Markup_emphasis (style, children) ->
      [
        ("type", `String "emphasis");
        ("style", `String (emphasis_string style));
        ("children", `List (List.map node_to_yojson children));
      ]
    | Markup_link (url, children) ->
      [
        ("type", `String "link");
        ("url", `String url);
        ("children", `List (List.map node_to_yojson children));
      ]
    | Markup_node_ref (uuid, title) ->
      [
        ("type", `String "nodeReference");
        ("uuid", `String uuid);
        ("title", `String title);
      ]
    | Markup_tag_ref (uuid, title) ->
      [
        ("type", `String "tagReference");
        ("uuid", `String uuid);
        ("title", `String title);
      ]
  in
  `Assoc fields

let to_yojson nodes = fst (Media.resolve_markup (`List (List.map node_to_yojson nodes)))

let config = Ref_text.config

let strip_wrapped left right value =
  if
    String.length value >= String.length left + String.length right
    && S.starts_with ~prefix:left value
    && S.ends_with ~suffix:right value
  then
    String.sub value (String.length left)
      (String.length value - String.length left - String.length right)
  else value

let find_summary summaries value =
  List.find_map
    (fun (summary : Cache_model.entity_summary) ->
      if
        value = summary.uuid
        || String.lowercase_ascii value
           = String.lowercase_ascii summary.Cache_model.title
      then Some summary
      else None)
    summaries

let append_node nodes node =
  match node with
  | Markup_text text ->
    if text = "" then nodes
    else
      (match List.rev nodes with
       | [] -> [ node ]
       | Markup_text previous :: rest ->
         List.rev (Markup_text (previous ^ text) :: rest)
       | _ -> nodes @ [ node ])
  | _ -> nodes @ [ node ]

let last_path_component value =
  List.filter (fun part -> part <> "") (String.split_on_char '/' value)
  |> List.fold_left (fun _ part -> Some part) None

let youtube_url value =
  let value = S.trim value in
  if S.starts_with ~prefix:"http://" value || S.starts_with ~prefix:"https://" value
  then value
  else "https://www.youtube.com/watch?v=" ^ value

let nonnegative_integer value =
  try
    let number = int_of_string value in
    if number >= 0 then Some number else None
  with Failure _ -> None

let clock_seconds parts =
  let numbers = List.filter_map nonnegative_integer parts in
  if List.length parts <> List.length numbers then None
  else
    match numbers with
    | [ seconds ] -> Some seconds
    | [ minutes; seconds ] ->
      if minutes <= 59 && seconds <= 59 then Some ((minutes * 60) + seconds)
      else None
    | [ hours; minutes; seconds ] ->
      if minutes <= 59 && seconds <= 59 then
        Some ((hours * 3600) + (minutes * 60) + seconds)
      else None
    | _ -> None

let two_digits value = if value < 10 then "0" ^ string_of_int value else string_of_int value

let youtube_timestamp value =
  match
    clock_seconds (String.split_on_char ':' (S.trim value))
  with
  | Some seconds ->
    let hours = seconds / 3600 in
    let minutes = seconds mod 3600 / 60 in
    let remainder = seconds mod 60 in
    let label =
      (if hours > 0 then two_digits hours ^ ":" else "")
      ^ two_digits minutes ^ ":" ^ two_digits remainder
    in
    Some (Markup_youtube_timestamp (seconds, label))
  | None -> None

let tweet_id value =
  let value = S.trim value in
  match String.split_on_char '?' value with
  | first :: _ ->
    (match last_path_component first with
     | Some component -> component
     | None -> value)
  | [] -> value

let fenced_code source =
  if S.starts_with ~prefix:"```" source && S.ends_with ~suffix:"```" source then
    match String.index_opt source '\n' with
    | Some newline ->
      let language = S.trim (String.sub source 3 (newline - 3)) in
      let length = String.length source - newline - 4 in
      if length >= 0 then
        Some
          (Markup_code_block
             ( (if language <> "" then Some language else None)
             , String.sub source (newline + 1) length ))
      else None
    | None -> None
  else None

let node_name (link : Mldoc.Nested_link.t) =
  S.trim (strip_wrapped "[[" "]]" link.content)

let source_slice source position =
  match position with
  | Some (position : Mldoc.Pos.pos_meta) ->
    if
      position.start_pos >= 0
      && position.end_pos >= position.start_pos
      && position.end_pos <= String.length source
    then String.sub source position.start_pos (position.end_pos - position.start_pos)
    else ""
  | None -> ""

let emphasis = function
  | `Bold -> "bold"
  | `Italic -> "italic"
  | `Underline -> "underline"
  | `Strike_through -> "strike-through"
  | `Highlight -> "highlight"

let escaped_hash_or_backslash = Str.regexp {|\\[\\#]|}

(* In "$5 for [[item]]—$p$", the second dollar opens a complete formula. *)
let price_before_page = Str.regexp {|[0-9][0-9.,]* +.*\[\[|}

let overlaps_formula text stop =
  let suffix = String.sub text (stop - 1) (String.length text - stop + 1) in
  match Angstrom.parse_string ~consume:Prefix (Inline.latex_fragment config) suffix with
  | Ok (Inline.Latex_Fragment (Inline.Inline _)) -> true
  | _ -> false

(* mldoc omits math in nested emphasis and can consume TeX subscript braces.
   Keep links and code intact, then recognize math in the remaining prose.
   Let mldoc handle the emphasis delimiters around these indivisible nodes. *)
let emphasis_math span =
  let paired c = match String.index_opt span c with
    | None -> false
    | Some i -> String.contains_from span (i + 1) c in
  if not (paired '$' || paired '\\') || String.contains span '\000' then None else
  let open Angstrom in
  let split parser text =
    match parse_string ~consume:Consume.All (many1 (parser <|> Inline.plain config)) text with
    | Ok nodes -> Inline.concat_plains_without_pos nodes
    | Error _ -> [Inline.Plain text] in
  let triple = S.starts_with ~prefix:"***" span || S.starts_with ~prefix:"___" span in
  (* A Markdown link can itself contain code in its label. Match the whole
     link before reaching those backticks. Page references share [[...]]
     with TeX intervals, so recognize those in source order with math. *)
  let code_or_link = if triple then Inline.md_code else
    let link =
      pos >>= fun start ->
      Inline.nested_link_or_link config >>= fun node ->
      pos >>= fun stop ->
      if span.[start] = '[' && span.[start + 1] = '['
         && not (String.contains (String.sub span start (stop - start)) '`')
      then fail "defer page reference"
      else return node in
    Inline.md_code <|> link in
  let math_or_reference = function
    | Inline.Plain text ->
      let fragment =
        pos >>= fun start ->
        Inline.latex_fragment config >>= fun node ->
        pos >>= fun stop ->
        match node with
        | Inline.Latex_Fragment (Inline.Inline expr)
          when text.[start] = '$' && Str.string_match price_before_page expr 0
               && overlaps_formula text stop -> fail "price before page reference"
        | Inline.Latex_Fragment (Inline.Inline _) -> return node
        | _ -> return (Inline.Plain (String.sub text start (stop - start))) in
      split (if triple then fragment else fragment <|> Inline.nested_link_or_link config) text
    | node -> [node] in
  let nodes = split code_or_link span |> List.concat_map math_or_reference in
  if not (List.exists (function Inline.Latex_Fragment _ -> true | _ -> false) nodes) then None
  else
    (* The marker cannot occur in the input. Punctuation on each side lets
       an adjacent underscore open or close italics as it did before. *)
    let marker = ".\000." in
    let boundary = Str.regexp_string marker in
    let tokens = Queue.create () in
    let mask = function
      | Inline.Plain text -> text
      | node -> Queue.add node tokens; marker in
    let masked = String.concat "" (List.map mask nodes) in
    let rec restore = function
      | Inline.Emphasis (style, children) -> [Inline.Emphasis (style, List.concat_map restore children)]
      | Inline.Plain text when String.contains text '\000' ->
        Str.full_split boundary text |> List.map (function
          | Str.Text part -> Inline.Plain part
          | Str.Delim _ -> Queue.take tokens)
      | node -> [node] in
    match parse_string ~consume:Consume.All (Inline.nested_emphasis config) masked with
    | Ok (Inline.Emphasis (_, children)) ->
      let parsed = List.concat_map restore children in
      if Queue.is_empty tokens then Some parsed else None
    | _ -> None

let rec tag_part node =
  match node with
  | Inline.Nested_link link -> node_name link
  | Inline.Link link ->
    (match link.url with
     | Inline.Page_ref value -> value
     | _ -> Inline.ascii node)
  | Inline.Plain value -> value
  | Inline.Spaces value -> value
  | _ -> Inline.ascii node

and convert_macro (macro : Inline.Macro.t) raw =
  let name = String.lowercase_ascii macro.name in
  let arguments = macro.arguments in
  if name = "cloze" then
    [ Markup_cloze (S.trim (String.concat ", " arguments)) ]
  else if arguments = [] then raw
  else
    let value = match arguments with v :: _ -> v | [] -> "" in
    match name with
    | "video" -> [ Markup_video (S.trim value) ]
    | "iframe" -> [ Markup_iframe (S.trim value) ]
    | "youtube" -> [ Markup_video (youtube_url value) ]
    | "youtube-timestamp" ->
      (match youtube_timestamp value with
       | Some node -> [ node ]
       | None -> [])
    | "vimeo" ->
      [ Markup_video ("https://player.vimeo.com/video/" ^ S.trim value) ]
    | "bilibili" ->
      [
        Markup_iframe
          ("https://player.bilibili.com/player.html?bvid=" ^ S.trim value);
      ]
    | "tweet" | "twitter" ->
      [
        Markup_iframe
          ("https://platform.twitter.com/embed/Tweet.html?id=" ^ tweet_id value);
      ]
    | _ -> raw

and convert_nodes ~decode_escaped_hash source references tags nodes =
  let rec collect converted = function
    | (Inline.Inline_Html "<ins>", _) :: rest ->
      let rec closing inside = function
        | (Inline.Inline_Html "</ins>", _) :: rest -> Some (List.rev inside, rest)
        | node :: rest -> closing (node :: inside) rest
        | [] -> None in
      (match closing [] rest with
       | Some (inside, rest) -> collect (append_node converted
           (Markup_emphasis ("underline", convert_nodes ~decode_escaped_hash source references tags inside))) rest
       | None -> collect (append_node converted (Markup_text "<ins>")) rest)
    | (node, position) :: rest -> collect
        (List.fold_left append_node converted
          (convert_node ~decode_escaped_hash source references tags node position)) rest
    | [] -> converted in
  collect [] nodes

and convert_node ~decode_escaped_hash source references tags node position =
  let literal = match position with
    | None -> Inline.ascii node
    | Some _ -> source_slice source position in
  let raw = [ Markup_text literal ] in
  match node with
  | Inline.Plain value ->
    (* The inline parser keeps Markdown escapes. The block parser already
       decodes table cells, so only plain text from inline parsing needs this. *)
    let value = if decode_escaped_hash && S.includes ~sub:"\\#" value then
        Str.global_substitute escaped_hash_or_backslash
          (fun text -> String.sub (Str.matched_string text) 1 1) value
      else value in
    [ Markup_text value ]
  | Inline.Spaces value -> [ Markup_text value ]
  | Inline.Break_Line -> [ Markup_text "\n" ]
  | Inline.Hard_Break_Line -> [ Markup_text "\n" ]
  | Inline.Code value -> [ Markup_code value ]
  | Inline.Inline_Html html when S.starts_with ~prefix:"<ins>" html && S.ends_with ~suffix:"</ins>" html ->
    let inner = String.sub html 5 (String.length html - 11) in
    let children = match Angstrom.parse_string ~consume:Angstrom.Consume.All (Inline.parse config) inner with
      | Ok nodes -> convert_nodes ~decode_escaped_hash:true inner references tags nodes
      | Error _ -> [Markup_text inner] in
    [Markup_emphasis ("underline", children)]
  | Inline.Verbatim value -> [ Markup_code value ]
  | Inline.Latex_Fragment (Inline.Inline expression) ->
    [ Markup_math (expression, false) ]
  | Inline.Latex_Fragment (Inline.Displayed expression) ->
    [ Markup_math (expression, true) ]
  | Inline.Export_Snippet ("html", html) -> [Markup_html html]
  | Inline.Macro macro -> convert_macro macro raw
  | Inline.Emphasis (style, children) ->
    let children = match Option.bind position (fun _ -> emphasis_math literal) with
      | Some parsed -> parsed
      | None -> children in
    [Markup_emphasis (emphasis style, convert_nodes ~decode_escaped_hash source references tags
      (List.map (fun child -> (child, None)) children))]
  | Inline.Nested_link link ->
    (match find_summary references (node_name link) with
     | Some summary ->
       [ Markup_node_ref (summary.Cache_model.uuid, summary.Cache_model.title) ]
     | None -> [ Markup_text (node_name link) ])
  | Inline.Tag children ->
    let value = S.trim (String.concat "" (List.map tag_part children)) in
    let valid = Ref_text.is_uuid value || match position with
      | None -> true
      | Some (pos : Mldoc.Pos.pos_meta) -> Ref_text.hashtag_boundaries source pos.start_pos pos.end_pos in
    let summary = match find_summary tags value with
      | Some _ as summary -> summary
      | None when Ref_text.is_uuid value -> find_summary references value
      | None -> None in
    if not valid then raw else (match summary with
     | Some summary ->
       [ Markup_tag_ref (summary.Cache_model.uuid, summary.Cache_model.title) ]
     | None -> [ Markup_text ("#" ^ value) ])
  | Inline.Link link when S.starts_with ~prefix:"![" link.full_text ->
    [Markup_image (Inline.string_of_url link.url, String.concat "" (List.map tag_part link.label))]
  | Inline.Link link ->
    (match link.url with
     | Inline.Block_ref _ -> raw
     | Inline.Page_ref value ->
       (match find_summary references value with
        | Some summary ->
          [
            Markup_node_ref
              (summary.Cache_model.uuid, summary.Cache_model.title);
          ]
        | None ->
          (match link.label with
           | [] | [ Inline.Plain "" ] -> [ Markup_text value ]
           | label ->
             convert_nodes ~decode_escaped_hash source references tags
               (List.map (fun child -> (child, None)) label)))
     | _ ->
       let url = (match link.url with
         | Inline.Complex { protocol; link = value }
           when S.includes ~sub:(protocol ^ "://") link.full_text -> protocol ^ "://" ^ value
         | url -> Inline.string_of_url url) in
       if Media.youtube_id url <> None && (link.full_text = url || link.full_text = "<" ^ url ^ ">") then
         [Markup_video url]
       else [
         Markup_link
           ( (match link.url with
              | Inline.Complex { protocol; link = value }
                when S.includes ~sub:(protocol ^ "://") link.full_text ->
                protocol ^ "://" ^ value
              | url -> Inline.string_of_url url)
           , convert_nodes ~decode_escaped_hash source references tags
               (List.map (fun child -> (child, None)) link.label) );
       ])
  | _ -> raw

let parse_inline references tags source =
  match
    Angstrom.parse_string ~consume:Angstrom.Consume.All (Inline.parse config)
      source
  with
  | Ok nodes -> convert_nodes ~decode_escaped_hash:true source references tags nodes
  | Error _ -> [ Markup_text source ]

let heading_prefix = Str.regexp "^ ? ? ?#+[ \t]+"
let heading_suffix = Str.regexp "[ \t]+#+[ \t]*$"

let parse_blocks references tags source =
  let rec has_block_markup index line_start =
    if index = String.length source then false
    else match source.[index] with
      | '|' when line_start -> true
      | '#' when line_start ->
        let rec end_of_hashes i =
          if i < String.length source && source.[i] = '#' then end_of_hashes (i + 1) else i in
        let finish = end_of_hashes index in
        (finish - index <= 6 && finish < String.length source
         && (source.[finish] = ' ' || source.[finish] = '\t'))
        || has_block_markup finish false
      | ' ' | '\t' | '\026' | '\012' when line_start -> has_block_markup (index + 1) true
      | '\n' | '\r' -> has_block_markup (index + 1) true
      | _ -> has_block_markup (index + 1) false in
  if not (has_block_markup 0 true) then parse_inline references tags source
  else
    let blocks = Mldoc.Parser.parse config source |> List.filter_map (function
      | Mldoc.Type.Table table, (position : Mldoc.Pos.pos_meta) ->
        let cell nodes = convert_nodes ~decode_escaped_hash:false source references tags
          (List.map (fun node -> node, None) nodes) in
        let row cells = List.map cell cells in
        let header = Option.map row table.header in
        let rows = List.concat_map (List.map row) table.groups in
        Some (position.start_pos, position.end_pos, Markup_table (header, rows))
      | Mldoc.Type.Heading {size = Some level; unordered = false; _}, position
        when level >= 1 && level <= 6 ->
        let start = position.start_pos in
        let stop = position.end_pos in
        let rec line_end i =
          if i > start && (source.[i - 1] = '\r' || source.[i - 1] = '\n')
          then line_end (i - 1) else i in
        let stop = line_end stop in
        let line = String.sub source start (stop - start) in
        if not (Str.string_match heading_prefix line 0) then None else
        let content_start = Str.match_end () in
        let content_end =
          try Str.search_forward heading_suffix line (content_start - 1)
          with Not_found -> String.length line in
        let text = String.sub line content_start (max 0 (content_end - content_start)) |> S.trim in
        Some (start, stop, Markup_emphasis ("heading-" ^ string_of_int level,
          parse_inline references tags text))
      | _ -> None) in
    let inline start finish =
      if start = finish then []
      else parse_inline references tags (String.sub source start (finish - start)) in
    let rec collect offset reversed = function
      | [] -> List.rev_append reversed (inline offset (String.length source))
      | (start, finish, node) :: rest ->
        let reversed = List.rev_append (inline offset start) reversed in
        collect finish (node :: reversed) rest in
    collect 0 [] blocks

let parse references tags source =
  if source = "" then []
  else if S.is_large_title source then [Markup_text source]
  else
    match fenced_code source with
    | Some node -> [ node ]
    | None ->
      if
        S.starts_with ~prefix:"$$" source && S.ends_with ~suffix:"$$" source
      then [ Markup_math (strip_wrapped "$$" "$$" source, true) ]
      else if S.starts_with ~prefix:">" source then
        [
          Markup_quote
            (parse_inline references tags (S.trim (String.sub source 1 (String.length source - 1))));
        ]
      else parse_blocks references tags source

let plain_text nodes =
  let result = Buffer.create 64 in
  let rec append = function
    | Markup_text value | Markup_code value | Markup_math (value, _)
    | Markup_cloze value | Markup_code_block (_, value) -> Buffer.add_string result value
    | Markup_node_ref (_, label) -> Buffer.add_string result label
    | Markup_tag_ref (_, label) -> Buffer.add_char result '#'; Buffer.add_string result label
    | Markup_emphasis (_, nodes) | Markup_quote nodes | Markup_link (_, nodes) -> List.iter append nodes
    | Markup_table (header, rows) ->
      let row cells =
        List.iteri (fun index nodes ->
          if index > 0 then Buffer.add_char result '\t';
          List.iter append nodes) cells;
        Buffer.add_char result '\n' in
      Option.iter row header;
      List.iter row rows
    | Markup_image (_, label) -> Buffer.add_string result label
    | Markup_video _ | Markup_iframe _ | Markup_html _ | Markup_youtube_timestamp _ -> ()
  in
  List.iter append nodes;
  Buffer.contents result
