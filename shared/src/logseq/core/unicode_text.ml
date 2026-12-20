(* The standard decoder consumes the maximal malformed prefix as U+FFFD. *)
let fold_utf8 f init text =
  let rec loop index acc =
    if index = String.length text then acc
    else
      let decoded = String.get_utf_8_uchar text index in
      let scalar = Uchar.to_int (Uchar.utf_decode_uchar decoded) in
      loop (index + Uchar.utf_decode_length decoded) (f acc scalar)
  in
  loop 0 init

let decode_utf8 text =
  List.rev (fold_utf8 (fun acc scalar -> scalar :: acc) [] text)

let utf16_units text =
  let add acc scalar =
    if scalar <= 0xFFFF then scalar :: acc
    else
      let n = scalar - 0x10000 in
      (0xDC00 lor (n land 0x3FF)) :: (0xD800 lor (n lsr 10)) :: acc
  in
  List.rev (fold_utf8 add [] text)

(* String.prototype.toLowerCase — per-codepoint full simple case mapping. *)
let lowercase (s : string) : string =
  let scalars = Array.of_list (decode_utf8 s) in
  let cased_after = Array.make (Array.length scalars) false in
  let following = ref false in
  for index = Array.length scalars - 1 downto 0 do
    cased_after.(index) <- !following;
    let value = Uchar.unsafe_of_int scalars.(index) in
    if not (Uucp.Case.is_case_ignorable value) then following := Uucp.Case.is_cased value
  done;
  let output = Buffer.create (String.length s) and preceding = ref false in
  Array.iteri (fun index cp ->
    let value = Uchar.unsafe_of_int cp in
    (* JavaScript's default lowercase includes the contextual Final_Sigma rule. *)
    if cp = 0x03A3 && !preceding && not cased_after.(index) then Buffer.add_utf_8_uchar output (Uchar.of_int 0x03C2)
    else (match Uucp.Case.Map.to_lower value with
      | `Self -> Buffer.add_utf_8_uchar output value
      | `Uchars values -> List.iter (Buffer.add_utf_8_uchar output) values);
    if not (Uucp.Case.is_case_ignorable value) then preceding := Uucp.Case.is_cased value) scalars;
  Buffer.contents output

let nfc text =
  let normalizer = Uunf.create `NFC in
  let result = Buffer.create (String.length text) in
  let rec add value = match Uunf.add normalizer value with
    | `Uchar value -> Buffer.add_utf_8_uchar result value; add `Await
    | `Await | `End -> () in
  let rec loop index =
    if index < String.length text then (
      let value = String.get_utf_8_uchar text index in
      add (`Uchar (Uchar.utf_decode_uchar value));
      loop (index + Uchar.utf_decode_length value)) in
  loop 0; add `End; Buffer.contents result

let node_name title =
  let title = if String.starts_with ~prefix:"/" title then String.sub title 1 (String.length title - 1) else title in
  let title = if String.ends_with ~suffix:"/" title then String.sub title 0 (String.length title - 1) else title in
  if String.for_all (fun c -> Char.code c < 128) title then String.lowercase_ascii title
  else nfc (lowercase title)
