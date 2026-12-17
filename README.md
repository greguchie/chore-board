# Chore Board

[![CI](https://github.com/greguchie/chore-board/actions/workflows/ci.yml/badge.svg)](https://github.com/greguchie/chore-board/actions/workflows/ci.yml)
[![iOS](https://github.com/greguchie/chore-board/actions/workflows/ios.yml/badge.svg)](https://github.com/greguchie/chore-board/actions/workflows/ios.yml)

A real-time shared task board for small groups (flatmates, families, small teams).
You create a board, invite people with a link, assign chores and watch changes appear
on everyone's phone as they happen. Assignees get a push notification. A Premium
subscription unlocks more boards.

It's a full-stack portfolio project: a **SwiftUI iOS app** and a **Node.js + TypeScript
API** with PostgreSQL and Redis, tested and deployed by CI to a live server.

**Live API:** https://api-production-825b57a6.up.railway.app/health (the iOS Release build uses it)

![Two iPhones side by side: Sam opens a shared board, ticks off a task that moves to Done on Alex's phone, then gets a push notification when Alex assigns a new task](docs/media/demo.gif)

*Two simulators, two users, one board: live presence, live updates and a push notification. What each scene shows underneath: [`docs/demo.md`](docs/demo.md).*

## What it does

- **Boards and roles:** owner, admin and member, each with its own permissions; you only
  ever see the boards you belong to.
- **Invite links:** `choreboard://invite/<token>` deep links, shared through the iOS share sheet.
- **Live updates:** task and member changes arrive over a WebSocket, and a "Here now"
  row shows who else is looking at the board.
- **Push notifications** when a task is assigned to you; tapping one opens that task.
- **Premium (StoreKit 2):** Free accounts own up to 3 boards. The server decides who is
  Premium from transactions Apple signed, never from what the app says.
- **Works offline for reading:** boards and tasks are cached on the phone (SwiftData).
- **Analytics and crash reports** (Firebase), with no advertising ID and no personal data.

## Architecture

```mermaid
flowchart TB
    App["iOS app<br/>SwiftUI · MVVM<br/>SwiftData cache · Keychain"]
    AppStore["App Store<br/>(StoreKit 2)"]
    Firebase["Firebase<br/>Analytics + Crashlytics"]

    subgraph Railway["Railway (production)"]
        API["Node.js API (Express 5)<br/>REST + WebSocket"]
        PG[("PostgreSQL 18<br/>source of truth")]
        RD[("Redis 8<br/>cache · pub/sub · presence")]
        API --> PG
        API --> RD
    end

    APNs["Apple Push Notification service<br/>delivers to the assignee's iPhone"]

    App -- "HTTPS REST (JWT)<br/>WSS /ws live events" --> API
    App -- "buy / restore" --> AppStore
    App -. "events, crashes" .-> Firebase
    AppStore -- "server notifications<br/>(renewals, refunds)" --> API
    API -- "push to assignee" --> APNs
```

How a change reaches everyone:

1. The app sends a REST request (for example "mark this task done"). The API checks the
   token and the caller's role, writes to **PostgreSQL**, and clears that board's cached
   task list in **Redis**.
2. Only after the write succeeds, it publishes an event on one **Redis pub/sub** channel.
   Every API instance listens there, so this works across several servers.
3. Each instance forwards the event to its WebSocket clients subscribed to that board.
   The apps merge it into what's on screen; the newer `updatedAt` wins, so repeats are harmless.
4. If the task got a new assignee, the API sends a push through **APNs**.

REST is always the source of truth; the socket only says "something changed". More in
[`docs/realtime.md`](docs/realtime.md).

### From pull request to production

```mermaid
flowchart TB
    PR["Pull request"] --> B["Backend checks<br/>typecheck · migrations · Vitest + coverage<br/>dependency audit · OpenAPI lint"]
    PR --> D["Docker image<br/>+ Newman API tests"]
    PR --> I["iOS unit tests + Release build<br/>(skipped unless ios/ changed)"]
    B & D & I --> M["All 4 required checks green:<br/>squash-merge to main"]
    M --> R["Railway waits for CI on main,<br/>then builds the Dockerfile"]
    R --> Mg["Runs database migrations"]
    Mg --> H["New instance passes /health"]
    H --> S["Old instance gets SIGTERM<br/>and shuts down cleanly"]
```

The whole Railway setup (services, volume, variables, health checks) is code in
[`.railway/railway.ts`](.railway/railway.ts). See [`docs/deployment.md`](docs/deployment.md).

## Tech stack

| Area | Choices |
|---|---|
| iOS | Swift, SwiftUI, MVVM, async/await, `NavigationStack`, SwiftData, Keychain, `URLSessionWebSocketTask`, StoreKit 2, UIKit share sheet, Firebase (SPM), Swift Testing |
| API | Node.js 24, TypeScript (strict, ESM), Express 5, zod, jose (JWT), ws, pino, helmet, express-rate-limit |
| Data | PostgreSQL 18 (node-pg-migrate migrations), Redis 8 (ioredis) |
| Testing | Vitest (unit + HTTP integration, coverage), Postman/Newman, Swift Testing / XCTest |
| API docs | OpenAPI 3 (`openapi.yaml`, Redocly lint, Swagger UI at `/docs` in development) |
| DevOps | Docker, docker-compose, GitHub Actions, Railway (Infrastructure as Code) |

## Security highlights

- Passwords hashed with scrypt; 15-minute access tokens; refresh tokens stored only as
  hashes, **rotated on every use**, and a reused one ends the whole session.
- Every route checks login, board membership and role. Non-members get **404, not 403**,
  so the API never confirms that a board exists.
- The same answer for "wrong password" and "no such account"; rate limits on logins,
  sign-ups and overall traffic, keyed on an address clients can't spoof behind Railway's proxy.
- Purchases verified against Apple's pinned root certificate, bound to the account, and
  safe against replays.
- No secrets in the repo: environment variables only (sealed on Railway, throwaway in CI);
  GitHub Actions pinned to commit SHAs.

The full OWASP Top 10 mapping is in [`SECURITY.md`](SECURITY.md).

## Tests

| Suite | What it covers | Size | Runs |
|---|---|---|---|
| Vitest | Auth, roles, boards, tasks, invites, App Store verification and webhooks, shutdown, Simulator push | 78 tests, ~57% line coverage (floor enforced) | Every PR |
| Newman (Postman) | The whole REST API end to end, generated from a script | 103 requests, 177 assertions | Every PR, against the Docker image |
| iOS (Swift Testing) | Login and token refresh, boards and tasks view models, real-time merging, deep links and navigation, offline cache, StoreKit plans, push, telemetry, design system (contrast, sizes) | 197 tests | Every PR that touches `ios/` |

## Run it

### Backend with Docker (quickest)

Needs Docker Desktop. Runs the API, PostgreSQL and Redis; migrations run first.

```bash
cp .env.example .env    # set JWT_ACCESS_SECRET and POSTGRES_PASSWORD (see the comments)
docker compose up --build -d
curl localhost:3000/health
```

The API runs in production mode (JSON logs, no `/docs`) and is only reachable from this
computer; `API_BIND=0.0.0.0` opens it to your network (to test from a phone). Data lives
in Docker volumes; `docker compose down -v` deletes it. Port 3000 must be free (or set `API_PORT`).

### Backend for development

Needs Node.js 24, PostgreSQL and Redis (for example with Homebrew).

```bash
npm install
createdb chore_board
cp .env.example .env    # set JWT_ACCESS_SECRET
npm run migrate -- up
npm run dev             # http://localhost:3000, API docs at /docs
```

### iOS app

Open `ios/ChoreBoard/ChoreBoard.xcodeproj` in Xcode 26 or later and run the `ChoreBoard`
scheme on an iPhone simulator (iOS 17.6+). Debug builds talk to `localhost:3000`, Release
builds to the live API. Firebase is optional: without `GoogleService-Info.plist` the app
runs and sends nothing ([`docs/telemetry.md`](docs/telemetry.md)). Purchases use the local
StoreKit configuration file, so no App Store account is needed.

## Scripts

| Command | What it does |
|---|---|
| `npm run dev` | API with auto-reload |
| `npm run dev:test` | Same, with rate limits relaxed for API tests |
| `npm test` / `npm run test:coverage` | Vitest (needs Postgres and Redis); with a coverage report |
| `npm run typecheck` | Type-check the source and the tests |
| `npm run build` / `npm start` | Compile to `dist/` / run the compiled build |
| `npm run migrate -- up` | Apply database migrations |
| `npm run postman:build`, then `npm run test:api` | Generate the Postman collection, then run it with Newman (against `dev:test`) |
| `npm run lint:openapi` | Validate `openapi.yaml` |
| `npm run audit:prod` | Audit the dependencies that ship |

## Documentation

- [`openapi.yaml`](openapi.yaml): the REST API (Swagger UI at `/docs` in development)
- [`docs/demo.md`](docs/demo.md): the demo recording, what each scene shows, and how to record it again
- [`docs/design-decisions.md`](docs/design-decisions.md): why it's built this way: 14 decisions, the alternatives and the trade-offs
- [`docs/realtime.md`](docs/realtime.md): WebSocket protocol, events, presence, delivery guarantees
- [`docs/payments.md`](docs/payments.md): StoreKit 2, entitlements, App Store notifications
- [`docs/deployment.md`](docs/deployment.md): Railway, Infrastructure as Code, secrets, graceful shutdown
- [`docs/telemetry.md`](docs/telemetry.md): Firebase setup and the events collected
- [`SECURITY.md`](SECURITY.md): controls and the OWASP Top 10 mapping
- [`ios/push-samples/`](ios/push-samples/README.md): push notifications on the Simulator
- Phase summaries: [Phase 4](docs/phase-4-summary.md), [Phase 5](docs/phase-5-summary.md), [Phase 6](docs/phase-6-summary.md)

## How the work is organised

Each feature is a Jira-style ticket (`CB-<phase>.<n>`) with its own branch and pull
request. `main` only changes through squash-merged PRs, which need all required checks to
pass (admins included). Branch names: `feat/…`, `fix/…`, `docs/…`, `ci/…`, `test/…`, `chore/…`.
