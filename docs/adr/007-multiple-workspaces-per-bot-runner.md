# ADR 007 · Multiple workspaces per Bot runner

- Status · Accepted
- Date · 2026-11-28

## Context

Bots belong to a Graph and can specify a repository. A paired runner currently
registers one repository and one local working directory. A single machine
with multiple checkouts otherwise needs multiple runner registrations and
listeners. A resumed Agent turn already depends on the original runner
identity and the repository saved on its thread. [Bots](005-mobile-bots.md)

## Decision

Keep a single runner identity and account WebSocket. Give that runner a local
map from repository names to working directories. A Bot thread uses the
repository captured at dispatch. The runner looks up that exact name before
starting the Agent. A Bot without a repository uses the explicitly configured
default directory. Missing matches stay in the queue for an eligible runner.

Register repository names and default workspace availability with the server.
Keep absolute paths on the device. The shared Worker and Node runtime uses the
registration for Agent discovery, wake notifications and claim eligibility.
Each claim also declares the workspaces available to the running process, so
a listener can accept only work it can route locally. PostgreSQL continues to
assign exclusive leases and serialize turns. One listener runs one turn at a time.

The CLI accepts repeated `--repo-workspace owner/repo=/path` options when
pairing. It also accepts the mappings at listener startup, so an existing
paired runner can add repositories without changing its identity. A runner
with an existing repository mapping keeps that mapping. Paths entered at
pairing or listener startup must resolve to directories. The Desktop listener
uses the same runtime and preserves its existing single-workspace setup.

## Rollout and verification

Apply the additive PostgreSQL migration to existing runner registrations.
Preserve existing single-repository configurations and thread bindings.
Resume existing threads using their original runner. Verify with mock Agents
that two repositories in separate Graphs wake the same listener and execute in
their own directories. Verify unconfigured repositories, an explicit default
directory, reconnect and legacy single-workspace registrations.
