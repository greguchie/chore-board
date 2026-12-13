# Phase 4 summary: real-time, caching and push

**Dates:** 2 Nov – 13 Dec 2026 · **PRs:** #33–#42 (10 PRs) · **Size:** 60 files, about 4,100 lines added

Phase 4 turned Chore Board from a request/response CRUD app into a live, multi-user
product. Changes appear on everyone's screen within a moment, you can see who
else is looking at a board, and assignees get a push notification that opens
straight to their task. Along the way the backend got production basics:
structured logs, a dependency-aware health check, and a cache that can't take the
API down with it.

## What was achieved

| Step | PR | What shipped |
|------|----|--------------|
| 0 | #33 | Bundle IDs cleaned up to `com.greguchie.ChoreBoard*` |
| 1 | #34 | **Structured logging** with pino: a request ID on every request (`X-Request-Id`, also in 500 bodies), 4xx → warn and 5xx → error, secrets redacted |
| 2 | #35 | **Redis** connection; `/health` checks PostgreSQL and Redis in parallel and returns **503 "degraded"** instead of a generic 500 |
| 3 | #36 | **Cache-aside** for task lists (60 s TTL, `X-Cache: HIT/MISS/BYPASS`), invalidated on every write path; **fails open**, so a Redis outage costs ~25 ms instead of a 24 s hang |
| 4 | #37 | **Authenticated WebSocket server** at `/ws`: the token is checked before the upgrade, close code 4001 at token expiry, zod-validated messages, membership-checked subscriptions, 30 s heartbeat, message and subscription limits |
| 5 | #38 | **Live board events via Redis pub/sub**, so a write on one API instance reaches sockets on every instance; removed members and deleted boards are unsubscribed by the server |
| 6 | #39 | **iOS real-time client**: one shared socket, an `AsyncStream` per board screen, refresh-and-reconnect on 4001, exponential backoff with jitter, a REST resync after every reconnect, idempotent merging (newer `updatedAt` wins) into the SwiftData cache |
| 7 | #40 | **Presence ("Here now")** in a Redis sorted set per board with expiring entries, so a crashed server's users age out; full-snapshot `presence.changed` events; `GET /boards/:id/presence` |
| 8 | #41 | **Push notifications** for assignees: device registration API, APNs sender (HTTP/2 + ES256 provider JWT), a Simulator driver, dead-token pruning; on iOS, permission after login and a tap that opens the task (cold launch included) |
| 9 | #42 | **Docs**: OpenAPI 2.2.0 (`Health`, the `/ws` handshake, WebSocket message schemas) and [`docs/realtime.md`](realtime.md), all validated against live server output |

**Quality bar across the phase**
- iOS unit tests: 78 → **117**.
- Newman API tests: 80 requests / 145 assertions → **87 / 154**, 0 failures.
- Every feature PR includes its own end-to-end check script and was verified on the iOS Simulator where it has UI.
- `tsc` strict is clean and Redocly is valid throughout.

## Job-description skills, mapped to where they were used

| Skill | Where it was demonstrated |
|-------|---------------------------|
| **Swift, SwiftUI, MVVM** | Step 6 (`RealtimeClient`, `TasksViewModel.apply`), Step 7 ("Here now" row), Step 8 (`PushCoordinator`, task route from a notification) |
| **Swift concurrency** (async/await, `AsyncStream`, MainActor isolation) | Step 6: an `AsyncStream` per screen with cancellation cleanup, reconnect loop with backoff, MainActor isolation. Step 8: async permission and registration |
| **UIKit interop** | Step 8: `@UIApplicationDelegateAdaptor` and `UNUserNotificationCenterDelegate`, kept thin over a testable coordinator |
| **Offline and local persistence** | Step 6: live events merged into the SwiftData cache |
| **REST API design** (Node, TypeScript, Express) | Steps 2, 7, 8: `/health`, `/presence`, `/devices` (idempotent upsert, delete-own-only, uniform 204s) |
| **Real-time systems** (WebSockets) | Steps 4–7: authenticated upgrade, protocol design, close codes, heartbeats, fan-out, presence |
| **Caching and Redis** | Step 3 cache-aside and invalidation, Step 5 pub/sub, Step 7 sorted sets with TTL scores |
| **Scalability and distributed systems** | Step 5: stateless instances coordinating over pub/sub. Step 7: presence that tolerates instance crashes |
| **SQL and PostgreSQL** | Step 8: `device_tokens` migration, `ON CONFLICT` upsert, PostgreSQL 18 `RETURNING old.*` to detect assignee changes atomically |
| **Push notifications (APNs)** | Step 8: token-based auth (ES256 JWT), HTTP/2, error handling (410, BadDeviceToken, ExpiredProviderToken), deep-link payloads |
| **Security** | Step 4: tokens in headers, never URLs; no board-existence leaks. Step 8: notification taps can't trigger invites; no tokens or message text in logs; config refuses unsafe combinations |
| **Observability and reliability** | Steps 1–3: request IDs, structured levels, 503 health, fail-open cache |
| **Testing** | XCTest/Swift Testing (fakes for sockets, tokens, devices), Newman, end-to-end scripts, a fake APNs server, schema validation of live traffic (Step 9) |
| **API documentation** | Step 9: OpenAPI 2.2.0 with Redocly lint, the protocol guide, an architecture diagram |
| **Professional workflow** | One ticket, branch and squash-merged PR per step, PR descriptions with what/why/how verified |

