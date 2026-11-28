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
   keep the runner ID and opaque provider session ID. Add a transport marker
   so existing CLI-bound conversations continue on their recorded backend and
   new ACP-bound conversations continue on ACP. A reply without an `@`
   continues the thread's primary Agent. Mentioning another configured Agent
   creates or resumes that Agent's own binding within the same Logseq thread.
4. On completion, commit the final reply once using the run ID and active
   lease. Atomically enqueue the next Agent in an ordered workflow on success.
   A missing session, a disconnected adapter after submission, or an expired
   execution lease puts the turn in an actionable state. Reconcile the original
   turn before retrying so workspace changes and usage are not duplicated.

The paired device continues to enforce account, repository and workspace access.
Resolve the working directory on that device and apply an execution policy that
enforces the workspace boundary for the chosen Agent. Use the Codex
workspace-write profile and require the Pi launcher to provide equivalent
local isolation. In the first release the runner cancels turns that ask for
interactive permissions and surfaces **Needs you** so the user can review the
task on the paired device. Store Agent credentials and local paths on that
host. Only share text and status
intended for the Bot thread. [ACP security considerations](https://agentclientprotocol.com/protocol/v1/security)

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
- The ACP client can receive text chunks and tool updates before completion.
  First validate delivery of the final reply and meaningful status changes.
  Then add bounded, coalesced previews of assistant text for active turns.
  Store the final reply as one ordered message and replace the preview using
  the same run ID. Keep tool logs and replayed history local. [ACP v1 prompt turns](https://agentclientprotocol.com/protocol/v1/prompt-turn)
- Preserve bounded runner claims for the first rollout, including the current
  idle backoff of up to 30 seconds. Measure queue to claim, claim to start,
  start to first text, completion to server commit, and commit to mobile
  visibility separately. ACP provides updates after execution starts. Any
  reduction in idle claim latency belongs in a separate runner wakeup change.
  Reuse the existing alarms and WebSocket hibernation for delivery.

## Rollout and acceptance

1. Exercise the shared runner with a deterministic ACP subprocess. Check
   initialization, capability checks, streamed text, cancellation, permission
   requests, disconnects, stale leases and duplicate completion.
2. Enable ACP for new Codex and Pi bindings on an opted-in staging runner.
   For each Agent, dispatch one benign task from the phone, receive the reply,
   and follow up in the same thread after restarting the runner. Test a
   Codex → Pi handoff in one Logseq thread. Check that a legacy thread still
   resumes with its original backend.
3. Verify phone reconnect, offline runners, workspace isolation, and both
   server entrypoints with fixtures. Use deterministic agents for repeatable
   tests and keep live Agent sessions to the staging acceptance checks.
