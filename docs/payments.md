# Payments: how Premium is granted

Premium is a StoreKit 2 auto-renewable subscription (`…premium.monthly`, `…premium.yearly`, one subscription group). The **server** decides who has Premium, from data Apple signed. It never takes the app's word for it.

```
 iPhone (StoreKit 2)                     Chore Board API                        App Store
 ───────────────────                     ───────────────                        ─────────
 purchase / restore ── signed tx ──▶ POST /subscriptions ──┐
                                                           ├─▶ subscriptions table ──▶ GET /entitlements
 (app closed)            Apple ── signed notification ──▶ POST /appstore/notifications
```

## Two ways in

| | `POST /subscriptions` | `POST /appstore/notifications` |
|---|---|---|
| Caller | the app, logged in | Apple, no login |
| Sends | one signed transaction | a signed notification holding a signed transaction and renewal info |
| When | purchase, renewal seen by the app, Restore Purchases, unfinished transactions at launch | renewals, expiry, refunds, revocations, billing problems, even if the app is never opened again |
| Trust rules | replays can't shorten a subscription or undo a refund | Apple's latest word wins, ordered by expiry then `signedDate`; repeats de-duplicated by `notificationUUID` |

Both bind a subscription to an account through `appAccountToken`: the app sets it to the user's id on every purchase, and Apple signs it.

## Verification (`src/appstore/verify.ts`)

Every JWS must:

1. use ES256 and carry its certificate chain in `x5c`;
2. chain to a pinned root: **Apple Root CA - G3** for `Production`/`Sandbox` (exactly leaf, then Apple intermediate, then root, with Apple's marker extensions `1.2.840.113635.100.6.11.1` on the leaf and `…6.2.1` on the intermediate), or, in development only, Xcode's StoreKit testing certificate (`APPSTORE_XCODE_CERTS`) for `Xcode`;
3. have certificates that were valid at its `signedDate`, which can't be in the future;
4. be for our bundle id, in an environment its root is trusted for.

The G3 certificate is embedded in `src/appstore/apple-root-ca-g3.ts` and checked against Apple's published SHA-256 fingerprint at startup. Sandbox is trusted in production too, because App Review buys with sandbox accounts. Online revocation (OCSP) checks are not done, which matches the default of Apple's App Store Server Library.

## Billing grace period

When a renewal payment fails, Apple can keep the subscription working for a while (`DID_FAIL_TO_RENEW` / `GRACE_PERIOD`). The renewal info carries `gracePeriodExpiresDate`, stored as `grace_period_expires_at`. Premium lasts until the later of that date and `expires_at`.

## Setup once the paid Apple Developer account exists

1. App Store Connect → the app → App Information → **App Store Server Notifications**: set the Production and Sandbox URLs to `https://<api host>/appstore/notifications`, Version 2.
2. Send a test notification (App Store Server API "Request a Test Notification", or the button in App Store Connect). The API logs `App Store notification` with `type: TEST, outcome: ignored`.
3. No new secrets are needed for this. Calling the App Store Server API ourselves (e.g. to look up a transaction) would need an in-app purchase key; that's not part of this step.

## Testing

- `npm test` (Vitest): `test/appstore-verify.test.ts` covers the verifier's rules, using a throwaway CA shaped like Apple's (generated with `openssl` at test time, see `test/helpers/appstore-signer.ts`). `test/appstore-notifications.test.ts` runs the notification handler against the real database: subscribe, renew, refund and reversal, late delivery, grace period, repeats, unknown accounts.
- `npm run test:api` (Newman): the HTTP side (no login needed, forged notifications refused, 64 KB cap).
- iOS: `RestorePurchasesTests` in `PlanTests.swift`.
