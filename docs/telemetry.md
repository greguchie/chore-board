# Telemetry: Firebase Analytics + Crashlytics (iOS)

The iOS app reports **product events** to Firebase Analytics and **crashes and unexpected errors** to Firebase Crashlytics. Firebase project: `chore-board-8aab1` (free Spark plan).

## Design

```
Views / view models ──▶ TelemetryTracking (protocol) ◀── FirebaseTelemetry  (real; the only file that imports Firebase)
                                                    ◀── NoTelemetry        (no config file, unit tests, previews)
                                                    ◀── RecordingTelemetry (tests)
```

- `Services/Telemetry.swift`: the protocol, the closed list of events (`TelemetryEvent`), and `NoTelemetry`.
- `Services/FirebaseTelemetry.swift`: `FirebaseTelemetry.start()` runs first thing in `ChoreBoardApp.init`. It starts Firebase only if `GoogleService-Info.plist` is in the app and it isn't a unit-test run. Otherwise it returns `NoTelemetry`, so CI and fresh clones build and run without Firebase.
- Injected into `AuthSession`, `PlanStore` and `APIClient`; views get it from the SwiftUI environment (`@Environment(\.telemetry)`).

## Events

| Event | When | Parameters |
|---|---|---|
| `sign_up` | account created | `method: email` |
| `login` | logged in (not after sign-up) | `method: email` |
| `logout` | logged out | |
| `board_created` | a new board was saved | |
| `task_created` | a new task was saved | |
| `task_completed` | a task was moved to Done and the server accepted it | |
| `invite_shared` | the share sheet finished sharing an invite link | |
| `invite_accepted` | joined a board from an invite link | |
| `paywall_shown` | the Premium screen opened | `source: board_limit \| board_editor \| account_menu` |
| `subscription_started` | a purchase was verified by the server | `product_id` |
| `purchases_restored` | Restore Purchases finished | `found: yes \| no` |

The user id (`setUserID`, also on Crashlytics reports) is the account's random UUID, lowercased to match the server's logs.

**Crashlytics non-fatals:** `APIClient` records server errors (5xx), responses the app can't decode, and malformed requests. Offline, auth, validation (4xx) and rate-limit errors are normal and not reported.

## Privacy

- Events carry only fixed values from the table above: never emails, names, or board or task text. `TelemetryEvent` is an enum, so free text can't be attached by accident.
- The app links **`FirebaseAnalyticsCore`**, the variant without advertising-ID support. Firebase logs "IDFA will not be accessible", and no App Tracking Transparency prompt is needed.
- For App Store Connect's privacy labels, this adds: Identifiers (User ID), Usage Data (Product Interaction), Diagnostics (Crash Data, Other Diagnostic Data). All are linked to the user, used for analytics and app functionality, and **not** used for tracking.

## Setup on a new machine

1. Firebase console → project `chore-board-8aab1` → Project settings → the iOS app `com.greguchie.ChoreBoard` → download `GoogleService-Info.plist`.
2. Put it at `ios/ChoreBoard/ChoreBoard/GoogleService-Info.plist`. It's git-ignored: the repo is public, and the file identifies our Firebase project. The folder is synchronized with the Xcode project, so nothing else needs adding.
3. Build. The "Upload dSYMs to Crashlytics" build phase uploads debug symbols so crash reports show file names and line numbers. Without the plist it prints a note and skips.

## Checking it yourself

- **Events (DebugView):** the shared scheme launches with `-FIRDebugEnabled`, so events from Xcode runs appear within seconds in Firebase console → Analytics → **DebugView**. Add `-FIRAnalyticsDebugEnabled` to see each event in Xcode's console (`Logging event: origin, name, params: app, paywall_shown, …`). The normal Analytics reports take up to 24 hours.
- **Crashes:** in a Debug build, Account tab → **Test crash (debug builds only)**. Run it *without* the debugger attached (stop in Xcode, then open the app from the simulator's home screen), because the debugger catches the crash first. Open the app again: Crashlytics sends the report at startup, and it shows in Firebase console → Crashlytics within about 5 minutes.