## Three interview talking points

**1. "How do live updates work across several servers?"**
A REST write commits to PostgreSQL first, then publishes one event to a Redis
pub/sub channel. Every API instance subscribes and forwards the event to its own
sockets for that board, so the servers stay stateless and you can add more behind
a load balancer. The interesting part is the tradeoff. Pub/sub is at most once
with no replay, so instead of pretending delivery is reliable, the client handles
it: after any reconnect it reloads the board over REST, and it applies events
idempotently (the newer `updatedAt` wins), so duplicates and its own echoes are
harmless. If replay were ever needed, Redis Streams with a last-seen id is the
next step. *(Steps 5, 6, 9)*

**2. "Tell me about a failure mode you designed for."**
Presence. A naive "online users" set breaks when a server crashes, because
nobody removes its users and they look online forever. I stored each connection
in a Redis sorted set whose score is an expiry time, refreshed by the 30-second
heartbeat. If an instance dies, its entries age out within 90 seconds and the
sweep announces it. Similar thinking applied to the cache: the Redis client
fails fast, so an outage costs 25 ms per request instead of a 24-second hang,
and `/health` reports 503 so a load balancer can react. *(Steps 2, 3, 7)*

**3. "How did you build push notifications without a paid Apple account?"**
I put the sender behind an interface with three drivers: log, Simulator
(`xcrun simctl push`) and real APNs. The APNs driver signs ES256 provider tokens,
reuses one HTTP/2 connection, and prunes dead device tokens. I verified it against
a local fake APNs server that checks the JWT signature and returns Apple's real
error codes. The Simulator driver gave me a true end-to-end demo: another user
assigns a task, the banner appears, and tapping it cold-launches the app into
that task. On iOS, all the logic sits in a plain `PushCoordinator` that's unit
tested, with only a thin `AppDelegate` touching UIKit. One security detail: a
notification can only navigate, never accept an invite, so a crafted push can't
make you join a board. *(Step 8)*

## Resume bullets

- Built real-time collaboration for a SwiftUI + Node.js/TypeScript task app:
  authenticated WebSockets, fanned out across stateless API instances with Redis
  pub/sub, and an iOS client with token-refresh reconnects, exponential backoff
  and idempotent event merging into a SwiftData cache.
- Designed crash-tolerant presence ("who's viewing") with Redis sorted sets and
  heartbeat-refreshed TTLs, so a failed server's users clear within 90 seconds.
- Implemented APNs push with HTTP/2 and ES256 provider tokens, plus deep-link
  routing in SwiftUI. Verified it against a fake APNs server and end to end on the
  iOS Simulator.
- Cut API latency during cache outages from 24 s to 25 ms with fail-open Redis
  cache-aside, and added request-ID structured logging and dependency-aware health
  checks (503 when degraded).
- Documented the REST and WebSocket APIs in OpenAPI 2.2.0 and validated the docs
  against live server traffic. Grew automated tests to 117 iOS unit tests and 154
  API assertions, with zero failures across 10 reviewed PRs.

## Carried into the next phases

- Real APNs delivery and Sign in with Apple wait for the paid Apple Developer
  account. The code path is already tested against the fake server.
- No graceful shutdown yet: a deploy drops sockets without a close frame, and
  clients just reconnect. Worth adding with the Docker and deploy work in Phase 6.
- No CI yet, so PR checks are run by hand. GitHub Actions arrives in Phase 6.
