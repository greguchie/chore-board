import { Router } from "express";
import { z } from "zod";
import { pool } from "../db.js";
import { logger } from "../logger.js";
import { TransactionVerificationError, verifySignedTransaction } from "../appstore/index.js";
import { getEntitlements, PREMIUM_PRODUCT_IDS } from "../entitlements/index.js";

export const subscriptionsRouter = Router();

const body = z.object({ signedTransaction: z.string().min(1).max(9000) });

// The app sends each StoreKit 2 transaction it gets (purchase, renewal, ...).
// The server verifies Apple's signature itself and records the subscription;
// the app finishes the transaction only after this succeeds.
subscriptionsRouter.post("/", async (req, res) => {
  const parsed = body.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "Invalid input", details: parsed.error.issues });
    return;
  }
  const userId: string = res.locals.userId;
  const log = logger.child({ userId });

  let tx;
  try {
    tx = await verifySignedTransaction(parsed.data.signedTransaction);
  } catch (err) {
    if (!(err instanceof TransactionVerificationError)) throw err;
    log.warn({ reason: err.message }, "Rejected purchase: verification failed");
    res.status(400).json({ error: "This purchase couldn't be verified", code: "invalid_transaction" });
    return;
  }

  if (tx.type !== "Auto-Renewable Subscription" || !PREMIUM_PRODUCT_IDS.includes(tx.productId) || !tx.expiresDate) {
    log.warn({ productId: tx.productId, type: tx.type }, "Rejected purchase: not a Premium subscription");
    res.status(400).json({ error: "That isn't a Chore Board Premium subscription", code: "unknown_product" });
    return;
  }
  // The app puts the user's id in every purchase (appAccountToken), and Apple signs it.
  // So a transaction can only ever unlock the account that bought it.
  if (tx.appAccountToken?.toLowerCase() !== userId) {
    log.warn({ originalTransactionId: tx.originalTransactionId }, "Rejected purchase: belongs to another account");
    res.status(403).json({ error: "This purchase belongs to a different account", code: "transaction_account_mismatch" });
    return;
  }

  // Upsert. An older transaction (smaller expiry) never overwrites a newer one,
  // so replaying an old purchase can't shorten anything. And a refund sticks:
  // re-sending the same transaction as it was before the refund (same expiry,
  // no revocationDate) can't clear revoked_at. Only a newer transaction can.
  await pool.query(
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
  log.info(
    { productId: tx.productId, environment: tx.environment, originalTransactionId: tx.originalTransactionId,
      transactionId: tx.transactionId },
    "Subscription recorded",
  );
  res.json(await getEntitlements(userId));
});
