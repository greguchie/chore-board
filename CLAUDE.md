# Chore Board (portfolio name: "Squad Board")

A real-time shared task board for small groups: users create boards, invite members, assign tasks and see changes live. Assignees get push notifications. A premium subscription unlocks extra boards.

Owner: Greg (GitHub `greguchie`, repo https://github.com/greguchie/chore-board). Goal: become job-ready for an iOS-focused Full Stack Developer role. This repo is his portfolio piece, so code quality, PR hygiene and explainability matter as much as features.

## How to work in this repo

Greg has asked Claude to **do the work end to end**: write the code, run it, test it, and commit. Don't ask him to paste code. Work this way:

1. Do ONE step at a time. When Greg gives the go-ahead, carry the whole step through: branch → code → verify → commit → PR → merge.
2. Before each step, tell him in 1–2 sentences what you're doing and why. He is learning backend, DevOps and testing, so a short "why" matters.
3. After each step, report briefly: what changed, the verification results (tests and counts), and the PR number/merge commit. Then **stop and wait for his go-ahead** before starting the next step.
4. Stop and ask first before anything hard to undo or outside the repo: force-pushes, dropping data, deleting branches other than merged feature branches, changing GitHub repo settings, creating cloud accounts or resources, spending money, or anything that needs his Apple ID or passwords.
5. End every report with a checklist: **Done / In progress / Next**.
6. Treat it like a real job: one Jira-style ticket per feature (`CB-<phase>.<n> – title`), one feature branch and one PR per feature, with a good PR description (what, why, how verified). Main is branch-protected: always go through a PR (`gh pr create`, then `gh pr merge --squash --delete-branch` once CI is green). The squash commit gets Greg's GitHub default email; it becomes the noreply address once he turns on "Keep my email addresses private" (GitHub refuses `--author-email` with the noreply address until then).
7. Run `git status --short` before every commit, and make sure everything intended is staged. (PR #26 once merged only part of a change because files weren't staged.)
8. Never put secrets, API keys, tokens or personal data (emails, home paths, LAN IPs) in code, commits, logs or examples. This repo commits as Greg's GitHub noreply address (repo-level `user.email`); don't change it. Use env vars (`.env`, plus documented keys in `.env.example`).
9. Keep code modern and idiomatic: TypeScript strict mode and ESM; Swift concurrency (async/await) and MVVM. Prefer simple over clever.
10. If a request conflicts with the plan or the fixed stack, explain the tradeoff before doing it.
11. **At the end of each phase**, write `docs/phase-<N>-summary.md` covering: what was achieved; the job-description skills demonstrated, mapped to the step where each was used; 3 interview talking points; and resume bullets. Greg also gets a polished version in his claude.ai project.

## Fixed stack (don't swap without asking)

- Backend: Node.js + TypeScript, Express 5, zod, pino logging, jose JWTs
- DB: PostgreSQL 18 (Homebrew, database `chore_board`), migrations with node-pg-migrate (`npm run migrate -- up`)
- Redis (Homebrew, ioredis) for caching, pub/sub and presence
- Real-time: `ws` WebSocket server at `/ws`
- iOS: SwiftUI in `ios/ChoreBoard` (bundle ID `com.greguchie.ChoreBoard`, min iOS 17.6), MVVM, async/await APIClient, Keychain tokens, SwiftData offline cache, `choreboard://` URL scheme, one UIKit-bridged component (share sheet)
- Push: APNs. Payments: StoreKit 2 with backend entitlement check. Analytics: Firebase Crashlytics + Analytics
- DevOps: Docker + docker-compose, GitHub Actions, AWS (Render or Railway first is fine)
- Docs/tests: OpenAPI (`openapi.yaml`, Swagger UI at `/docs`, lint with Redocly), Postman/Newman, Jest or Vitest, XCTest/Swift Testing
- Out of scope: Android/Kotlin, Java/C#/Go, GraphQL, NoSQL, Azure/GCP (stretch goals only)

**No paid Apple Developer account yet.** Use workarounds: the simulator, `.apns` payload files dragged onto or pushed to the simulator (`xcrun simctl push`), a StoreKit configuration file, and a demo recording in place of TestFlight.

## Useful commands

- `npm run dev`: API with watch. `npm run dev:test`: same with rate limits relaxed (use this for Newman/manual tests)
- `npx tsc --noEmit`: type-check src. `npm run typecheck`: src + tests. `npm run build`: compile
- `npm test`: Vitest unit + integration tests (needs Postgres; reads `.env`)
- `npm run postman:build`, then `npm run test:api` (Newman; the API must be running via `dev:test`)
- `npm run audit:prod`: prod dependency audit
- Docker (Docker Desktop; CLI at `/usr/local/bin/docker`): `docker compose up --build -d` runs API + Postgres + Redis (migrations first, API on port 3000 in production mode, so no `/docs` and simulator push tokens are refused). Needs `POSTGRES_PASSWORD` and `JWT_ACCESS_SECRET` in `.env`. Newman works against it: `RATE_LIMIT_API_MAX=10000 RATE_LIMIT_LOGIN_MAX=1000 RATE_LIMIT_SIGNUP_MAX=1000 docker compose up -d`. Stop the dev server first (port 3000) or set `API_PORT`. The port is bound to 127.0.0.1 (CB-6.1.1); `API_BIND=0.0.0.0` opens it to the LAN.
- `brew services list`: Postgres and Redis must both be `started`
- iOS needs `ios/ChoreBoard/ChoreBoard/GoogleService-Info.plist` (git-ignored) for Firebase; it builds and runs without it, sending nothing
- iOS: `xcodebuild test -project ios/ChoreBoard/ChoreBoard.xcodeproj -scheme ChoreBoard -destination 'platform=iOS Simulator,name=<an available iPhone>'` (the test target needs iOS 26.x; check `xcrun simctl list devices available`)
- Test users exist (for example `ios.test@example.com`). Ask Greg for the passwords, or create fresh test users through `POST /users` / signup.

## Progress so far

- **Phase 1, backend foundation: done.** TS setup, repo + branch protection, data model (users, boards, members, tasks; UUID keys; roles owner/admin/member; task status todo/in_progress/done), migrations, CRUD, OpenAPI, Postman. PRs #1–#9.
- **Phase 2, auth and security: done** (Sign in with Apple deferred). Env validation, refresh_tokens with rotation and reuse detection, login/refresh/logout, requireAuth/requireBoardMember/requireRole, rate limiting + helmet, body cap, OWASP Top 10:2025 review (SECURITY.md), OpenAPI v2 with bearer auth, generated Postman collection. PRs #10–#21.
- **Phase 3, SwiftUI app: done.** Networking layer, Keychain session + refresh on 401, login/signup/boards/tasks screens, NavigationStack routing (AppRouter), SwiftData cache, invite deep links (`choreboard://invite/<token>`, invites table, `POST /boards/:boardId/invites`, `POST /invites/accept`), UIKit share sheet. PRs #22–#32. 78 unit tests.
- **Phase 4, real-time, caching, push: done.** Summary in `docs/phase-4-summary.md` (PR #43). 117 iOS tests; Newman 87/154.
  - Step 0: bundle ID cleanup (PR #33)
  - Step 1: pino structured logging with request IDs (PR #34)
  - Step 2: Redis + `/health` checks Postgres and Redis, returning 503 "degraded" when either is down (PR #35)
  - Step 3: Redis cache-aside for task lists, X-Cache header, fails open (PR #36)
  - Step 4: authenticated WebSocket server: token checked on upgrade, close code 4001 at expiry, subscribe/unsubscribe with membership check, heartbeat (PR #37, main at `23dd7bf`)
  - Step 5: live board events via Redis pub/sub (PR #38, main at `cbfdec5`): channel `chore-board:board-events:v1`, envelope `{id, boardId, name, data, actorId, occurredAt}`; task/member/board events published after writes; removed members and deleted boards get `{type:'unsubscribed', reason}`. `scripts/ws-listen.mjs` for manual tests.
  - Step 6: iOS WebSocket client (PR #39): `RealtimeClient` (one shared socket, `updates(for:)` AsyncStream per board screen, 4001/401 -> refresh token and reconnect at once, other drops -> backoff 1-30s with jitter, client pings every 25s, disconnects in background, `.resync` reload after reconnect, `.revoked` on removal/deletion). `TasksViewModel.apply` merges events idempotently (newer `updatedAt` wins, so echoes are harmless) and saves to the SwiftData cache. Server lowercases subscribe board ids (Swift's `uuidString` is uppercase). Unit tests need an iOS 26.x simulator (e.g. iPhone 17 Pro); 100 tests.
  - Step 7: board presence ("Here now", PR #40): `src/realtime/presence.ts`, one Redis sorted set per board (`presence:board:<id>:v1`, member `userId:connectionId`, score = expiry; 90s TTL refreshed by the 30s WebSocket heartbeat, so a crashed instance's entries age out and the sweep announces it). Join on subscribe, leave on unsubscribe/close/removal, cleared on board delete; `presence.changed` events carry a full snapshot `{online: [userIds]}`. `GET /boards/:boardId/presence` (members only, 503 if Redis is down). iOS shows "Here now" while connected. 105 iOS tests; Newman 82/149.
  - Step 8: push notifications for assignees (PR #41). `device_tokens` table; `POST /devices` (hex APNs token for sandbox/production, `simulator-<uuid>` stand-in for the Simulator, refused in production) and `DELETE /devices/:token` (own only). `src/push/`: `PUSH_DRIVER` = log (default) | simulator (`xcrun simctl push booted`) | apns (HTTP/2 + ES256 provider JWT from a .p8 key, cached 50 min; 410/BadDeviceToken tokens are deleted). Notifies on create-with-assignee or assignee change, never for self-assignment. Payload carries `choreboard://board/<id>/task/<id>`. iOS: `PushCoordinator` (permission after login, register, unregister before logout, taps only follow board/task links, never invites), thin `AppDelegate`, `Route.task` opens the task editor. Sample `.apns` in `ios/push-samples/`. 117 iOS tests; Newman 87/154.
  - Step 9: docs (PR #42). OpenAPI 2.2.0: `Health` schema with 200/503, `/ws` handshake (101/401) and `WsClientMessage` / `WsServerMessage` / `WsBoardEvent` schemas (`.redocly.lint-ignore.yaml` accepts the 2 WebSocket-only lint findings, with reasons). `docs/realtime.md`: architecture diagram, handshake, close codes, message and event tables, at-most-once delivery and how clients cope, presence, heartbeats. Live server output validated against the schemas.
  - Step 10: `docs/phase-4-summary.md` (PR #43).
- **Phase 5, payments and analytics: done.** Summary in `docs/phase-5-summary.md` (PR #49). 170 iOS tests; Vitest 25; Newman 103/176.
  - Step 1: backend entitlements (PR #44). `subscriptions` table (one row per App Store original transaction: product, environment Production/Sandbox/Xcode, `expires_at`, `revoked_at`). `src/entitlements`: Free owns up to 3 boards (joined boards don't count), Premium unlimited; active = not revoked and not expired. `GET /entitlements`; `POST /boards` returns 403 `{code: "board_limit_reached", boardLimit}` at the limit, with a per-user row lock (`SELECT … FOR UPDATE`) so parallel creates can't overshoot. Downgrades never delete boards. OpenAPI 2.3.0; Newman 98/169.
  - Step 2: StoreKit 2 purchases (PR #45). `ios/ChoreBoard/ChoreBoardTests/Products.storekit` (group `21534001`: `…premium.monthly` $2.99, `…premium.yearly` $24.99), selected in the shared scheme for Run. iOS: `PlanStore` (entitlements, `Transaction.updates` + `Transaction.unfinished`; a transaction is finished only after the server records it), `PaywallView` (`SubscriptionStoreView`, `appAccountToken` = user id) opened from + / "Create a board" at the limit, from the 403 in the board editor, and from the account menu. Server: `POST /subscriptions` takes the JWS, `src/appstore/verify.ts` checks the x5c chain + ES256 signature + bundle id + environment against pinned roots, binds to the user via `appAccountToken` (403 otherwise), upserts so replays never shorten a subscription or undo a refund. Only Xcode-signed purchases are trusted so far: put this Mac's public "StoreKit Testing in Xcode" cert in `APPSTORE_XCODE_CERTS` (base64 DER; the API logs it on the first unknown purchase; refused in production). Real StoreKit tests need the **iOS 18.6 simulator (iPhone 16)**: on iOS 26.x xcodebuild doesn't load the .storekit file (Apple bug), so they skip there. OpenAPI 2.4.0; Newman 100/172; 133 iOS tests.
  - Step 3: real App Store purchases, notifications, restore (CB-5.3). Apple Root CA G3 pinned (`src/appstore/apple-root-ca-g3.ts`, fingerprint checked at startup) for Production/Sandbox, with Apple's 3-certificate chain and marker-extension checks; certificates are checked at the JWS `signedDate`. `POST /appstore/notifications` (no login; 64 KB body cap) verifies the notification plus its transaction and renewal info, de-duplicates by `notificationUUID` (`appstore_notifications` table), and stores Apple's state (newest expiry, then newest notification `signedDate` wins, so late deliveries can't undo newer ones; REFUND_REVERSED clears a refund). Billing grace period (`grace_period_expires_at`) keeps Premium. iOS: Restore Purchases (paywall + account menu: `AppStore.sync()` then each active Premium transaction to `POST /subscriptions`), plan refresh on foreground. Backend unit/integration tests now exist: `npm test` (Vitest, 25 tests, uses the local DB; test CA made with openssl at runtime), `npm run typecheck` covers tests. See `docs/payments.md`. OpenAPI 2.5.0; Newman 103/176; 141 iOS tests.
  - CB-5.3.1: `ws` 8.22.1 -> 8.23.2 for GHSA-37g9-w4hg-h9qr (memory exhaustion via unbounded automatic pongs, high). `npm run audit:prod` clean again.
  - Step 5: Firebase Analytics + Crashlytics (CB-5.5). Project `chore-board-8aab1` (Spark). SPM `firebase-ios-sdk` 13.3.x: `FirebaseAnalyticsCore` (no IDFA/ATT) + `FirebaseCrashlytics`. `TelemetryTracking` protocol (`Services/Telemetry.swift`); `FirebaseTelemetry` is the only file importing Firebase and only starts when `GoogleService-Info.plist` exists and it isn't a unit-test run (else `NoTelemetry`). The plist is **git-ignored**: copy it to `ios/ChoreBoard/ChoreBoard/` (see `docs/telemetry.md`). 11 events with fixed, non-personal params; user id = account UUID; APIClient records 5xx/decoding errors as non-fatals. dSYM upload build phase (skips without the plist); app Debug builds make dSYMs; scheme passes `-FIRDebugEnabled`; DEBUG-only "Test crash" in the account menu. Verified live: `paywall_shown` uploaded (204), test crash report submitted. 170 iOS tests.
  - Step 6: `docs/phase-5-summary.md` (CB-5.6). PDF copies of all phase summaries live in Greg's `~/Desktop/FullStack Project Summary` folder.
- **Phase 6, DevOps: in progress.**
  - Step 1: Docker (CB-6.1). Multi-stage `Dockerfile` (Debian slim, since TypeScript 7 ships glibc binaries; final image = dist + prod deps, non-root `node`, HEALTHCHECK via fetch on `/health`; `migrate` target runs node-pg-migrate). `compose.yaml`: postgres:18-alpine + redis:8-alpine (health checks, named volumes, not published), one-off `migrate`, then `api` (`init: true` so SIGTERM stops it). Postman device tests now use a sandbox hex token so Newman passes in dev and production mode. Newman 103/176 against Docker and dev.
  - Step 2: GitHub Actions CI (CB-6.2), `.github/workflows/ci.yml` on every PR and push to main. Job `backend`: Postgres 18 + Redis 8 service containers, typecheck, build, migrations up/down/up, Vitest, `audit:prod`, Redocly lint, Postman collection must match its generator. Job `docker`: compose build + up with throwaway `.env`, Newman against the containers. Actions pinned to commit SHAs, read-only token, no repo secrets. Both jobs ("Backend checks", "Docker image + API tests", from the GitHub Actions app) are **required checks** on `main` (branch protection, admins included), so a red PR can't merge. Renaming a job means updating branch protection too.
- Phases 6–7 (Phase 6 in progress): see the plan in the claude.ai project (StoreKit 2 + entitlements + Firebase; Docker, CI/CD, AWS deploy, iOS build workflow; tests, README with architecture diagram, design-decisions doc, demo recording).

## Deferred

Sign in with Apple and universal links (both need the paid Apple account); offline writes in the iOS app.
