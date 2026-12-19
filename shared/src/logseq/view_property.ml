open Lui_elements
module J = Yojson.Basic
let field name = function `Assoc fields -> Option.value ~default:`Null (List.assoc_opt name fields) | _ -> `Null
let text = function `String value -> value | _ -> ""
let list = function `List values -> values | _ -> []
let decode raw = try J.from_string raw with _ -> `Null
let property_title current property = View_base.property_title current
  ~attr:(text (field "attr" property)) ~title:(text (field "title" property))
let owner_uuid raw = text (field "ownerUuid" (decode raw))
let has_tag_schema raw = field "classSchema" (decode raw) = `Bool true
let local_input set value = set value
let has_properties raw = let source = decode raw in
  list (field "properties" source) <> []
let rename_page raw =
  let source = decode raw in
  let owner = text (field "ownerUuid" source) and property = field "rename" source in
  if owner <> "" && field "editable" property = `Bool true then Some (owner, property) else None

let tag_picker raw =
  let source = decode raw in
  let owner = text (field "ownerUuid" source) and property = field "tagPicker" source in
  if owner <> "" && property <> `Null then Some (owner, property) else None

let display_value property =
  let raw = text (field "text" property) in
  if field "kind" property <> `String "datetime" then raw else
  match float_of_string_opt (text (field "editorValue" property)) with
  | Some millis when Float.is_finite millis && abs_float millis <= 8640000000000000. ->
    let value = Unix.localtime (millis /. 1000.) in
    let now = Unix.localtime (Unix.gettimeofday ()) in
    let day t = t.Unix.tm_year, t.tm_mon, t.tm_mday in
    let noon, _ = Unix.mktime {now with tm_hour = 12; tm_min = 0; tm_sec = 0} in
    let date = if day value = day now then "Today"
      else if day value = day (Unix.localtime (noon +. 86400.)) then "Tomorrow"
      else if day value = day (Unix.localtime (noon -. 86400.)) then "Yesterday"
      else let months = [|"Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct"; "Nov"; "Dec"|] in
        Printf.sprintf "%s %d%s" months.(value.tm_mon) value.tm_mday
          (if value.tm_year = now.tm_year then "" else ", " ^ string_of_int (value.tm_year + 1900)) in
    Printf.sprintf "%s, %02d:%02d" date value.tm_hour value.tm_min
  | _ -> raw

let task_date_label ?calendar_day current value =
  let value = Option.fold ~none:value ~some:Task_recurrence.midnight calendar_day in
  let tm = Unix.localtime (float_of_int value /. 1000.) in
  let today = Cache_model.journal_day_for_ms (int_of_float (Unix.gettimeofday () *. 1000.)) in
  let day = Cache_model.journal_day_for_ms value in
  let date =
    if day = today then View_base.tr current "Today"
    else if Some day = Dev_query.Date_time_util.journal_day_plus today 1 then View_base.tr current "Tomorrow"
    else if Some day = Dev_query.Date_time_util.journal_day_plus today (-1) then View_base.tr current "Yesterday"
    else Printf.sprintf "%s %d%s"
      (View_base.tr current Journal.month_short.(tm.Unix.tm_mon)) tm.tm_mday
      (if day / 10000 = today / 10000 then "" else Printf.sprintf ", %d" (tm.tm_year + 1900)) in
  if calendar_day <> None then date
  else Printf.sprintf "%s, %02d:%02d" date tm.tm_hour tm.tm_min

let task_date_overdue ~today value = Cache_model.journal_day_for_ms value < today

let compact_task_metadata ?icon_name ?icon_identifier ?disabled_signal ?overdue_signal ~identifier ~label value on_press : t =
  custom @@ fun context parent ->
  let foreground = match overdue_signal with
    | Some overdue -> Signal.map (fun overdue -> if overdue then "deadline-overdue" else "muted-foreground") overdue
    | None -> Signal.constant context.Lui_ui.ui_scheduler "muted-foreground" in
  let accessibility_label = Signal.map (fun value ->
    if Option.is_some icon_name then label ^ ", " ^ value else label) value in
  let caption = Lui_elements.text ~value:(reactive value) ~style_class:"footnote single-line"
    ~foreground_signal:foreground [] in
  let contents = match icon_name with
    | None -> [caption]
    | Some name ->
      let glyph = icon ~name:(`app name) ~width:16 ~height:16 ~foreground_signal:foreground
        ?accessibility_identifier:icon_identifier [] in
      if Lui_ui.host context = Lui_protocol.KotlinHost then
        [row ~gap:4 ~cross:`center [glyph; caption]]
      else [glyph; box ~width:4 []; caption] in
  mount context ?parent (View_base.with_label_signal accessibility_label
    (button ~text:(reactive value) ~label ~variant:`ghost ~height:28
      ~padding_horizontal:0 ~padding_vertical:0 ~text_alignment:`start
      ~foreground_signal:foreground ~style_class:(if Option.is_some icon_name then "single-line" else "")
      ~accessibility_identifier:identifier ?disabled_signal ~on_press contents))

