# ADR 008 · Direct Bot runner updates over Tailscale

Status: Accepted for an opt-in pilot

## Context

Local Codex and Pi runs currently travel through the Logseq queue, an account
WebSocket wakeup and a lease claim. Their live previews travel back through
the account WebSocket. The extra relay affects time to first feedback,
especially away from the server region. Phones and workstations on the same
Tailscale network can use a private transport for interactive turns.

## Decision

Keep PostgreSQL authoritative for Bots, sessions, messages, queued turns,
leases, approvals and the final result. An HTTP send creates the message and
queued turn in one transaction. A local connection may wake the paired runner
after this commit. That runner uses the same claim and lease endpoints as
today. Automations and background turns continue to use account WebSocket
wakeups. A failed direct connection needs no replay, retry dispatch or new
Cloudflare alarm.

1. Start a paired runner with `--tailnet-url https://<device>.<tailnet>.ts.net:<port>`.
   The runner listens on `127.0.0.1:47343` by default and registers that HTTPS
   origin with Logseq. Configure a private Tailscale Serve proxy for that port.
   The phone and computer use their installed Tailscale clients. MagicDNS,
   HTTPS certificates and access to the port must already be available.
   A dedicated port lets this coexist with existing Serve mappings.
   [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)

   ```sh
   tailscale serve --bg --https=8443 http://127.0.0.1:47343
   logseq agent runner listen --tailnet-url "https://<device>.<tailnet>.ts.net:8443"
   ```
2. An opted-in send and a refresh of the open thread can receive a signed,
   short-lived ticket for the active turn and a compatible owner's runner.
   Graph membership and ownership are checked by the existing authenticated
   request. A ticket grants only a wakeup and subscription for one run. The
   phone sends it in the authorization header over WSS. The runner validates
   the ticket using a derived key from its pairing credential. The public API
   validates the HTTPS origin format, and the phone does not forward account
   credentials or follow redirects.
3. The runner streams bounded, coalesced previews over the private connection.
   Both transports use the same incremental revision per turn so delayed
   account frames cannot undo newer direct output. Preview text lives in
   memory. Completed replies still arrive through the normal ordered sync.
   The account socket stays active for Graph sync, fallback and other viewers.
   Tailscale may establish a peer-to-peer path or relay encrypted traffic.
   [Connection types](https://tailscale.com/docs/reference/connection-types)

An unavailable runner, tailnet, certificate or route leaves the ordinary
account connection in charge. The app keeps at most one direct socket and
drops it when the user leaves the conversation or the conversation settles.
PostgreSQL holds the remote endpoint as pairing metadata. Tickets and partial
text are excluded from both PostgreSQL and SQLite.

## Verification

Use an isolated Linux VM and an isolated tailnet with deterministic mock ACP
adapters. Verify a valid ticket reaches the runner over the private network,
stale or forged tickets fail, the runner claims from PostgreSQL, previews
arrive before the completed reply, and both follow-ups and fallback preserve
one durable thread. Test the Worker and Node paths with the shared runtime.

The pilot fixture runs the Logseq Node service, PostgreSQL, a paired mock ACP
runner and two isolated Tailscale nodes in a Linux Lima VM. The receiver uses
a kernel TUN route. The fixture terminates TLS with a private CA on the runner
side of the Tailscale TCP hop. The host's Tailscale configuration is separate
from the fixture.
