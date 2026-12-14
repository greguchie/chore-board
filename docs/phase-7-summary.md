# Phase 7 summary: polish and presentation

**Date:** 14 Dec 2026 · **PRs:** #62–#67 (6 PRs) · **Size:** 23 files, about 1,300 lines added

Phase 7 made Chore Board easy to judge from the outside. The API's routes went from untested to covered by integration tests against the real app, with a coverage floor CI enforces. The dev-only dependency advisories dropped from 19 to 6, each remaining one explained. The README now opens with a demo and explains the system in two diagrams. A design-decisions document records why each major choice was made and what was rejected. A side-by-side recording shows live updates, presence and push working across two phones, standing in for TestFlight.

| Measure | End of Phase 6 | End of Phase 7 |
|---|---|---|
| Pull requests merged | 61 | 67 (#62–#67 this phase) |
| Backend tests (Vitest) | 39, ~25% line coverage, routes untested | **77**, **57%** line coverage (routes 66%, auth middleware 92%), floor enforced in CI |
| API tests (Newman) | 103 / 176 | 103 / 176, 0 failures |
| iOS unit tests | 170 | 170 (no iOS changes this phase) |
| Dev-only `npm audit` | 19 advisories (1 critical) | **6**, each accepted with a reason; production audit still 0 |
| README | Setup notes | Demo GIF, architecture + delivery diagrams, stack, security, tests, run instructions |
| Design records | Spread across PRs | **14** in `docs/design-decisions.md` |
| Deploys | Automatic deploy trigger fixed, not yet seen building | **Seen**: merges #63 and #66 built and deployed by themselves after CI |

## What was achieved

| Ticket | PR | What shipped | Verified by |
|---|---|---|---|
| CB-7.1 Core API tests | #62 | `test/helpers/api.ts` starts the real Express app on a random port and calls it with `fetch`; each file creates its own users and deletes them. `api-auth.test.ts` (14): sign-up, login without account enumeration, `requireAuth`, refresh rotation and reuse detection, logout. `api-boards.test.ts` (21): roles, 404 (not 403) for outsiders, invites, tasks, cache MISS/HIT/invalidation, members, free-plan limit. `npm run test:coverage` in CI with threshold floors | 74/74 locally (twice) and in CI; coverage 25% → 57% lines |
| CB-7.1.1 Dev audit | #63 | Newman was already the latest release, so a scoped `overrides.newman` pins 8 patched transitive packages without touching production dependencies. `@faker-js/faker` 5 and `csv-parse` 4 are accepted in `SECURITY.md`: their fixes are breaking majors Newman can't use, and neither flaw can be reached the way Newman runs here | `npm audit` 19 → 6; Newman 103/176 still passing; `audit:prod` 0 |
| CB-7.2 README | #64 | Rewritten front page: what the app does, a Mermaid architecture diagram (iOS app, Railway API/Postgres/Redis, APNs, App Store, Firebase), how one change reaches every phone, a PR-to-production diagram, stack, security highlights, a test table, run instructions for Docker / dev / iOS, scripts and a docs index | Every claim checked against code; both diagrams checked rendered on GitHub at the commit |
| CB-7.3 Design decisions | #65 | `docs/design-decisions.md`: 14 records (problem, decision, rejected alternatives, cost) across data, real-time, security, payments, push, iOS, testing and DevOps | Every fact checked in code; 2 wrong draft claims corrected; 15 file links and 29 anchors, 0 broken |
| CB-7.4 Demo | #66 | Two simulators (Alex and Sam) on one board: presence, a live task update, an assignment push. GIF in the README, MP4 kept out of git. `docs/demo.md` explains each scene underneath and how to re-record. `scripts/demo-seed.mjs` (localhost only, re-runnable) and `scripts/demo/` (Pillow + ffmpeg). New `PUSH_SIMULATOR_DEVICE` setting so Simulator pushes reach the right phone | API log `sent: 1` and the banner on video; frames checked for order and sync; Vitest 77 |
| CB-7.5 Summary | #67 | This document and its PDF | — |

## Job-description skills, mapped to where they were used

| JD section | JD skill | Where (ticket) | Evidence |
|---|---|---|---|
| Development Tools | Automated testing (unit + integration) | 7.1, 7.4 | HTTP tests against the real app and databases; coverage floor in CI; unit tests for the push sender |
| Security | Testing security controls | 7.1 | Tests prove no account enumeration, 404 for outsiders, refresh-token reuse revoking the session, role checks |
| Security | Dependency / supply-chain management | 7.1.1 | Scoped overrides instead of `audit fix --force` (which would downgrade Newman); remaining risk documented, not hidden |
| Backend Development | Caching correctness | 7.1 | Tests for cache MISS → HIT → invalidated after a write |
| Mobile App Development | Real-time UX and push on iOS | 7.4 | Recording of live presence, live updates and an APNs notification across two devices |
| DevOps | CI/CD, observability of deploys | 7.1, 7.5 | Coverage in CI; automatic deploys confirmed from Railway's deployment records |
| Soft Skills | Technical writing and communication | 7.2, 7.3, 7.4 | README with diagrams, 14 decision records, a demo with a scene-by-scene explanation |
| Soft Skills | Engineering judgement and trade-offs | 7.3 | Each decision names what was rejected and what it costs |

## Problems solved while building

| Ticket | Problem | How it was found | Fix and lesson |
|---|---|---|---|
| 7.1 | Dozens of sign-ups and logins per run would trip the rate limiters | Counting requests against the production limits | Test-only limits in `vitest.config.ts` `env`, so the limiter stays real in the app |
| 7.1 | A task-assignment test failed | Reading the route's validation | `assigneeId` is a **membership** id, not a user id; fixed the test, documented it |
| 7.1.1 | `npm audit fix --force` "fixes" the advisories by downgrading Newman to 4.6.1 | Reading what the command would do | Scoped overrides; accept and document what can't be patched safely |
| 7.2 | Mermaid diagrams were cluttered or shrunk until unreadable on GitHub | Viewing them rendered, at the exact commit (GitHub caches renders) | Top-to-bottom layouts, one-way arrows; subgraph `direction` is ignored when edges link into it |
| 7.3 | Two claims in the design doc were wrong (an untested push driver described as tested; vague presence cleanup) | Checking every sentence against the code | Corrected before merge: a decision record is only useful if it's true |
| 7.4 | Push went to the wrong simulator | `simctl push booted` with two simulators booted | `PUSH_SIMULATOR_DEVICE`, defaulting to the old behaviour, with tests |
| 7.4 | In the edit, Sam's banner appeared before Alex saved the task | Contact sheet of frames | The Simulator only records frames when the screen changes, so seeking each file drifted; re-time both to 30 fps, then cut |
| 7.4 | Paywall showed "Subscription Unavailable" | Recording | StoreKit test products load only when run from Xcode; scene left out and documented |

## Three interview talking points

**1. "How do you test an API?"**
Mostly from the outside, against real dependencies. The tests start the actual Express app on a random port and call it over HTTP with real Postgres and Redis, the same as CI's service containers. That catches what mocks hide: SQL, transactions, the cache being cleared after a write, and the auth middleware in the order it really runs. Each test file creates its own users and deletes them, so tests don't depend on each other. Security behaviour is tested like any feature: a wrong email and a wrong password give the same response, outsiders get 404 rather than 403, and replaying a used refresh token revokes the whole session. Coverage went from 25% to 57%, and CI fails if it drops. *(CB-7.1)*

**2. "Tell me about a decision you made and what you gave up."**
Live updates are at-most-once. Redis pub/sub doesn't store messages, so a phone that drops off for a second misses events. Instead of building replay with Redis Streams and per-client offsets, the app reloads the board after every reconnect, and events carry the whole task and are merged by `updatedAt`, so duplicates and echoes are harmless. The cost is one extra request per reconnect, which for a task board is cheaper and always correct. The design doc has 13 more like this, each with what was rejected and what it costs. *(CB-7.3)*

**3. "How would you handle a security advisory in a dependency?"**
Read it before running the fix. `npm audit` showed 19 advisories, one critical, all inside Newman, a test tool. The suggested `--force` fix would have downgraded Newman by two major versions. Production dependencies were already clean, so I used a scoped override to pin patched versions only under Newman, which cleared 13. For the last two I checked whether the vulnerable code could be reached the way we run it. It couldn't, and their fixes are breaking versions Newman can't use, so they're accepted in `SECURITY.md` with the reasons, and the test suite still passes. *(CB-7.1.1)*

## Resume bullets

- Raised backend line coverage from 25% to 57% with HTTP integration tests against real PostgreSQL and Redis (auth, roles, caching, billing limits), with a coverage floor enforced in CI.
- Cut dev-dependency advisories from 19 (1 critical) to 6 using scoped npm overrides, leaving production dependencies untouched, and documented accepted risk.
- Wrote the project's architecture documentation: README diagrams of the system and the CI/CD path, and 14 design-decision records covering trade-offs in real-time delivery, auth, payments and hosting.
- Produced a two-device demo of real-time sync, presence and push notifications, with a reproducible seed script and video pipeline (ffmpeg).

## Gaps, deferred work and what's next

| Item | Status | Plan |
|---|---|---|
| Paywall in the demo | Works, but StoreKit test products need the app run from Xcode | Record that scene from Xcode |
| Coverage | 57% lines; App Store and push code paths are thinner | Raise the floor as tests are added |
| iOS UI tests | Template UI tests aren't run | Add XCUITest flows (login, create task) to CI |
| Sign in with Apple, universal links, TestFlight, real APNs | Need the paid Apple Developer account | Do when the account exists |
| Offline writes on iOS | Read-only offline | Local change queue with conflict rules |
| AWS | Stretch goal | Same container on ECS/Fargate or App Runner with RDS and ElastiCache |
| GitHub email privacy | Repo commits use the noreply address | Greg to turn on "Keep my email addresses private" |

**The planned phases are complete.** What's left is optional: AWS and the work that needs the paid Apple account.
