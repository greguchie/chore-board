# Design decisions

Why Chore Board is built the way it is. Each record says what problem it solved, what was chosen, what was rejected and what the choice costs. Records are short on purpose: the code and the linked docs have the detail.

| # | Decision | Area |
|---|---|---|
| 1 | [PostgreSQL is the source of truth; Redis only holds data that can be rebuilt](#1-postgresql-is-the-source-of-truth-redis-only-holds-data-that-can-be-rebuilt) | Data |
| 2 | [Cache-aside for task lists, cleared on every write, failing open](#2-cache-aside-for-task-lists-cleared-on-every-write-failing-open) | Data |
| 3 | [Plain WebSockets plus Redis pub/sub for live updates](#3-plain-websockets-plus-redis-pubsub-for-live-updates) | Real-time |
| 4 | [At-most-once events; clients make up for gaps](#4-at-most-once-events-clients-make-up-for-gaps) | Real-time |
| 5 | [Presence as a Redis sorted set scored by expiry](#5-presence-as-a-redis-sorted-set-scored-by-expiry) | Real-time |
| 6 | [Short-lived access JWTs plus rotating refresh tokens](#6-short-lived-access-jwts-plus-rotating-refresh-tokens) | Security |
| 7 | [Never confirm what a caller isn't allowed to know](#7-never-confirm-what-a-caller-isnt-allowed-to-know) | Security |
| 8 | [The server decides who has Premium](#8-the-server-decides-who-has-premium) | Payments |
| 9 | [Push behind a driver interface](#9-push-behind-a-driver-interface) | Push |
| 10 | [iOS: MVVM with async/await, SwiftData as a read cache only](#10-ios-mvvm-with-asyncawait-swiftdata-as-a-read-cache-only) | iOS |
| 11 | [Analytics behind a protocol, with Firebase in one file](#11-analytics-behind-a-protocol-with-firebase-in-one-file) | iOS |
| 12 | [Tests run against real Postgres and Redis](#12-tests-run-against-real-postgres-and-redis) | Testing |
| 13 | [Railway, configured as code, deploying only green commits](#13-railway-configured-as-code-deploying-only-green-commits) | DevOps |
| 14 | [Shut down cleanly on SIGTERM](#14-shut-down-cleanly-on-sigterm) | DevOps |

---

## 1. PostgreSQL is the source of truth; Redis only holds data that can be rebuilt

**Problem.** The app needs durable data (users, boards, tasks, subscriptions) and fast, short-lived data (cached lists, live events, who is online).

**Decision.** Everything that matters is written to PostgreSQL in a transaction. Redis holds only things that can be lost and rebuilt: the task-list cache, the pub/sub channel for live events and presence. If Redis is wiped, users see slower responses and a gap in live updates, never lost data. `/health` reports Redis separately and returns 503 "degraded" when either store is down ([`src/app.ts`](../src/app.ts)).

**Rejected.**
- *A document store (MongoDB).* Boards, members and tasks are relational: roles, foreign keys and "delete a board, delete its tasks" are exactly what SQL constraints are for.
- *Keeping state in API memory.* It breaks as soon as there are two API instances, and every deploy would wipe it.

**Cost.** Two stores to run and monitor. Railway's free plan allows three services, and these two plus the API use all three.

## 2. Cache-aside for task lists, cleared on every write, failing open

**Problem.** Opening a board reads its whole task list, and that is the most frequent request.

**Decision.** Cache-aside in [`src/cache.ts`](../src/cache.ts): read Redis first, fall back to Postgres and store the result for 60 seconds. Every task write deletes the board's key *before* the live event is published, so a client that refetches on an event never gets the old list. An `X-Cache: HIT|MISS` header makes the behaviour visible in tests. If Redis errors, the request goes straight to Postgres ("fail open") and the error is logged.

**Rejected.**
- *Write-through (update the cached list on each write).* More code paths that can disagree with the database, for a list that is cheap to rebuild.
- *Failing closed when Redis is down.* A cache outage would become a full outage.

**Cost.** For up to 60 seconds after a failed delete, a reader can see a stale list. The TTL bounds it, and live events usually correct the screen sooner.

## 3. Plain WebSockets plus Redis pub/sub for live updates

**Problem.** When someone changes a task, everyone viewing that board should see it within a second, even when they are connected to different API instances.

**Decision.** One `ws` WebSocket server at `/ws`. The access token is checked during the HTTP upgrade, before a socket exists, and the connection closes with code 4001 when the token expires. Clients subscribe per board, and membership is checked again on each subscribe. Writes publish one event to a single Redis channel, and every instance forwards it to its own subscribers. Details: [`docs/realtime.md`](realtime.md).

**Rejected.**
- *Socket.IO.* Its own protocol needs its client library, and the iOS app would need a third-party package for something `URLSessionWebSocketTask` does natively.
- *Server-Sent Events.* One-way only, and the client must send subscribe and unsubscribe messages.
- *Polling.* Simple, but either slow or wasteful, and it doesn't support presence.

**Cost.** Reconnects, heartbeats and backoff had to be written by hand on both sides (`RealtimeClient.swift`, `src/realtime/server.ts`).

## 4. At-most-once events; clients make up for gaps

**Problem.** Redis pub/sub doesn't store messages. A client that is offline for a moment misses events.

**Decision.** Accept at-most-once delivery and make the client resilient instead of making delivery guaranteed. After every reconnect the iOS app reloads the board (`.resync`). Events carry the full task, and `TasksViewModel.apply` merges them idempotently: an event is applied only if its `updatedAt` is not older than what is on screen, so duplicates and the sender's own echo do no harm.

**Rejected.**
- *Redis Streams or a message queue with replay.* Replay per client means tracking offsets, which is a lot of machinery for a task board where "reload the list" is cheap and always correct.

**Cost.** A reconnect costs one extra list request. Event order between different tasks isn't guaranteed, which doesn't matter because each task is merged on its own.

## 5. Presence as a Redis sorted set scored by expiry

**Problem.** "Here now" must be right even when an API instance crashes without saying goodbye.

**Decision.** One sorted set per board ([`src/realtime/presence.ts`](../src/realtime/presence.ts)). Each member is `userId:connectionId` with an expiry time as its score. The 30-second heartbeat pushes the expiry 90 seconds ahead. On each heartbeat every instance also removes expired entries from its boards and announces the new list, so a crashed instance's users drop out within about 90 seconds. Announcements carry the full list, not a diff, so one missed event fixes itself on the next. A per-connection id means a second device doesn't log out the first.

**Rejected.**
- *One key per user with a TTL.* Redis doesn't announce key expiry reliably (keyspace notifications are fire-and-forget), and listing a board's users would need a scan.
- *In-memory presence.* Wrong as soon as there are two instances.

**Cost.** Up to 90 seconds of "ghost" presence after a crash.

## 6. Short-lived access JWTs plus rotating refresh tokens

**Problem.** Stay logged in on a phone for weeks without a stolen token being useful for weeks.

**Decision.** A 15-minute HS256 access JWT, made with `jose` and checking issuer, audience and algorithm, sent on every request. Plus a 30-day random refresh token, of which only a SHA-256 hash is stored ([`src/tokens.ts`](../src/tokens.ts)). Each refresh issues a new token and retires the old one. Each login starts a token *family*. If a retired token is presented again, someone has a copy, so the whole family is revoked and the event is logged ([`src/routes/auth.ts`](../src/routes/auth.ts)). Passwords use scrypt with a per-user salt and a constant-time compare. On iOS the tokens live in the Keychain, and the API client refreshes once on a 401 and retries.

**Rejected.**
- *One long-lived JWT.* It can't be revoked before it expires.
- *Server sessions looked up on every request.* A database or Redis read on every call, and the WebSocket handshake would need the same lookup.

**Cost.** Logging out doesn't stop an access token that was already issued: it stays valid for up to 15 minutes.

## 7. Never confirm what a caller isn't allowed to know

**Problem.** Error responses can leak information: which emails have accounts, and which board ids exist.

**Decision.**
- **Login:** a wrong email and a wrong password give the same 401 "Invalid email or password". An unknown email is still checked against a dummy scrypt hash, so the response time doesn't reveal it either.
- **Boards:** non-members get **404, not 403**, for every board route ([`src/middleware/auth.ts`](../src/middleware/auth.ts)). Roles (owner, admin, member) are checked only after membership.
- **Push taps and deep links:** the iOS app follows only board and task links from a notification, never invite links, so a push can't make you join a board.

**Rejected.** Friendlier, specific messages ("No account with that email"). They help users slightly and help attackers a lot.

**Cost.** Slightly vaguer errors. The full threat review is in [`SECURITY.md`](../SECURITY.md).

## 8. The server decides who has Premium

**Problem.** A paid feature (more than 3 boards) can't rely on the phone saying "I paid".

**Decision.** The app buys with StoreKit 2 and sends the signed transaction (JWS) to `POST /subscriptions`. The server checks the certificate chain against pinned Apple roots, the ES256 signature, the bundle id and the environment. It also checks that `appAccountToken` matches the logged-in user, so a receipt can't be shared between accounts. App Store server notifications keep renewals and refunds up to date. The app finishes a transaction only after the server has recorded it, so a failed upload is retried rather than lost. Limits are enforced in `POST /boards` under a per-user row lock, so parallel requests can't overshoot. A downgrade never deletes boards. Details: [`docs/payments.md`](payments.md).

**Rejected.**
- *Trusting `Transaction.currentEntitlements` on the device alone.* Fine for an offline app, but the server is what creates boards, so it must know the plan.
- *Apple's older `verifyReceipt` endpoint.* Deprecated.

**Cost.** Real purchases need a paid Apple Developer account, which isn't set up yet. Until then, purchases are tested with Xcode's StoreKit testing certificate, which is refused in production.

## 9. Push behind a driver interface

**Problem.** Assignees should get a push notification, but there is no paid Apple account yet to send real ones.

**Decision.** One `PushSender` interface with three drivers, chosen by `PUSH_DRIVER` ([`src/push/`](../src/push)): `log` (default; logs what would be sent), `simulator` (`xcrun simctl push`, so a real notification appears in the iOS Simulator) and `apns` (HTTP/2 with a cached ES256 provider token, and dead device tokens are deleted). Notifications are never sent for assigning a task to yourself.

**Rejected.** A third-party push service (Firebase Cloud Messaging, OneSignal). Another account and SDK for one notification type, and APNs is what an iOS role expects you to know.

**Cost.** The `apns` driver is written to Apple's spec but hasn't been run against Apple's servers or a real device yet; that needs the paid account.

## 10. iOS: MVVM with async/await, SwiftData as a read cache only

**Problem.** Keep the SwiftUI views simple and testable, and show something useful without a network connection.

**Decision.** Views are thin; `@Observable` view models own state and call services. Services wrap one `APIClient` that uses async/await throughout. The app keeps a single shared WebSocket, and each board screen gets an `AsyncStream` of its events. SwiftData stores the last boards and tasks fetched, so the app opens instantly and works read-only offline. Navigation is a typed `Route` enum on one `NavigationStack`, which is also how deep links and push taps open screens. The one UIKit piece (the share sheet) is wrapped with `UIViewControllerRepresentable`.

**Rejected.**
- *Offline writes.* They need a local change queue and conflict rules, a feature in its own right. Deferred.
- *The Composable Architecture or similar.* A large dependency and learning curve for an app this size.
- *Combine.* async/await and `AsyncStream` cover the same ground with less code.

**Cost.** Edits need a connection, and the app says so instead of queueing them.

## 11. Analytics behind a protocol, with Firebase in one file

**Problem.** Crash reports and product analytics without spreading a vendor SDK through the code, or collecting personal data.

**Decision.** The code calls a `TelemetryTracking` protocol. `FirebaseTelemetry` is the only file that imports Firebase. It starts only when `GoogleService-Info.plist` is present and the app isn't running unit tests; otherwise `NoTelemetry` does nothing. There are 11 events with fixed, non-personal parameters. The app uses `FirebaseAnalyticsCore`, which doesn't collect the advertising identifier, so no tracking permission prompt is needed. Details: [`docs/telemetry.md`](telemetry.md).

**Rejected.** Calling Firebase directly from view models. That makes tests send data and ties the code to one vendor.

**Cost.** The plist is git-ignored, so a fresh clone builds without analytics until it is added.

## 12. Tests run against real Postgres and Redis

**Problem.** Most of the risk is in SQL, transactions, caching and auth working together, which mocks hide.

**Decision.** Vitest tests start the real Express app on a random port and call it with `fetch` ([`test/helpers/api.ts`](../test/helpers/api.ts)), against real Postgres and Redis. In CI these run as service containers. Each test file creates its own users and deletes them afterwards. Newman runs 103 requests against the production Docker image. The iOS unit tests use protocol fakes for the network, because there the logic under test is the view models.

**Rejected.** Mocking the database. Fast, but it would have missed the bugs these tests are meant to catch, such as the board-limit race and cache invalidation.

**Cost.** Tests need Postgres and Redis running locally, and the backend CI job takes longer.

## 13. Railway, configured as code, deploying only green commits

**Problem.** A live API on a $0 budget, with deploys that can't skip the checks.

**Decision.** Railway's free plan: API, Postgres and Redis as three services. Their whole configuration is in [`.railway/railway.ts`](../.railway/railway.ts) and applied with `railway config apply`, so nothing is set by hand in the dashboard. Railway waits for every GitHub check on `main` before building. Migrations run as a pre-deploy step, and a new instance must pass `/health` before it gets traffic. The four required checks on `main` mean nothing red can merge. The client IP comes from `x-real-ip`, which Railway's edge overwrites, not from `X-Forwarded-For`, which a client can forge. Details: [`docs/deployment.md`](deployment.md).

**Rejected.**
- *AWS (ECS or App Runner, RDS, ElastiCache).* The industry default, but there's no free tier for this setup and it needs far more configuration. It stays a stretch goal; the Docker image would run there unchanged.
- *Render.* Its free web services sleep when idle, which would drop WebSocket connections.

**Cost.** A small free platform with limits (0.5 GB of memory per service, $5 of usage a month) and Railway-specific configuration.

## 14. Shut down cleanly on SIGTERM

**Problem.** Every deploy stops the old instance. Node running as process 1 in a container ignores SIGTERM, so it was killed after the timeout (exit 137), cutting off requests and sockets.

**Decision.** [`src/shutdown.ts`](../src/shutdown.ts) handles SIGTERM and SIGINT in a fixed order: stop accepting requests and close WebSockets with code 1001 (clients reconnect to the new instance), then push, then Redis, then the Postgres pool. Everything is capped at 8 seconds, inside Railway's 10-second drain. A second signal exits immediately.

**Rejected.** Relying only on `tini` / `init: true`. That passes the signal on, but nothing in the app would act on it.

**Cost.** A keep-alive connection that sends a request at the exact moment of shutdown can still get a connection reset, a known race that clients retry. Details: [`docs/deployment.md`](deployment.md#graceful-shutdown).
