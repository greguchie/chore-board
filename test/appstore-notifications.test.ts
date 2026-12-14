import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { createNotificationHandler } from "../src/appstore/notifications.js";
import { AppStoreVerificationError, createAppStoreVerifier } from "../src/appstore/verify.js";
import { pool } from "../src/db.js";
import { getEntitlements } from "../src/entitlements/index.js";
import { recordAppTransaction } from "../src/entitlements/subscriptions.js";
import { BUNDLE_ID, createTestCa, DAY, notificationPayload, type TestCa, transactionPayload } from "./helpers/appstore-signer.js";

// Integration tests: the real handler against the real database (DATABASE_URL),
// with a test certificate authority in place of Apple's root.

let ca: TestCa;
let handle: ReturnType<typeof createNotificationHandler>;
const userIds: string[] = [];
const originalTransactionIds: string[] = [];

beforeAll(() => {
  ca = createTestCa();
  const verifier = createAppStoreVerifier({
    bundleId: BUNDLE_ID,
    anchors: [{ cert: ca.root, environments: ["Production", "Sandbox"], appleChain: true }],
  });
  handle = createNotificationHandler({ verifier, db: pool });
});

afterAll(async () => {
  await pool.query("DELETE FROM appstore_notifications WHERE original_transaction_id = ANY($1)", [originalTransactionIds]);
  await pool.query("DELETE FROM users WHERE id = ANY($1)", [userIds]);   // cascades to subscriptions
  await pool.end();
  ca.cleanup();
});

async function newUser(): Promise<string> {
  const { rows } = await pool.query(
    `INSERT INTO users (email, display_name, password_hash) VALUES ($1, 'Notification Test', 'not-a-real-hash')
     RETURNING id`,
    [`notifications.${randomUUID()}@example.com`],
  );
  userIds.push(rows[0].id);
  return rows[0].id;
}

/** One subscription of `userId`; each call to `send` is a new notification about it. */
function subscription(userId: string | undefined) {
  const originalTransactionId = `2000000${Math.floor(Math.random() * 1e9)}`;
  originalTransactionIds.push(originalTransactionId);
  const tx = (overrides: Record<string, unknown> = {}) =>
    transactionPayload({ originalTransactionId, transactionId: originalTransactionId, appAccountToken: userId, ...overrides });

  return {
    originalTransactionId,
    tx,
    /** Builds and signs a notification. `at` = seconds after now (Apple's signedDate). */
    async signed(type: string, options: { tx?: Record<string, unknown>; renewal?: Record<string, unknown>; subtype?: string; at?: number } = {}) {
      const signedDate = Date.now() + (options.at ?? 0) * 1000;
      const signedTransactionInfo = await ca.sign(tx({ signedDate, ...options.tx }));
      const signedRenewalInfo = options.renewal
        ? await ca.sign({ originalTransactionId, environment: "Sandbox", signedDate, ...options.renewal })
        : undefined;
      return ca.sign(notificationPayload(type, { signedTransactionInfo, signedRenewalInfo },
                                         { signedDate, subtype: options.subtype }));
    },
  };
}


