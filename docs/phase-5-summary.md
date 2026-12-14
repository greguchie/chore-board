# Phase 5 summary: payments and analytics

**Dates:** 13–14 Dec 2026 · **PRs:** #44–#48 (5 PRs) · **Size:** 55 files, about 4,700 lines added

Phase 5 gave Chore Board a business model and a way to see how it's used. Free
accounts can own three boards. A StoreKit 2 subscription unlocks unlimited boards,
and the **server** decides who is Premium, from data Apple signed, never from the
app's word. Apple's server-to-server notifications keep that state right even if the
app is never opened again (renewals, refunds, billing problems). Firebase Analytics
and Crashlytics now report product events and crashes, behind a protocol so the app
still builds and tests without them.

| Measure | End of Phase 4 | End of Phase 5 |
|---|---|---|
| Pull requests merged | 43 | 48 (#44–#48 this phase) |
| iOS unit tests | 117 | **170**, all passing |
| Backend tests (Vitest, new) | none | **25** (16 unit, 9 against the real database) |
| API tests (Postman / Newman) | 87 requests / 154 assertions | **103 / 176**, 0 failures |
| OpenAPI version | 2.2.0 | 2.5.0 (Redocly-valid) |
| Production dependency audit | clean | clean (one advisory fixed in #47) |

## What was achieved

| Ticket | PR | What shipped | Tests after |
|---|---|---|---|
| CB-5.1 Plans and the free limit | #44 | `subscriptions` table; `GET /entitlements`; Free = 3 owned boards (joined boards don't count), Premium = unlimited; `POST /boards` returns 403 `board_limit_reached` at the limit, with a per-user row lock so parallel requests can't overshoot (20 parallel creates → exactly 1 succeeded); downgrades never delete boards | iOS 117, Newman 98/169 |
| CB-5.2 StoreKit 2 purchases | #45 | `.storekit` config (monthly $2.99, yearly $24.99); `PlanStore` (listens to `Transaction.updates`, finishes a transaction only after the server records it); `SubscriptionStoreView` paywall opened from the limit, the editor's 403 and the account menu; `POST /subscriptions` verifies Apple's signed transaction (certificate chain, ES256 signature, bundle id, environment) and binds it to the account via `appAccountToken` | iOS 133, Newman 100/172, E2E script 34/34 |
| CB-5.3 Real purchases, notifications, restore | #46 | Apple Root CA G3 pinned (fingerprint checked at startup) with Apple's marker extensions; `POST /appstore/notifications` (no login, 64 KB cap, de-duplicated by `notificationUUID`, newest state wins); refunds, refund reversals and billing grace period; Restore Purchases in the paywall and account menu; first backend test suite (Vitest) | iOS 141, Vitest 25, Newman 103/176 |
| CB-5.3.1 Security fix | #47 | `ws` 8.22.1 → 8.23.2 for a high-severity memory-exhaustion advisory (GHSA-37g9-w4hg-h9qr) | audit clean, WebSocket smoke test passed |
| CB-5.5 Analytics and crash reporting | #48 | Firebase via SPM (`FirebaseAnalyticsCore`: no advertising ID, no tracking prompt; `FirebaseCrashlytics`); `TelemetryTracking` protocol with one Firebase file; 11 events with fixed, non-personal parameters; 5xx and undecodable responses as non-fatals; dSYM upload phase; config file git-ignored | iOS 170 |

Verified live on the iPhone 17 Pro simulator: the paywall and Premium unlock, a
refund taking Premium away without deleting boards, `paywall_shown` uploaded to
Google (HTTP 204), and a test crash report submitted on relaunch.

## Job-description skills, mapped to where they were used

| JD section | JD skill | Where (ticket) | Evidence |
|---|---|---|---|
| Mobile App Development | iOS: Swift, SwiftUI, Xcode | 5.2, 5.3, 5.5 | `PlanStore`, `SubscriptionStoreView` paywall, Restore Purchases, telemetry wired through SwiftUI's environment |
| Mobile App Development | In-app purchases (StoreKit 2) | 5.2, 5.3 | Auto-renewable subscription group, `appAccountToken`, `Transaction.updates` / `.unfinished`, `AppStore.sync()` restore |
| Mobile App Development | App lifecycle | 5.2, 5.3 | Unfinished transactions delivered on next launch; plan refreshed when the app returns to the foreground |
| Mobile App Development | Analytics and crash reporting | 5.5 | Firebase Analytics events, Crashlytics fatals and non-fatals, dSYM upload |
| Backend Development | RESTful APIs (Node.js, TypeScript, Express) | 5.1–5.3 | `/entitlements`, `/subscriptions`, `/appstore/notifications`; 403 with a machine-readable `code` |
| Backend Development | Webhooks / server-to-server integration | 5.3 | App Store Server Notifications v2: idempotent, ordered, retried by Apple on 500 |
| Backend Development | Error handling, logging, monitoring | 5.3, 5.5 | Untrusted-root purchases logged with the certificate to trust; app-side non-fatals for server and decoding errors |
| Databases | SQL, data modeling, migrations, transactions | 5.1, 5.3 | `subscriptions` and `appstore_notifications` migrations; `SELECT … FOR UPDATE`; claim + update in one transaction |
| Security | Secure API design; cryptography | 5.2, 5.3 | JWS with x5c chains to a pinned root, ES256, certificate validity at signing time, replay protection |
| Security | Mobile application security; privacy | 5.2, 5.5 | Server-side entitlement checks; no advertising ID; no personal data in events; secrets kept out of git |
| Security | Dependency management | 5.3.1 | Audit found a high-severity `ws` advisory; patched in its own PR and smoke-tested |
| Architecture & Design | MVVM; SOLID; design patterns | 5.2, 5.5 | `PurchaseHistory` and `TelemetryTracking` protocols (dependency inversion) with fakes in tests |
| Development Tools | Unit, integration, API testing | 5.1–5.5 | Vitest (new), Swift Testing (+53), Newman (+16 requests), StoreKit tests, E2E scripts |
| Development Tools | Postman / Swagger / OpenAPI | 5.1–5.3 | OpenAPI 2.3.0 → 2.5.0, generated Postman collection |
| Development Tools | Git/GitHub, Jira-style workflow | All | One ticket, branch and squash-merged PR per step |
| Soft Skills | Technical documentation | 5.3, 5.5 | `docs/payments.md`, `docs/telemetry.md`, PR write-ups |

## Problems solved while building

| Ticket | Problem | How it was found | Fix and lesson |
|---|---|---|---|
| 5.1 | Two simultaneous "create board" requests could both see 2 boards and both create a 3rd | Thinking through the check-then-insert race | Row lock on the user (`SELECT … FOR UPDATE`) in one transaction; proven with 20 parallel requests |
| 5.2 | Replaying an old, pre-refund transaction would undo a refund | My own end-to-end script | Upsert never clears `revoked_at` or shortens `expires_at` from an app replay; tested both ways |
| 5.2 | StoreKit tests saw no products on iOS 26 simulators | Tests passed in Xcode but found nothing under `xcodebuild` | An Apple bug; ran real StoreKit tests on iOS 18.6 and made them skip cleanly when no storefront is loaded |
| 5.3 | Test expected expiry rounded to seconds; Postgres keeps milliseconds | Failing Vitest assertion | Asserted the exact value; know what your database stores |
| 5.3 | `npm run migrate` printed help instead of migrating | The new table didn't exist | It needs `-- up`; fixed the command in the project docs |
| 5.3.1 | High-severity advisory in `ws` | `npm run audit:prod` | Patched in a separate PR so the fix is easy to find and revert |
| 5.5 | Crashlytics upload script "denied" reading the config file | Build log after enabling Xcode's script sandbox | Declared the built file as a script input instead of turning the sandbox off |
| 5.5 | Error-reporting tests never reached the network | A test passed for the wrong reason | The endpoint needed a login, so the client stopped early; used an endpoint without auth in the test |

## Three interview talking points

**1. "How do you make sure someone can't fake a purchase?"**
The app never tells the server "I'm Premium". It sends the transaction Apple signed.
The server checks the certificate chain up to Apple's root, which is pinned in the
code and checked against Apple's published fingerprint at startup, then the ES256
signature, the bundle id and the environment, and finally that the
`appAccountToken` inside matches the logged-in user. A modified app, a receipt from
someone else's account, or a replayed old transaction all get refused, and a replay
can't undo a refund. *(CB-5.2, CB-5.3)*

**2. "What happens when a user's subscription changes and they never open the app?"**
Apple calls my webhook, `POST /appstore/notifications`. Every notification is
verified the same way, recorded by its UUID so a retry is ignored, and applied in the
same database transaction. Apple can deliver out of order, so newer state wins: the
later expiry first, then the later signing time, which means a late "expired" can't
cancel a renewal that already arrived. Refunds end Premium immediately, a refund
reversal restores it, and a billing grace period keeps it while Apple retries the
card. *(CB-5.3)*

**3. "How did you add analytics without tying the app to a vendor or harming privacy?"**
Views and view models only know a small `TelemetryTracking` protocol. One file
imports Firebase, and it only starts when the config file exists and tests aren't
running, so CI and fresh clones build and send nothing, and tests use a recording
fake. I used the Analytics variant without the advertising identifier, so there's no
tracking prompt, and events carry only fixed values, never emails or board text. The
user id is a random account UUID. *(CB-5.5)*

## Resume bullets

- Built StoreKit 2 subscriptions for a SwiftUI app with server-side entitlement
  enforcement in Node.js/TypeScript: Apple-signed transactions verified against a
  pinned root CA (x5c chain, ES256, bundle and environment checks) and bound to the
  account.
- Integrated App Store Server Notifications v2 as an idempotent, order-safe webhook
  handling renewals, refunds, refund reversals and billing grace periods in single
  PostgreSQL transactions.
- Enforced a free-tier limit with row-level locking, proven race-free under 20
  parallel requests, without ever deleting a user's data on downgrade.
- Added Firebase Analytics and Crashlytics behind a Swift protocol, with privacy by
  design (no advertising ID, no personal data in events) and automatic dSYM upload.
- Introduced a Vitest backend suite (25 tests, including database integration) and
  grew iOS tests from 117 to 170 and API assertions to 176, with zero failures
  across 5 reviewed PRs.

## Gaps, deferred work and what's next

| Item | Status | Plan |
|---|---|---|
| Real App Store / Sandbox purchases | Code ready; Apple Root CA G3 pinned and tested with an Apple-shaped test CA | Needs the paid Apple Developer account, then set the notification URL in App Store Connect |
| StoreKit tests on iOS 26 | Skipped because of an Apple bug | Run on iOS 18.6 until Apple fixes `xcodebuild` |
| Firebase console checks | Event upload and crash submission seen in device logs | Confirm DebugView and the Crashlytics issue in the console |
| App privacy label | Data types listed in `docs/telemetry.md` | Fill in on App Store Connect at submission |
| CI | Tests still run by hand | Phase 6: GitHub Actions running Vitest, Newman and iOS tests on every PR |

**Next: Phase 6, DevOps.** Docker and docker-compose, GitHub Actions CI/CD, a hosted
deployment (Render or Railway first, then AWS), and an iOS build workflow.
