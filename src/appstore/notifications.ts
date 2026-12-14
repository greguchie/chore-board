import type { Pool } from "pg";
import { isPremiumSubscription, recordNotificationState } from "../entitlements/subscriptions.js";
import {
  AppStoreVerificationError,
  type AppStoreVerifier,
  type ServerNotification,
  type SignedRenewalInfo,
  type SignedTransaction,
} from "./verify.js";

// App Store Server Notifications v2. Apple POSTs one whenever a subscription
// changes: DID_RENEW, EXPIRED, REFUND, REVOKE, REFUND_REVERSED,
// DID_FAIL_TO_RENEW (with a billing grace period), DID_CHANGE_RENEWAL_STATUS,
// and so on. We don't branch on the type: every one carries Apple's signed
// view of the latest transaction (and renewal info), and we store that state.
// That makes types Apple adds later safe by default.

export type NotificationOutcome = "applied" | "ignored" | "duplicate";

export type NotificationResult = {
  outcome: NotificationOutcome;
  /** Why nothing changed, for the logs. */
  reason?: string;
  notification: ServerNotification;
  originalTransactionId?: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createNotificationHandler(deps: { verifier: AppStoreVerifier; db: Pool }) {
  const { verifier, db } = deps;

  return async function handleNotification(signedPayload: string): Promise<NotificationResult> {
    // Verify everything before touching the database: the notification itself,
    // then the transaction and renewal info signed inside it.
    const notification = await verifier.notification(signedPayload);
    if (!UUID.test(notification.notificationUUID)) throw new AppStoreVerificationError("bad notificationUUID");
    const environment = (notification.data ?? notification.summary)!.environment;

    let tx: SignedTransaction | null = null;
    let renewal: SignedRenewalInfo | null = null;
    if (notification.data?.signedTransactionInfo) {
      tx = await verifier.transaction(notification.data.signedTransactionInfo);
      if (tx.environment !== environment) throw new AppStoreVerificationError("transaction from another environment");
    }
    if (notification.data?.signedRenewalInfo) {
      renewal = await verifier.renewalInfo(notification.data.signedRenewalInfo);
      if (!tx || renewal.originalTransactionId !== tx.originalTransactionId || renewal.environment !== environment) {
        throw new AppStoreVerificationError("renewal info doesn't match the transaction");
      }
    }

    const client = await db.connect();
    try {
      await client.query("BEGIN");
      // Claim the notification first. If Apple already delivered it, stop here.
      const claimed = await client.query(
        `INSERT INTO appstore_notifications
           (notification_uuid, notification_type, subtype, environment, original_transaction_id, outcome, signed_at)
         VALUES ($1, $2, $3, $4, $5, 'ignored', to_timestamp($6 / 1000.0))
         ON CONFLICT (notification_uuid) DO NOTHING`,
        [notification.notificationUUID, notification.notificationType, notification.subtype ?? null, environment,
         tx?.originalTransactionId ?? null, notification.signedDate],
      );
      if (claimed.rowCount === 0) {
        await client.query("COMMIT");
        return { outcome: "duplicate", notification, originalTransactionId: tx?.originalTransactionId };
      }

      const reason = await apply(client, notification, tx, renewal);
      if (!reason) {
        await client.query(`UPDATE appstore_notifications SET outcome = 'applied' WHERE notification_uuid = $1`,
                           [notification.notificationUUID]);
      }
      await client.query("COMMIT");
      return {
        outcome: reason ? "ignored" : "applied",
        reason: reason ?? undefined,
        notification,
        originalTransactionId: tx?.originalTransactionId,
      };
    } catch (err) {
      // Nothing is half-recorded, and the error becomes a 500, so Apple retries.
      await client.query("ROLLBACK");
      throw err;
    } finally {
      client.release();
    }
  };
}

/** Stores Apple's view of the subscription. Returns why nothing changed, or null if it did. */
async function apply(
  client: Parameters<typeof recordNotificationState>[4],
  notification: ServerNotification,
  tx: SignedTransaction | null,
  renewal: SignedRenewalInfo | null,
): Promise<string | null> {
  if (!tx) return "no transaction (e.g. a TEST or summary notification)";
  if (!isPremiumSubscription(tx)) return "not a Premium subscription";
  // The app puts the user's id in every purchase (appAccountToken), and Apple
  // signs it, so it tells us whose subscription this is.
  const userId = tx.appAccountToken?.toLowerCase();
  if (!userId || !UUID.test(userId)) return "no account on the transaction";
  const { rowCount } = await client.query("SELECT 1 FROM users WHERE id = $1", [userId]);
  if (rowCount === 0) return "account no longer exists";

  const changed = await recordNotificationState(userId, tx, renewal, notification.signedDate, client);
  return changed ? null : "older than what we already have";
}
