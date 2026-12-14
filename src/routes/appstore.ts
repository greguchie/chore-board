import { Router } from "express";
import { z } from "zod";
import { appStore, AppStoreVerificationError } from "../appstore/index.js";
import { createNotificationHandler } from "../appstore/notifications.js";
import { pool } from "../db.js";
import { logger } from "../logger.js";

export const appStoreRouter = Router();

const log = logger.child({ component: "appstore-notifications" });
const handleNotification = createNotificationHandler({ verifier: appStore, db: pool });

const body = z.object({ signedPayload: z.string().min(1).max(60_000) });

// App Store Server Notifications v2: the "App Store Server Notifications URL"
// in App Store Connect points here. Apple calls it, not a user, so there's no
// login: Apple's signature is the authentication. Apple retries (with backoff,
// for days) until it gets a 2xx, so:
// - 200 once the notification is stored, and also for a repeat or one with nothing to change;
// - 400 for anything that isn't genuinely Apple's (Apple never sends that);
// - 500 if we fail to store it, so Apple tries again later.
appStoreRouter.post("/notifications", async (req, res) => {
  const parsed = body.safeParse(req.body);
  if (!parsed.success) {
    res.status(400).json({ error: "Invalid input", details: parsed.error.issues });
    return;
  }
  try {
    const result = await handleNotification(parsed.data.signedPayload);
    log.info(
      {
        notificationUUID: result.notification.notificationUUID,
        type: result.notification.notificationType,
        subtype: result.notification.subtype,
        environment: (result.notification.data ?? result.notification.summary)?.environment,
        originalTransactionId: result.originalTransactionId,
        outcome: result.outcome,
        reason: result.reason,
      },
      "App Store notification",
    );
    res.json({ received: true });
  } catch (err) {
    if (!(err instanceof AppStoreVerificationError)) throw err;
    log.warn({ reason: err.message }, "Rejected App Store notification: verification failed");
    res.status(400).json({ error: "This notification couldn't be verified", code: "invalid_notification" });
  }
});
