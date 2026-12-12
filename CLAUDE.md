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
6. Treat it like a real job: one Jira-style ticket per feature (`CB-<phase>.<n> – title`), one feature branch and one PR per feature, with a good PR description (what, why, how verified). Main is branch-protected: always go through a PR (`gh pr create`, then `gh pr merge --squash --delete-branch` once checks pass).
7. Run `git status --short` before every commit, and make sure everything intended is staged. (PR #26 once merged only part of a change because files weren't staged.)
8. Never put secrets, API keys or tokens in code, commits, logs or examples. Use env vars (`.env`, plus documented keys in `.env.example`).
9. Keep code modern and idiomatic: TypeScript strict mode and ESM; Swift concurrency (async/await) and MVVM. Prefer simple over clever.
10. If a request conflicts with the plan or the fixed stack, explain the tradeoff before doing it.
11. **At the end of each phase**, write `docs/phase-<N>-summary.md` covering: what was achieved; the job-description skills demonstrated, mapped to the step where each was used; 3 interview talking points; and resume bullets. Greg also gets a polished version in his claude.ai project.

## Fixed stack (don't swap without asking)

- Backend: Node.js + TypeScript, Express 5, zod, pino logging, jose JWTs
- DB: PostgreSQL 18 (Homebrew, database `chore_board`), migrations with node-pg-migrate (`npm run migrate`)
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
- `npx tsc --noEmit`: type-check. `npm run build`: compile
- `npm run postman:build`, then `npm run test:api` (Newman; the API must be running via `dev:test`)
- `npm run audit:prod`: prod dependency audit
- `brew services list`: Postgres and Redis must both be `started`
- iOS: `xcodebuild test -project ios/ChoreBoard/ChoreBoard.xcodeproj -scheme ChoreBoard -destination 'platform=iOS Simulator,name=<an available iPhone>'` (check `xcrun simctl list devices available`)
- Test users exist (for example `ios.test@example.com`). Ask Greg for the passwords, or create fresh test users through `POST /users` / signup.

## Progress so far

- **Phase 1, backend foundation: done.** TS setup, repo + branch protection, data model (users, boards, members, tasks; UUID keys; roles owner/admin/member; task status todo/in_progress/done), migrations, CRUD, OpenAPI, Postman. PRs #1–#9.
- **Phase 2, auth and security: done** (Sign in with Apple deferred). Env validation, refresh_tokens with rotation and reuse detection, login/refresh/logout, requireAuth/requireBoardMember/requireRole, rate limiting + helmet, body cap, OWASP Top 10:2025 review (SECURITY.md), OpenAPI v2 with bearer auth, generated Postman collection. PRs #10–#21.
- **Phase 3, SwiftUI app: done.** Networking layer, Keychain session + refresh on 401, login/signup/boards/tasks screens, NavigationStack routing (AppRouter), SwiftData cache, invite deep links (`choreboard://invite/<token>`, invites table, `POST /boards/:boardId/invites`, `POST /invites/accept`), UIKit share sheet. PRs #22–#32. 78 unit tests.
- **Phase 4, real-time, caching, push: in progress.**
  - Step 0: bundle ID cleanup (PR #33)
  - Step 1: pino structured logging with request IDs (PR #34)
  - Step 2: Redis + `/health` checks Postgres and Redis, returning 503 "degraded" when either is down (PR #35)
  - Step 3: Redis cache-aside for task lists, X-Cache header, fails open (PR #36)
  - Step 4: authenticated WebSocket server: token checked on upgrade, close code 4001 at expiry, subscribe/unsubscribe with membership check, heartbeat (PR #37, main at `23dd7bf`)
  - **Step 5: NEXT.** Live board events via Redis pub/sub, on branch `feature/realtime-events`, PR #38 (ticket `CB-4.5`):
    - 5a: `src/realtime/events.ts` with one channel `chore-board:board-events:v1`; `publishBoardEvent(boardId, name, data, actorId)` is fire-and-forget and never throws; `startBoardEventSubscriber(onEvent)` uses a separate ioredis connection (offline queue ON, `maxRetriesPerRequest: null`) and validates incoming events with zod. In `src/realtime/server.ts`, `broadcastToBoard` sends `{type:'event', ...event}` to that board's local subscribers; disconnect the subscriber on `wss` close. Add `scripts/ws-listen.mjs` (TOKEN, BOARD_ID env vars) for manual testing. Verify with `redis-cli PUBLISH`: right board gets it, other boards don't, junk is ignored, and it survives a Redis restart.
    - 5b: publish `task.created/updated/deleted` from `src/routes/tasks.ts` after a successful write.
    - 5c: publish member and board events; when a member is removed or a board is deleted, drop that board from the affected sockets' subscriptions.
  - Remaining in Phase 4: iOS WebSocket client (reconnect with a fresh token on 4001, apply events to the view models and cache), online presence in Redis, APNs push for assignees with deep-link taps (simulator `.apns` files), and in Step 11 the OpenAPI update for `/health` plus real-time docs. Then `docs/phase-4-summary.md`.
- Phases 5–7: see the plan in the claude.ai project (StoreKit 2 + entitlements + Firebase; Docker, CI/CD, AWS deploy, iOS build workflow; tests, README with architecture diagram, design-decisions doc, demo recording).

## Deferred

Sign in with Apple and universal links (both need the paid Apple account); offline writes in the iOS app.
