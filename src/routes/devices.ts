import { Router } from "express";
import { z } from "zod";
import { config } from "../config.js";
import { pool } from "../db.js";

// Mounted at /devices behind requireAuth: a logged-in user registers the device
// they're using so it can receive their push notifications.
export const devicesRouter = Router();

// APNs tokens are hex (64 chars today; Apple says not to rely on the length).
const apnsToken = z.string().regex(/^[0-9a-fA-F]{64,200}$/).transform((t) => t.toLowerCase());
// Development stand-in from the iOS Simulator: "simulator-<uuid>".
const simulatorToken = z.string().regex(/^simulator-[0-9a-f-]{36}$/);

const registerDevice = z.discriminatedUnion("environment", [
  z.object({ environment: z.enum(["sandbox", "production"]), token: apnsToken }),
  z.object({ environment: z.literal("simulator"), token: simulatorToken }),
]);
const tokenParams = z.object({ token: z.string().min(1).max(200) });

// Idempotent upsert, answered with 204. If the device was registered to someone
// else (they logged out, you logged in), it now belongs to you: pushes follow
// whoever is logged in on the device.
devicesRouter.post("/", async (req, res) => {
  const body = registerDevice.safeParse(req.body);
  if (!body.success) {
    res.status(400).json({ error: "Invalid input", details: body.error.issues });
    return;
  }
  if (body.data.environment === "simulator" && config.NODE_ENV === "production") {
    res.status(400).json({ error: "Simulator devices aren't accepted here" });
    return;
  }
  await pool.query(
    `INSERT INTO device_tokens (user_id, token, environment) VALUES ($1, $2, $3)
     ON CONFLICT (token) DO UPDATE
       SET user_id = EXCLUDED.user_id, environment = EXCLUDED.environment, last_seen_at = now()`,
    [res.locals.userId, body.data.token, body.data.environment],
  );
  res.status(204).end();
});

// On logout: stop sending this user's notifications to this device.
// Always 204, and only your own registration can be removed.
devicesRouter.delete("/:token", async (req, res) => {
  const params = tokenParams.safeParse(req.params);
  if (!params.success) {
    res.status(400).json({ error: "Invalid token" });
    return;
  }
  await pool.query("DELETE FROM device_tokens WHERE token = $1 AND user_id = $2", [
    params.data.token.toLowerCase(),
    res.locals.userId,
  ]);
  res.status(204).end();
});
