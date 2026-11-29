# ADR 006 · ACP for local Bot Agents

- Status · Accepted
- Date · 2026-11-28

## Context

The paired Logseq runner currently invokes Codex and Pi through separate CLI
adapters. Each adapter handles prompts, output and session continuation in its
own way. The runner receives a leased turn and submits the final reply after the
agent finishes. A phone may wait through the runner's idle claim interval, the
agent's execution, and reply sync. [Mobile Bots and task threads](005-mobile-bots.md)

## Decision

Use Agent Client Protocol (ACP) for the local connection between the Logseq
runner and **Codex and Pi**, the first supported Agents. Ship **ACP v1 over
stdio** as the common baseline. The upstream docs mark v1 as Latest and v2 as
Preview. Keep message decoding and turn completion inside a version-specific
adapter so we can evaluate v2 after both Agents pass compatibility checks. v1
completes a turn with the `session/prompt` response. v2 acknowledges prompt
acceptance separately and reports the foreground stop reason in an idle state
update. [ACP v1](https://agentclientprotocol.com/protocol/v1/overview) ·
[ACP v2](https://agentclientprotocol.com/protocol/v2/overview)

| Agent | First integration |
| --- | --- |
| Codex | Use a pinned `@agentclientprotocol/codex-acp` release backed by the Codex App Server. Verify the ChatGPT sign-in path and the configured workspace permission profile. [Codex ACP adapter](https://github.com/agentclientprotocol/codex-acp) |
| Pi | Start with the `pi-acp` adapter listed for Pi, backed by Pi's local RPC mode. Verify `session/load` after runner restart using the pinned adapter and Pi versions. [Pi ACP adapter](https://github.com/svkozak/pi-acp) |

Pin and verify both adapter versions before making them available. Installation
and authentication happen during local setup. The desktop listener and the CLI
listener use the same ACP client and pairing behavior. Enable ACP on the
execution host with explicit paths to trusted adapter launchers. Agent
availability in **Bot Settings** and the `@` menu still comes from the paired
runner for the Bot's repository. The existing **Refresh agents** control
reloads that list.

## Execution and continuation

1. Logseq routes the turn through the existing PostgreSQL queue and gives a
   compatible paired device an exclusive lease. Hosted Cloudflare Worker and
   self-hosted Node deployments use the same queue and runner contract.
2. The runner initializes the adapter and checks its version and capabilities.
   It acknowledges the lease before sending a prompt. An unbound Agent starts
   with `session/new`. A returning Agent uses its active session or loads the
   saved session with `session/load` when the adapter advertises `loadSession`.
   The runner reuses the configured working directory and treats history replay
   as local session state. [ACP v1 session setup](https://agentclientprotocol.com/protocol/v1/session-setup)
3. Use the existing per-thread, per-Agent binding in `bot_thread_agents` to
   keep the runner ID and opaque provider session ID. ACP-bound conversations
   continue on ACP. A Codex runner advertising ACP loads the original Codex
   session even when the CLI created it, then records the ACP binding when it
   completes the turn. A load failure surfaces the turn for review. A reply
   without an `@` continues the thread's primary Agent. Mentioning another
   configured Agent creates or resumes its binding in the same Logseq thread.
4. On completion, commit the final reply once using the run ID and active
   lease. Atomically enqueue the next Agent in an ordered workflow on success.
   A missing session, a disconnected adapter after submission, or an expired
   execution lease puts the turn in an actionable state. Reconcile the original
   turn before retrying so workspace changes and usage are not duplicated.

The paired runner claims work for the Bot owner and resolves the configured
working directory locally. It defaults to bypass permissions. Codex runs in
full-access mode on ACP and CLI, and the runner grants unambiguous ACP
one-time tool approvals locally. Pi runs with the permissions of its configured
launcher. Extension choices still require explicit input.

Set `LOGSEQ_BOTS_LOCAL_AGENT_PERMISSIONS=prompt` on the runner to use the Codex
workspace-write profile and forward ACP tool approvals to the Bot owner in the
thread. An approval requires a matching live runner lease and expires after 60
seconds. When the adapter lacks a one-time approval option or the request
times out, the runner cancels the turn and surfaces **Needs you**. Store Agent
credentials and local paths on the paired device. [ACP security considerations](https://agentclientprotocol.com/protocol/v1/security)

Devin and Cursor remain on their vendor Cloud APIs and use the same Logseq
threads and workflow scheduler. Evaluate a cloud ACP adapter separately when a
provider exposes a usable, documented ACP endpoint. [Devin API](https://docs.devin.ai/api-reference/overview) ·
[Cursor Cloud Agents API](https://prod.cursor.com/docs/cloud-agent/api/endpoints)

## Mobile updates and resource use

- Keep **Queued**, **Working**, **Needs you**, and the final reply in the
  existing Session UI. Publish committed state through the existing account
  WebSocket and read updates into SQLite with the existing cursor. Reconnect
  recovery reads the durable result. The phone shares its Graph and Bots
  connection as in ADR 005.
- Publish bounded, coalesced previews of assistant text and coarse tool status
  directly on the account WebSocket. They live in memory, require no alarm, and
  are discarded when the thread closes or the final reply arrives. PostgreSQL
  and SQLite store complete messages. Use the run ID to replace its preview
  with the final reply. Keep tool logs and replayed history local. [ACP v1 prompt turns](https://agentclientprotocol.com/protocol/v1/prompt-turn)
- Wake paired runners through the existing account WebSocket as described in
  ADR 005. Measure queue to claim, claim to start, start to first text,
  completion to server commit, and commit to mobile visibility separately.
  ACP provides updates after execution starts. Reuse the existing alarms and
  WebSocket hibernation for delivery.

## Rollout and acceptance

1. Exercise the shared runner with a deterministic ACP subprocess. Check
   initialization, capability checks, streamed text, cancellation, permission
   requests, disconnects, stale leases and duplicate completion.
2. Enable ACP for new Codex and Pi bindings on an opted-in staging runner.
   For each Agent, dispatch one benign task from the phone, receive the reply,
   and follow up in the same thread after restarting the runner. Test a
   Codex → Pi handoff in one Logseq thread. Check that a CLI-created Codex
   session keeps its original ID when resumed through ACP.
3. Verify phone reconnect, offline runners, workspace isolation, and both
   server entrypoints with fixtures. Use deterministic agents for repeatable
   tests and keep live Agent sessions to the staging acceptance checks.
