import { Router } from "express";
import { getEntitlements } from "../entitlements/index.js";

export const entitlementsRouter = Router();

// The logged-in user's plan and limits. The app uses this to decide whether to
// show the upgrade screen; the server enforces the same rules on every write.
entitlementsRouter.get("/", async (_req, res) => {
  res.json(await getEntitlements(res.locals.userId));
});
