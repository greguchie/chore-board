import type { PoolClient } from "pg";
import type { SignedRenewalInfo, SignedTransaction } from "../appstore/index.js";
import { pool } from "../db.js";
import { PREMIUM_PRODUCT_IDS } from "./index.js";

type Queryable = Pick<PoolClient, "query">;

/** Only our Premium auto-renewable subscriptions grant anything. */
export function isPremiumSubscription(tx: SignedTransaction): tx is SignedTransaction & { expiresDate: number } {
  return tx.type === "Auto-Renewable Subscription" && PREMIUM_PRODUCT_IDS.includes(tx.productId) && !!tx.expiresDate;
}

/**
 * A transaction the app sent us (POST /subscriptions).
 *
 * The app may replay anything it ever saw, so: an older transaction (smaller
 * expiry) never overwrites a newer one, and a refund sticks. Re-sending the
 * transaction as it was before the refund (same expiry, no revocationDate)
 * can't clear revoked_at. Only a newer transaction, or Apple itself (see
 * recordNotification), can.
 */
export async function recordAppTransaction(userId: string, tx: SignedTransaction & { expiresDate: number },
                                           db: Queryable = pool) {
  await db.query(
    `INSERT INTO subscriptions AS s
       (user_id, product_id, original_transaction_id, latest_transaction_id, environment, expires_at, revoked_at)
     VALUES ($1, $2, $3, $4, $5, to_timestamp($6 / 1000.0), to_timestamp($7 / 1000.0))
     ON CONFLICT (environment, original_transaction_id, user_id) DO UPDATE SET
       product_id = EXCLUDED.product_id,
       latest_transaction_id = EXCLUDED.latest_transaction_id,
       expires_at = EXCLUDED.expires_at,
       revoked_at = CASE
         WHEN EXCLUDED.expires_at > s.expires_at THEN EXCLUDED.revoked_at
         ELSE COALESCE(EXCLUDED.revoked_at, s.revoked_at)
       END,
       updated_at = now()
     WHERE EXCLUDED.expires_at >= s.expires_at`,
    [userId, tx.productId, tx.originalTransactionId, tx.transactionId, tx.environment,
     tx.expiresDate, tx.revocationDate ?? null],
  );
}

/**
 * The state Apple reports in a server notification. Apple is the source of
 * truth, so its latest word wins outright, including clearing a refund
 * (REFUND_REVERSED) and the billing grace period. "Latest" means the newest
 * period (expiry), then the newest signature: a notification delivered late
 * or out of order can't undo a newer one. Returns whether anything changed.
 */
export async function recordNotificationState(
  userId: string,
  tx: SignedTransaction & { expiresDate: number },
  renewal: SignedRenewalInfo | null,
  /** The notification's signedDate: when Apple sent this state. */
  signedAt: number,
  db: Queryable,
): Promise<boolean> {
  const { rowCount } = await db.query(
    `INSERT INTO subscriptions AS s
       (user_id, product_id, original_transaction_id, latest_transaction_id, environment, expires_at, revoked_at,
        grace_period_expires_at, notification_signed_at)
     VALUES ($1, $2, $3, $4, $5, to_timestamp($6 / 1000.0), to_timestamp($7 / 1000.0),
             to_timestamp($8 / 1000.0), to_timestamp($9 / 1000.0))
     ON CONFLICT (environment, original_transaction_id, user_id) DO UPDATE SET
       product_id = EXCLUDED.product_id,
       latest_transaction_id = EXCLUDED.latest_transaction_id,
       expires_at = EXCLUDED.expires_at,
       revoked_at = EXCLUDED.revoked_at,
       grace_period_expires_at = EXCLUDED.grace_period_expires_at,
       notification_signed_at = EXCLUDED.notification_signed_at,
       updated_at = now()
     WHERE EXCLUDED.expires_at > s.expires_at
        OR (EXCLUDED.expires_at = s.expires_at
            AND EXCLUDED.notification_signed_at >= COALESCE(s.notification_signed_at, '-infinity'))`,
    [userId, tx.productId, tx.originalTransactionId, tx.transactionId, tx.environment,
     tx.expiresDate, tx.revocationDate ?? null, renewal?.gracePeriodExpiresDate ?? null, signedAt],
  );
  return rowCount === 1;
}