let adaptive_row stacked children : t = custom (fun context parent ->
  let node = Lui_ui.extension context "native-property-row" in
  attach context parent node;
  Lui_ui.extension_property_signal context node "stacked" (Signal.map (fun value -> Lui_protocol.BoolValue value) stacked);
  mount_children context node children;
  node)

let task_date = function
  | "logseq.property/scheduled" -> Some ("scheduled", "calendar")
  | "logseq.property/deadline" -> Some ("deadline", "deadline")
  | _ -> None

let with_add_property_picker ?(in_tag_properties = false) model_source raw_source send render : t =
 custom (fun context parent ->
  let own source = Signal.own_signal context.ui_scope source in
  let source = own (Signal.map decode raw_source) in
  let keys = own (Signal.map2 (fun (model : Model.logseq_model) json ->
    [Option.value ~default:"" model.selected_graph_id ^ ":" ^ text (field "ownerUuid" json)]) model_source source) in
  mount context ?parent
  (keyed ~source:keys ~key:Fun.id ~cmp:String.compare ~mount:(fun _ -> custom (fun context parent ->
    let own source = Signal.own_signal context.ui_scope source in
    let owner = text (field "ownerUuid" (Signal.sample source)) in
    let graph = Option.value ~default:"" (Signal.sample model_source).Model.selected_graph_id in
    let adding = Signal.state context.ui_scheduler false in
    let search = Signal.state context.ui_scheduler "" in
    let add_id = "property.add." ^ owner in
    let finished = ref None in
    ignore (Signal.own context.ui_scope (Signal.observe model_source (fun (model : Model.logseq_model) ->
      match List.find_opt (fun (key, _, _) -> key = add_id) model.result_view_feedback with
      | Some (_, revision, error) when !finished <> Some revision ->
        finished := Some revision; if error = None then Signal.set adding false
      | _ -> ())));
    let add fields = ignore (send (Model.SubmitNodeProperty (add_id,
      J.to_string (`Assoc (("blockUuid", `String owner) :: ("graphId", `String graph) :: fields))))) in
    let select attr =
      match Lui_ui.host context, task_date attr, View_base.active_node_projection (Signal.sample model_source) with
      | KotlinHost, Some (name, _), Some route
        when route.node_uuid = owner && route.node_page_uuid <> owner && not in_tag_properties ->
        Signal.set adding false;
        ignore (send (Model.OpenBlockTaskDate (owner, name)))
      | _ -> add ["action", `String "add"; "attr", `String attr] in
    let available = own (Signal.map2 (fun json query -> list (field "availableProperties" json)
      |> List.filter (fun property -> Outliner_state.includes_case_insensitive
        (property_title (Signal.sample model_source) property) query)) source (Signal.value search)) in
    let can_create = own (Signal.map2 (fun json query ->
      let title = String.trim query in
      title <> "" && not (List.exists (fun name -> List.exists (fun property -> text (field "title" property) = title)
        (list (field name json))) ["availableProperties"; "properties"; "schemaProperties"])) source (Signal.value search)) in
    let can_add = own (Signal.map (fun json -> field "canAdd" json = `Bool true &&
      (in_tag_properties || field "classSchema" json <> `Bool true)) source) in
    let show_picker () = Signal.set search ""; Signal.set adding true in
    let action = if_ ~test:can_add
      (menu_item ~text:(View_base.tr (Signal.sample model_source) "Add property") ~accessibility_identifier:add_id
        ~on_press:show_picker []) in
    let menu_action = if_dropdown_menu_item ~test:can_add
      (dropdown_menu_item ~text:(View_base.tr (Signal.sample model_source) "Add property")
        ~accessibility_identifier:add_id ~on_press:show_picker []) in
    let picker = if_ ~test:(Signal.value adding)
      (View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Add property") ~style_class:"navigation-list navigation-inline-title" ~detents:"medium,large"
        ~accessibility_identifier:(add_id ^ ".sheet") ~on_dismiss:(fun _ -> Signal.set adding false) [
        Lui_elements.list ~grow:1.0 ~style:`inset_grouped [
          View_base.filter_search_field ~model_source ~text_signal:(Signal.value search) ~placeholder:(View_base.tr (Signal.sample model_source) "Select a property") ~label:(View_base.tr (Signal.sample model_source) "Search")
            ~accessibility_identifier:(add_id ^ ".search") ~on_input:(local_input (Signal.set search)) ();
          list_section [keyed_list_section_item ~source:available ~key:(fun property -> text (field "attr" property)) ~cmp:String.compare
            ~mount:(fun property_source -> let property = Signal.sample property_source in
              let attr = text (field "attr" property) in
              list_section_item [button ~text:(property_title (Signal.sample model_source) property) ~variant:`ghost ~text_alignment:`start ~min_height:44
                ~accessibility_identifier:("property.add.option." ^ owner ^ "." ^ attr)
                ~disabled_signal:(View_query.waiting model_source add_id)
                ~on_press:(fun _ -> select attr) []])];
          if_ ~test:can_create
            (list_section [list_section_item [button ~text:(View_base.tr (Signal.sample model_source) "Create") ~variant:`ghost ~min_height:44
              ~accessibility_identifier:(add_id ^ ".create") ~disabled_signal:(View_query.waiting model_source add_id)
              ~on_press:(fun _ -> add ["action", `String "create"; "title", `String (String.trim (Signal.sample (Signal.value search)))]) []]]);
          ];
        toolbar ~label:(View_base.tr (Signal.sample model_source) "Actions") ~style_class:"navigation-actions" [Lui_elements.toolbar_button ~text:(View_base.tr (Signal.sample model_source) "Cancel") ~variant:`ghost ~style_class:"cancellation-action" ~foreground:"foreground"
          ~accessibility_identifier:(add_id ^ ".cancel") ~on_press:(fun _ -> Signal.set adding false) []]]) in
    mount context ?parent (render action menu_action picker)))))

let tag_properties model_source raw_source send close : t =
 custom (fun context parent ->
  let own source = Signal.own_signal context.ui_scope source in
  let source = own (Signal.map decode raw_source) in
  let owner = text (field "ownerUuid" (Signal.sample source)) in
  let graph = Option.value ~default:"" (Signal.sample model_source).Model.selected_graph_id in
  mount context ?parent
  (with_add_property_picker ~in_tag_properties:true model_source raw_source send (fun add _ picker ->
    View_base.sheet ~model_source ~title:(View_base.tr (Signal.sample model_source) "Tag properties")
      ~style_class:"navigation-list navigation-inline-title" ~detents:"large"
      ~accessibility_identifier:("sheet.tag-properties." ^ owner) ~on_dismiss:(fun _ -> close ()) [
      Lui_elements.list ~grow:1.0 ~style:`inset_grouped [
        list_section [keyed_list_section_item ~source:(own (Signal.map (fun json -> list (field "schemaProperties" json)) source))
          ~key:(fun property -> text (field "attr" property)) ~cmp:String.compare ~mount:(fun property_source ->
            let attr = text (field "attr" (Signal.sample property_source)) in
            let id = "property.schema.remove." ^ owner ^ "." ^ attr in
            list_section_item [row ~cross:`center [
              Lui_elements.text ~value:(reactive (own (Signal.map2 property_title model_source property_source)))
                ~text_alignment:`start ~grow:1.0 ~min_height:44
                ~accessibility_identifier:("property.schema." ^ owner ^ "." ^ attr) [];
              if_ ~test:(own (Signal.map (fun json -> field "canAdd" json = `Bool true) source))
                (menu ~icon:(`app "more-horiz") ~label:(View_base.tr (Signal.sample model_source) "Actions")
                  ~accessibility_identifier:("property.schema.actions." ^ owner ^ "." ^ attr) [
                  dropdown_menu_item ~text:(View_base.tr (Signal.sample model_source) "Remove") ~variant:`destructive
                    ~accessibility_identifier:id
                    ~on_press:(fun _ -> ignore (send (Model.SubmitNodeProperty (id, J.to_string (`Assoc [
                      "blockUuid", `String owner; "graphId", `String graph; "action", `String "remove"; "attr", `String attr]))))) []])];
              ])];
        if_ ~test:(own (Signal.map (fun json -> field "canAdd" json = `Bool true) source))
          (list_section [list_section_item [add]])];
      picker;
      toolbar ~label:(View_base.tr (Signal.sample model_source) "Actions") ~style_class:"navigation-actions" [
        Lui_elements.toolbar_button ~text:(View_base.tr (Signal.sample model_source) "Done") ~variant:`ghost ~style_class:"confirmation-action" ~foreground:"foreground"
          ~accessibility_identifier:("sheet.tag-properties.done." ^ owner) ~on_press:(fun _ -> close ()) []]
    ])))

let view ?(compact = false) ?task_completed ~render_block model_source raw_source send : t =
 custom (fun context parent ->
  let own source = Signal.own_signal context.ui_scope source in
  let source = own (Signal.map decode raw_source) in
  let owners = own (Signal.map (fun json -> let owner = text (field "ownerUuid" json) in
    if owner = "" || list (field "properties" json) = [] then [] else [owner]) source) in
  mount context ?parent
  (keyed ~source:owners ~key:Fun.id ~cmp:String.compare ~mount:(fun owner_source -> custom (fun context parent ->
    let own source = Signal.own_signal context.ui_scope source in
    let owner = Signal.sample owner_source in
    let expanded = Signal.state context.ui_scheduler false in
    let all_properties = own (Signal.map (fun json -> list (field "properties" json)) source) in
    if not compact then begin
      let add_id = "property.add." ^ owner in
      let count = ref 0 in
      ignore (Signal.own context.ui_scope (Signal.observe all_properties (fun values ->
        let previous = !count in
        count := List.length values;
        if !count > 3 && !count > previous then begin
          let model : Model.logseq_model = Signal.sample model_source in
          let matches = function
            | Model.NodePropertyEffect (_, key, _) ->
              key = add_id || Option.exists (fun (editor : Model.task_date_editor) ->
                editor.task_date_key = key && editor.task_date_targets = [owner]) model.task_date_editor
            | _ -> false in
          if List.exists matches model.in_flight_effects || List.exists matches model.pending_effects then
            Signal.set expanded true
        end)))
    end;
    let properties = own (Signal.map2 (fun values expanded ->
      if expanded then values else List.filteri (fun index _ -> index < 3) values) all_properties (Signal.value expanded)) in
    let layout children = if compact then
      scroll ~orientation:`horizontal ~height:28 ~accessibility_identifier:("properties." ^ owner)
        [row ~gap:16 ~cross:`center children]
      else column ~gap:2 ~padding_horizontal:16 ~margin_bottom:12 ~cross:`stretch
        ~accessibility_identifier:("properties." ^ owner) children in
    mount context ?parent (View_base.with_string_prop Lui_protocol.FontSize (if compact then "14" else "16") (layout [
      keyed ~source:properties ~key:(fun property -> text (field "attr" property)) ~cmp:String.compare
        ~mount:(fun property_source -> custom (fun context parent ->
          let own source = Signal.own_signal context.ui_scope source in
          let first = Signal.sample property_source in
          let attr = text (field "attr" first) in
          let id = "property." ^ owner ^ "." ^ attr in
          let editing = Signal.state context.ui_scheduler None in
          let checked_value p = field "value" (field "raw" p) = `Bool true in
          let checked = Signal.state context.ui_scheduler (checked_value first) in
          let previous_raw = ref (field "raw" first) in
          ignore (Signal.own context.ui_scope (Signal.observe property_source (fun property ->
            let raw = field "raw" property in
            if raw <> !previous_raw then (previous_raw := raw; Signal.set checked (checked_value property)))));
          let finished = ref None in
          ignore (Signal.own context.ui_scope (Signal.observe model_source (fun (model : Model.logseq_model) ->
            match List.find_opt (fun (key, _, _) -> key = id) model.result_view_feedback with
            | Some (_, revision, error) when !finished <> Some revision ->
              finished := Some revision;
              Signal.set checked (checked_value (Signal.sample property_source));
              if error = None then Signal.set editing None
            | _ -> ())));
          let submit fields = ignore (send (Model.SubmitNodeProperty (id,
            J.to_string (`Assoc (("blockUuid", `String owner) :: fields))))) in
          let task_date = task_date attr in
          let edit_task_date name () = ignore (send (Model.OpenBlockTaskDate (owner, name))) in
          let edit () =
            let property = Signal.sample property_source in
            if field "editable" property = `Bool true then
              match Lui_ui.host context, task_date with
              | KotlinHost, Some (name, _) -> edit_task_date name ()
              | _ when field "textLayout" property = `Bool true && field "ref" property = `Bool true ->
                submit (["action", `String "editText"; "attr", `String attr; "expected", field "raw" property]
                  @ Option.fold ~none:[] ~some:(fun graph -> ["graphId", `String graph])
                      (Signal.sample model_source).Model.selected_graph_id)
              | _ -> Signal.set editing (Some property) in
          let send_block = function
            | (Model.BeginOutlinerEdit _ | Model.BeginOutlinerEditAt _) as action ->
              if field "editable" (Signal.sample property_source) = `Bool true then send action else true
            | action -> send action in
          let label = Lui_elements.text ~value:(reactive (own (Signal.map2 property_title model_source property_source)))
            ~foreground:"muted-foreground" ~style_class:"callout" ~text_alignment:`start
            ~accessibility_identifier:("property.label." ^ owner ^ "." ^ attr) [] in
          let disabled = own (Signal.map2 (fun property (model : Model.logseq_model) ->
            field "editable" property <> `Bool true || List.exists (function
              | Model.NodePropertyEffect (_, key, _) -> key = id | _ -> false)
                (model.pending_effects @ model.in_flight_effects)) property_source model_source) in
          let value = button ~variant:`ghost ~foreground:"muted-foreground" ~text_alignment:`start
            ~min_height:(if compact then 28 else 32) ~padding_horizontal:0 ~padding_vertical:0 ~grow:(if compact then 0.0 else 1.0)
            ~text:(reactive (own (Signal.map2 (fun current p ->
              let value = match field "calendarDay" p with
                | `Int day -> task_date_label ~calendar_day:day current (Task_recurrence.midnight day)
                | _ -> display_value p in
              if value = "" then View_base.tr current "Empty"
              else if field "kind" p = `String "datetime" && List.mem value ["Today"; "Tomorrow"]
              then View_base.tr current value else value) model_source property_source)))
            ~label:(property_title (Signal.sample model_source) first)
            ~disabled_signal:disabled
            ~accessibility_identifier:("property.value." ^ owner ^ "." ^ attr) ~on_press:(fun _ -> edit ()) [] in
          let node_value = reactive (fun property -> match list (field "references" property) with
            | [] -> value
            | references ->
                let values = List.mapi (fun index reference ->
                  let uuid = text (field "uuid" reference) in
                  button ~text:(text (field "title" reference)) ~variant:`ghost
                    ~padding_horizontal:0 ~padding_vertical:0 ~foreground:"primary"
                    ~min_height:(if compact then 28 else 44)
                    ~accessibility_identifier:("property.value." ^ owner ^ "." ^ attr ^ (if index = 0 then "" else "." ^ uuid))
                    ~on_press:(fun _ -> if field "editable" property = `Bool true then edit ()
                      else ignore (send (View_base.request_node_action (Signal.sample model_source) uuid)))
                    ~on_long_press:(fun _ -> ignore (send (View_base.request_node_action (Signal.sample model_source) uuid))) []) references in
                row ~gap:0 ~cross:`center ~grow:1.0
                  ~accessibility_identifier:("property.reference." ^ owner ^ "." ^ attr)
                  (List.fold_right (fun value rest -> match rest with
                    | [] -> [value]
                    | _ -> value :: Lui_elements.text ~value:", " [] :: rest) values [])) property_source in
          let checkbox_value = checkbox ~foreground:"muted-foreground" ~width:32 ~height:32
            ~checked_signal:(Signal.value checked)
            ~disabled_signal:(own (Signal.map2 (fun property model -> field "editable" property <> `Bool true || List.exists (function
              | Model.NodePropertyEffect (_, key, _) -> key = id | _ -> false) (model.Model.pending_effects @ model.in_flight_effects)) property_source model_source))
            ~label:(property_title (Signal.sample model_source) first) ~accessibility_identifier:("property.value." ^ owner ^ "." ^ attr)
            ~on_toggle:(fun value ->
              Signal.set checked value;
              submit ["attr", `String attr; "expected", field "raw" (Signal.sample property_source);
                "value", `String (string_of_bool value)]) [] in
          let fields children = if compact then row ~gap:6 ~cross:`center children
            else adaptive_row (own (Signal.map (fun p -> field "textLayout" p = `Bool true) property_source)) children in
          mount context ?parent
            (overlay [
              column ~cross:(if compact then `start else `stretch) [
              (match task_date with
              | Some (name, icon_name) when compact ->
                let timestamp property = int_of_string_opt (text (field "editorValue" property)) in
                let value = own (Signal.map2 (fun current property ->
                  match timestamp property with
                  | Some millis when abs_float (float_of_int millis) <= 8640000000000000. ->
                    let calendar_day = match field "calendarDay" property with `Int day -> Some day | _ -> None in
                    task_date_label ?calendar_day current millis
                  | _ -> display_value property) model_source property_source) in
                let overdue_signal = match task_completed, attr with
                  | Some completed, "logseq.property/deadline" ->
                    let today = own (Signal.map (fun (current : Model.logseq_model) ->
                      match field "day" current.journal_tasks with
                      | `Int day -> day
                      | _ -> Cache_model.journal_day_for_ms (Session_types.now_ms ())) model_source) in
                    let overdue = own (Signal.map2 (fun today property ->
                      match field "calendarDay" property with
                      | `Int day -> day < today
                      | _ -> Option.exists (fun millis -> abs_float (float_of_int millis) <= 8640000000000000.
                        && task_date_overdue ~today millis) (timestamp property)) today property_source) in
                    Some (own (Signal.map2 (fun completed overdue -> not completed && overdue) completed overdue))
                  | _ -> None in
                compact_task_metadata ~icon_name ~disabled_signal:disabled ?overdue_signal
                  ~icon_identifier:("property.label." ^ owner ^ "." ^ attr)
                  ~identifier:("property.value." ^ owner ^ "." ^ attr)
                  ~label:(property_title (Signal.sample model_source) first) value (edit_task_date name)
              | _ -> fields [
                label;
                reactive (fun text_layout -> if text_layout then
                  reactive (fun empty -> if empty then row [value] else box ~opacity:0.72 [
                    View_query.block_values ~render_block owner (own (Signal.map (fun p ->
                      match list (field "blocks" p) with
                      | [] -> `List [`Assoc ["uuid", `String id; "title", field "text" p;
                          "markup", field "markup" p; "pageId", `String owner]]
                      | blocks -> `List blocks) property_source)) send_block])
                    (own (Signal.map (fun p -> list (field "blocks" p) = [] && text (field "text" p) = "") property_source))
                  else row ~gap:0 ~cross:`center ~accessibility_identifier:("property.inline." ^ owner ^ "." ^ attr) [
                    if field "kind" first = `String "checkbox" then checkbox_value else node_value])
                  (own (Signal.map (fun p -> field "textLayout" p = `Bool true) property_source));
              ])];
              (* The modal host presents the sheet without sizing the inline property. *)
              if_ ~test:(own (Signal.map Option.is_some (Signal.value editing)))
                (reactive (function None -> box [] | Some property ->
                  let open_nodes = List.map (fun reference ->
                    let uuid = text (field "uuid" reference) in
                    uuid, View_base.tr_named (Signal.sample model_source) "Open {1}" (text (field "title" reference)),
                    (fun () -> ignore (send (View_base.request_node_action (Signal.sample model_source) uuid))))
                    (list (field "references" property)) in
                  View_query.property_editor ~owner ~send ~open_nodes ~id ~column:property
                  ~submit:(fun fields -> submit (("textValueUuid", field "textValueUuid" property) :: fields))
                  model_source property (fun () -> Signal.set editing None)) (Signal.value editing));
            ])));
      if_ ~test:(own (Signal.map (fun values -> List.length values > 3) all_properties))
        (button ~variant:`ghost ~foreground:"muted-foreground" ~text_alignment:`start ~min_height:32 ~padding:0
          ~icon_signal:(own (Signal.map (fun expanded -> `app (if expanded then "chevron-up" else "chevron-down")) (Signal.value expanded)))
          ~text:(reactive (own (Signal.map (fun expanded -> View_base.tr (Signal.sample model_source)
            (if expanded then "Collapse" else "Expand")) (Signal.value expanded))))
          ~accessibility_identifier:("properties.expand." ^ owner)
          ~on_press:(fun _ -> Signal.set expanded (not (Signal.sample (Signal.value expanded)))) []);
    ]))))))
