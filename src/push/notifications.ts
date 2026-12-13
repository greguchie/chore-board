import { pool } from "../db.js";
import { logger } from "../logger.js";
import { sendToUser } from "./index.js";

type TaskAssigned = {
  boardId: string;
  taskId: string;
  title: string;
  assigneeMemberId: string; // a membership id, as stored on tasks
  actorUserId: string;
};

/** "Sam assigned you “Take out the bins”". Fire-and-forget, like board events:
 * the task was saved, so a push problem must never fail the request. */
export function notifyTaskAssigned(change: TaskAssigned): void {
  send(change).catch((err: unknown) =>
    logger.warn({ err, boardId: change.boardId, taskId: change.taskId }, "Assignment push failed"),
  );
}

async function send({ boardId, taskId, title, assigneeMemberId, actorUserId }: TaskAssigned) {
  const { rows } = await pool.query<{ userId: string; boardName: string; actorName: string | null }>(
    `SELECT m.user_id AS "userId", b.name AS "boardName",
            (SELECT display_name FROM users WHERE id = $3) AS "actorName"
     FROM members m JOIN boards b ON b.id = m.board_id
     WHERE m.id = $1 AND m.board_id = $2`,
    [assigneeMemberId, boardId, actorUserId],
  );
  const target = rows[0];
  // Nobody to tell, or you assigned the task to yourself.
  if (!target || target.userId === actorUserId) return;

  await sendToUser(target.userId, {
    title: target.boardName,
    body: `${target.actorName ?? "Someone"} assigned you “${title}”`,
    boardId,
    taskId,
  });
}
