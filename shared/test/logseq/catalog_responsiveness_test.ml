open Test_util
module J = Yojson.Basic
module Ds = Datascript
module Q = Query_block_test
module R = Result_view_test
let member = Q.member
let result response = check_eq ~msg:(J.to_string response) (member "ok" response) (`Bool true); member "result" response

let graph_catalog_network_is_prepared_without_sending () =
  let sent = ref false in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    send = (fun _ -> sent := true; Error "The UI must not wait for the network") } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com","token":"test-token","graphId":""}|}));
  let prepared = result (Rpc_test.dispatch_json session "prepareGraphCatalog" "{}") in
  check (not !sent);
  check_eq (member "url" (member "request" prepared)) (`String "https://example.com/graphs");
  let completed = result (Rpc_test.dispatch_json session "completeGraphCatalog" (J.to_string (`Assoc [
    "baseUrl", `String "https://example.com"; "token", `String "test-token";
    "status", `Int 200; "body", `String {|{"graphs":[{"graph-id":"remote","graph-name":"Remote","graph-ready-for-use?":true}]}|} ]))) in
  check (not !sent);
  check_eq (List.length (Q.items "graphs" completed)) 1;
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://other.test","token":"new-token","graphId":""}|}));
  let stale = Rpc_test.dispatch_json session "completeGraphCatalog" (J.to_string (`Assoc [
    "baseUrl", `String "https://example.com"; "token", `String "test-token";
    "status", `Int 200; "body", `String "[]"])) in
  check_eq ~msg:"A late response cannot replace a different account's graph catalog" (member "ok" stale) (`Bool false)

let refresh_with_catalog_responses responses =
  let attempts = ref 0 in
  let remaining = ref responses in
  let session = Rpc_session.create_session { Rpc_session.default_options with
    send = (fun _ ->
      incr attempts;
      match !remaining with
      | response :: rest -> remaining := rest; response
      | [] -> Error "unexpected graph catalog request") } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com","token":"test-token","graphId":""}|}));
  Rpc_test.dispatch_json session "refresh" "", attempts

let initial_catalog_refresh_retries_once_only_for_transient_failures () =
  let transient, transient_attempts = refresh_with_catalog_responses [
    Ok (Api.response 503 "unavailable");
    Ok (Api.response 200 Rpc_test.encrypted_graph_catalog) ] in
  let completed = result transient in
  check_eq !transient_attempts 2;
  let graphs = Q.items "graphs" completed in
  check_eq (List.length graphs) 1;
  check_eq (member "id" (List.hd graphs)) (`String "encrypted-1");
  check_eq (member "isEncrypted" (List.hd graphs)) (`Bool true);
  let persistent, persistent_attempts = refresh_with_catalog_responses [
    Error "offline"; Error "offline" ] in
  check_eq !persistent_attempts 2;
  check_eq (member "ok" persistent) (`Bool false);
  let unauthorized, unauthorized_attempts = refresh_with_catalog_responses [
    Ok (Api.response 401 "unauthorized") ] in
  check_eq !unauthorized_attempts 1;
  check_eq (member "ok" unauthorized) (`Bool false)

let remote_deletion_only_targets_a_managed_graph () =
  let session = Rpc_session.create_session { Rpc_session.default_options with
    load_graph_catalog = Some (fun () -> Some
      {|{"graphs":[{"graph-id":"owned","role":"manager"},{"graph-id":"shared","role":"member"}]}|}) } in
  ignore (result (Rpc_test.dispatch_json session "configure"
    {|{"baseUrl":"https://example.com/api","token":"test-token","graphId":""}|}));
  let prepare id = Rpc_test.dispatch_json session "prepareGraphDeletion"
    (J.to_string (`Assoc ["graphId", `String id])) in
  check_eq (member "ok" (prepare "shared")) (`Bool false);
  let request = member "request" (result (prepare "owned")) in
  check_eq (member "method" request) (`String "DELETE");
  check_eq (member "url" request) (`String "https://example.com/graphs/owned")

let deleting_selected_remote_preserves_download () =
  let saved = ref {|{"graphs":[{"graph-id":"owned","graph-name":"Trip","graph-ready-for-use?":true,"graph-e2ee?":false,"role":"manager"}]}|} in
  let restore () =
    let session = Rpc_session.create_session { Rpc_session.default_options with
      load_graph_catalog = Some (fun () -> Some !saved);
      save_graph_catalog = Some (fun body -> saved := body) } in
    let call = Rpc_test.dispatch_json session in
    let snapshot = result (call "configure"
      {|{"baseUrl":"https://example.com","token":"test","graphId":"owned"}|}) in
    call, snapshot in
  let call, _ = restore () in
  let prepare = {|{"graphId":"owned"}|} in
  ignore (result (call "prepareGraphDeletion" prepare));
  ignore (result (call "completeGraphCatalog"
    {|{"baseUrl":"https://example.com","token":"test","deletedGraphId":"owned","keepLocal":true,"status":204}|}));
  ignore (result (call "completeGraphCatalog"
    {|{"baseUrl":"https://example.com","token":"test","status":200,"body":"{\"graphs\":[]}"}|}));
  let call, snapshot = restore () in
  check_eq (List.map (member "name") (Q.items "graphs" snapshot)) [`String "Trip"];
  check_eq (member "ok" (call "prepareGraphDeletion" prepare)) (`Bool false);
  check_eq (member "ok" (call "beginSyncTransport" "{}")) (`Bool false)

let cases =
  [
    case "remote deletion keeps the selected local graph offline" deleting_selected_remote_preserves_download;
    case "remote deletion only targets a managed graph" remote_deletion_only_targets_a_managed_graph;
    case "catalog responsiveness" graph_catalog_network_is_prepared_without_sending;
    case "initial catalog refresh retries once only for transient failures"
      initial_catalog_refresh_retries_once_only_for_transient_failures;
  ]
