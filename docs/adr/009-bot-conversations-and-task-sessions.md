# ADR 009 · Bot conversations and task sessions

- Status · Accepted
- Date · 2026-11-29

## Context

In [ADR 005](005-mobile-bots.md), a manual send needs an explicit Agent to
create a task Session. Most other messages in the Bot's main chat are saved
without a reply, even when the Bot has a Default Agent. People expect to open
a Bot, type a question, and keep talking in the same place.

Grok Bot lets people message a Bot directly, mention another Bot when needed,
and reply in a thread about a particular result or approval.
[Grok Bot messaging](https://docs.x.ai/grok-bot/chat-and-collaboration) ·
[Grok Bot on mobile](https://docs.x.ai/grok-bot/mobile)

Devin Bots give each Bot a persistent chat for instructions and reports.
Individual tasks run in child Sessions that can be tracked independently.
[Devin Bots](https://docs.devin.ai/work-with-devin/bots)

## Decision

Each Logseq Bot has one persistent main conversation. A normal send uses the
Bot's Default Agent and shows the reply inline, with streaming when the
Agent provides partial output. The first send lazily opens
the Agent's conversation context. Later sends reuse that context as long as
the Agent and repository are the same. The composer shows the current
recipient. If the Default Agent is missing or unconfigured, the send shows
an actionable state and keeps the draft available. A configured local Agent
whose runner is offline waits in the existing queue and shows that state
inline.

People can start an independent task with **New task** in the Bot header or
by mentioning an Agent in the main composer. **New task** preselects the
Default Agent and allows changing it before sending. An explicit task creates
one visible Session. The main chat shows its entry and latest status, and
the **Sessions** list shows its full Thread. Within that Thread, a plain
reply continues its primary Agent. Mentions inside it continue or add an
Agent to that same Thread. Multiple mentions keep their existing ordered
workflow behavior. An explicit Bot mention keeps the existing Bot handoff.

For example, “为什么 Android 上键盘收起后会闪一下？” and “那 iOS 呢？”
get inline replies from the same Default Agent context. “@Codex 修复 Android
键盘动画” opens a task Thread. “顺手加个回归测试” inside that Thread continues
the task. The main conversation remains available while the task runs.

**Start fresh** starts a new Agent context on the next plain send and leaves
the chat history scrollable. Changing the Default Agent or repository also
starts a fresh context on the next send. Work already accepted retains its
original Agent and repository. A busy or lost upstream context shows what
the user can do next. An ambiguous provider result requires reconciliation
before any retry.

V1 routes ordinary messages directly to the Default Agent and uses explicit
UI actions and mentions as task triggers. The Default Agent can answer or use
the tools already permitted for the turn. Reusing its context lets short
follow-ups share history, while each task keeps its own progress, approvals,
outputs, and provider binding.

## Automations

An explicit recurrence request in the main chat, such as “每周一上午 9 点汇总
Logseq 新开的 issues”, returns a review card with an editable proposal.
Review shows the task, schedule, time zone, and effective Agent.
The Bot owner can also use **Bot Settings → Automations → Add automation**
to open the same form. For v1, the form supports the existing weekly
scheduler. Saving enables the rule and schedules the next occurrence.
**Run now** starts an immediate occurrence.

Each occurrence uses a task Session and posts a summary with a link back
to its Thread in the main chat. The existing reuse setting can continue an
Automation's previous task Thread. A scheduled run uses the Automation's
Agent override or the Bot's Default Agent at run time. People can quote a
report in the main chat to discuss it, or open the run's Thread to continue it.

Grok Bot also supports creating routines from chat or the profile and
reviewing results in the conversation. Devin Bots surface schedules and
approvals in the Bot's chat and settings.
[Grok Bot routines](https://docs.x.ai/grok-bot/skills-routines-and-automations) ·
[Devin Bot automations](https://docs.devin.ai/work-with-devin/bots#automations)

## Storage and routing

- Extend PostgreSQL `sessions` with a kind of `task` or `conversation`, an
  actor for conversation sessions, and a closed timestamp for those contexts.
  Existing Sessions are tasks. A partial unique index allows one open
  conversation context per Bot and actor. In the send transaction, serialize
  against the Bot row, check the client message ID for replay, then reuse or
  create the open context and enqueue the turn once. Keep the existing
  `bot_thread_agents` bindings and queue lease semantics.
- Keep main-chat user messages and final replies in the existing main
  timeline (`messages.session_id IS NULL`). Relate each turn to its
  conversation context through `bot_runs.session_id` and the existing
  `in_reply_to` field. Task messages still use their task Session ID.
  A normal send returns the run ID and main-chat status for optimistic UI
  and refresh. The Sessions list and task detail endpoints expose task
  Sessions only. The main chat uses its existing message cursor and SQLite
  cache. Each user message and final reply has one canonical row.
- Resolve the route on the server. An explicit **New task**, Agent selection,
  or Bot handoff retains its declared target. For a plain main-chat message,
  handle a valid Automation request before choosing the Default Agent.
  The client marks ordinary chat sends so older clients that only save
  unaddressed notes keep their existing behavior.
  Task-Thread messages continue that Thread. Keep status lookups behind
  explicit commands or the existing Sessions UI so a word such as “status”
  inside a question does not take over the send.
- Authorize the Graph and selected Agent at dispatch. For a shared Bot,
  reuse provider context only within the sending actor's scope. A member
  may use a configured provider authorized by the existing Graph policy.
  Paired runners execute their owners' jobs. When a provider needs context
  supplied by Logseq, include a bounded excerpt from the same actor and
  context, along with anything the sender explicitly quotes from the chat.
- Send queued, working, needs-input and final status to the main chat using
  the existing account WebSocket. Attach the preview to the initiating
  message by run ID and replace it when its final reply syncs. The existing
  Tailscale transport may carry the same preview for an eligible paired
  runner. Streamed text is transient. PostgreSQL and SQLite store complete
  messages. Cloudflare Worker and Node use the same routing and runner
  logic, with no additional polling, alarm or socket per Bot.
- ACP chunks with the same provider message ID append to one bubble. A new
  provider message starts a new bubble. Store the completed parts together
  in the same turn settlement so retries cannot duplicate them.

## Verification

Use mock Agents first. Verify that two plain sends reuse one provider
context and leave **Sessions** empty, including simultaneous sends and
outbox replay. Verify that **New task** and mentions create independent
Threads and that a Thread follow-up resumes its original Agent. Check that
resetting the context, changing the Default Agent, a blocked provider, and
two actors in a shared Bot each produce the expected routing and UI state.
Verify that a schedule proposal makes no Agent call, an occurrence posts
a single summary, and reconnect replaces the stream preview with the one
durable reply in the main chat. Run the suite through both server entrypoints.
