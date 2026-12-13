import { Router } from "express";
import { z } from "zod";
import { onlineUserIds } from "../realtime/presence.js";

// Mounted at /boards/:boardId/presence behind requireAuth + requireBoardMember,
// so only members can see who's viewing the board.
export const presenceRouter = Router({ mergeParams: true });

const boardParams = z.object({ boardId: z.uuid() });

presenceRouter.get("/", async (req, res) => {
  const params = boardParams.safeParse(req.params);
  if (!params.success) {
    res.status(400).json({ error: "Invalid board id" });
    return;
  }
  try {
    res.json({ online: await onlineUserIds(params.data.boardId) });
  } catch (err) {
    // Presence lives only in Redis. Saying "nobody is here" would be wrong, so say we don't know.
    req.log.warn({ err }, "Presence unavailable");
    res.status(503).json({ error: "Presence is temporarily unavailable" });
  }
});