describe("App Store Server Notifications", () => {
  it("unlocks Premium from SUBSCRIBED, even before the app reports the purchase", async () => {
    const user = await newUser();
    const sub = subscription(user);

    const result = await handle(await sub.signed("SUBSCRIBED", { subtype: "INITIAL_BUY" }));

    expect(result.outcome).toBe("applied");
    expect((await getEntitlements(user)).plan).toBe("premium");
  });

  it("applies a repeated delivery only once", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const notification = await sub.signed("SUBSCRIBED");

    expect((await handle(notification)).outcome).toBe("applied");
    expect((await handle(notification)).outcome).toBe("duplicate");
  });

  it("extends the subscription on DID_RENEW", async () => {
    const user = await newUser();
    const sub = subscription(user);
    await handle(await sub.signed("SUBSCRIBED"));
    const renewedUntil = Date.now() + 60 * DAY;

    await handle(await sub.signed("DID_RENEW", { tx: { transactionId: "renewal-1", expiresDate: renewedUntil }, at: 1 }));

    expect(new Date((await getEntitlements(user)).expiresAt!).getTime()).toBe(renewedUntil);
  });

  it("ends Premium on REFUND and restores it on REFUND_REVERSED", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const expiresDate = Date.now() + 30 * DAY;
    await handle(await sub.signed("SUBSCRIBED", { tx: { expiresDate } }));

    await handle(await sub.signed("REFUND", { tx: { expiresDate, revocationDate: Date.now() }, at: 1 }));
    expect((await getEntitlements(user)).plan).toBe("free");

    await handle(await sub.signed("REFUND_REVERSED", { tx: { expiresDate }, at: 2 }));
    expect((await getEntitlements(user)).plan).toBe("premium");
  });

  it("ignores a notification that arrives after a newer one", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const expiresDate = Date.now() + 30 * DAY;
    const subscribed = await sub.signed("SUBSCRIBED", { tx: { expiresDate }, at: 0 });
    const refund = await sub.signed("REFUND", { tx: { expiresDate, revocationDate: Date.now() }, at: 5 });

    await handle(refund);
    const late = await handle(subscribed);   // delivered late, signed earlier

    expect(late.outcome).toBe("ignored");
    expect(late.reason).toBe("older than what we already have");
    expect((await getEntitlements(user)).plan).toBe("free");
  });

  it("keeps Premium during a billing grace period, and ends it on EXPIRED", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const lapsed = { expiresDate: Date.now() - 60_000 };   // the renewal payment failed a minute ago

    await handle(await sub.signed("DID_FAIL_TO_RENEW", {
      subtype: "GRACE_PERIOD", tx: lapsed, renewal: { gracePeriodExpiresDate: Date.now() + 16 * DAY },
    }));
    expect((await getEntitlements(user)).plan).toBe("premium");

    await handle(await sub.signed("EXPIRED", { subtype: "BILLING_RETRY", tx: lapsed, renewal: {}, at: 1 }));
    expect((await getEntitlements(user)).plan).toBe("free");
  });

  it("doesn't let the app undo a refund by replaying the old transaction", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const expiresDate = Date.now() + 30 * DAY;
    await handle(await sub.signed("REFUND", { tx: { expiresDate, revocationDate: Date.now() } }));

    await recordAppTransaction(user, sub.tx({ expiresDate }) as Parameters<typeof recordAppTransaction>[1]);

    expect((await getEntitlements(user)).plan).toBe("free");
  });

  it("acknowledges, but ignores, notifications it can't act on", async () => {
    const sub = subscription(randomUUID());   // an account that doesn't exist
    const nobody = await handle(await sub.signed("SUBSCRIBED"));
    expect(nobody).toMatchObject({ outcome: "ignored", reason: "account no longer exists" });

    const test = await handle(await ca.sign(notificationPayload("TEST", {})));
    expect(test).toMatchObject({ outcome: "ignored", reason: "no transaction (e.g. a TEST or summary notification)" });
    await pool.query("DELETE FROM appstore_notifications WHERE notification_uuid = $1", [test.notification.notificationUUID]);
  });

  it("refuses renewal info that belongs to another subscription, and stores nothing", async () => {
    const user = await newUser();
    const sub = subscription(user);
    const other = await ca.sign({ originalTransactionId: "someone-else", environment: "Sandbox", signedDate: Date.now() });
    const payload = notificationPayload("DID_RENEW", {
      signedTransactionInfo: await ca.sign(sub.tx()), signedRenewalInfo: other,
    });

    await expect(handle(await ca.sign(payload))).rejects.toThrow(AppStoreVerificationError);
    const { rowCount } = await pool.query("SELECT 1 FROM appstore_notifications WHERE notification_uuid = $1",
                                          [payload.notificationUUID]);
    expect(rowCount).toBe(0);
    expect((await getEntitlements(user)).plan).toBe("free");
  });
});
