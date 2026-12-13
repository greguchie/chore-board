import { logger } from '../logger.js';
import { redis } from '../redis.js';
import { publishBoardEvent } from './events.js';

// Presence = who is viewing a board right now (has a WebSocket subscribed to it).
//
// Stored in Redis, not in memory, so every API instance sees the same answer.
// One sorted set per board; each member is "userId:connectionId" and its score
// is when that entry expires (ms). The WebSocket heartbeat (every 30s) pushes
// the expiry forward, so if an instance crashes without cleaning up, its
// entries simply age out after PRESENCE_TTL_MS (three missed heartbeats).
export const PRESENCE_TTL_MS = 90_000;

export const presenceKey = (boardId: string) => `presence:board:${boardId}:v1`;
const entry = (userId: string, connectionId: string) => `${userId}:${connectionId}`;

export type PresenceEntry = { boardId: string; userId: string; connectionId: string };

/** Distinct user ids currently viewing the board. Throws if Redis is down. */
export async function onlineUserIds(boardId: string): Promise<string[]> {
  const key = presenceKey(boardId);
  const [, members] = await Promise.all([
    redis.zremrangebyscore(key, '-inf', Date.now()), // drop expired entries first
    redis.zrangebyscore(key, Date.now(), '+inf'),
  ]);
  // Two devices (two connections) for one user still count as one person.
  return [...new Set(members.map((m) => m.split(':')[0]!))].sort();
}

/** Record (or refresh) connections as present. */
export async function markPresent(entries: PresenceEntry[]): Promise<void> {
  if (entries.length === 0) return;
  const expiresAt = Date.now() + PRESENCE_TTL_MS;
  const pipeline = redis.pipeline();
  for (const { boardId, userId, connectionId } of entries) {
    const key = presenceKey(boardId);
    pipeline.zadd(key, expiresAt, entry(userId, connectionId));
    // The whole key also expires, so a board nobody visits again leaves nothing behind.
    pipeline.pexpire(key, PRESENCE_TTL_MS);
  }
  await pipeline.exec();
}

async function markAbsent({ boardId, userId, connectionId }: PresenceEntry): Promise<void> {
  await redis.zrem(presenceKey(boardId), entry(userId, connectionId));
}

/** Tell the board's subscribers the full list of who's here. A snapshot, not a diff,
 * so a client that missed an earlier event is correct again after the next one. */
async function announce(boardId: string, actorId: string | null): Promise<void> {
  const online = await onlineUserIds(boardId);
  publishBoardEvent(boardId, 'presence.changed', { online }, actorId);
}

// Everything below is fire-and-forget: presence is a nice-to-have, so a Redis
// problem is logged and never breaks the WebSocket or a request.
function safely(what: string, context: Record<string, unknown>, work: () => Promise<void>): void {
  work().catch((err: unknown) => logger.warn({ err, ...context }, `Presence: ${what} failed`));
}

export function joinBoard(presence: PresenceEntry): void {
  safely('join', { boardId: presence.boardId }, async () => {
    await markPresent([presence]);
    await announce(presence.boardId, presence.userId);
  });
}

export function leaveBoard(presence: PresenceEntry): void {
  safely('leave', { boardId: presence.boardId }, async () => {
    await markAbsent(presence);
    await announce(presence.boardId, presence.userId);
  });
}

/** Board deleted: forget everyone on it. No announcement; nobody is subscribed any more. */
export function clearBoard(boardId: string): void {
  safely('clear', { boardId }, async () => {
    await redis.del(presenceKey(boardId));
  });
}

/** Heartbeat: keep this instance's live connections present, and announce any
 * board where entries expired (e.g. another instance crashed). */
export function refreshPresence(entries: PresenceEntry[]): void {
  safely('refresh', { connections: entries.length }, async () => {
    await markPresent(entries);
    const boards = [...new Set(entries.map((e) => e.boardId))];
    const now = Date.now();
    const removed = await Promise.all(
      boards.map((boardId) => redis.zremrangebyscore(presenceKey(boardId), '-inf', now)),
    );
    await Promise.all(
      boards.filter((_, i) => removed[i]! > 0).map((boardId) => announce(boardId, null)),
    );
  });
}
