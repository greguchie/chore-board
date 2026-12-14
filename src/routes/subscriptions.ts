import { Router } from "express";
import { z } from "zod";
import { pool } from "../db.js";
import { logger } from "../logger.js";
import { appStore, AppStoreVerificationError } from "../appstore/index.js";
import { getEntitlements } from "../entitlements/index.js";
import { isPremiumSubscription, recordAppTransaction } from "../entitlements/subscriptions.js";

export const subscriptionsRouter = Router();

const body = z.object({ signedTransaction: z.string().min(1).max(9000) });

// The app sends each StoreKit 2 transaction it gets (purchase, renewal,
// restore, ...).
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
    tx = await appStore.transaction(parsed.data.signedTransaction);
  } catch (err) {
    if (!(err instanceof AppStoreVerificationError)) throw err;
    log.warn({ reason: err.message }, "Rejected purchase: verification failed");
    res.status(400).json({ error: "This purchase couldn't be verified", code: "invalid_transaction" });
    return;
  }

  if (!isPremiumSubscription(tx)) {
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

  await recordAppTransaction(userId, tx);
  log.info(
    { productId: tx.productId, environment: tx.environment, originalTransactionId: tx.originalTransactionId,
      transactionId: tx.transactionId },
    "Subscription recorded",
  );
  res.json(await getEntitlements(userId));
});
