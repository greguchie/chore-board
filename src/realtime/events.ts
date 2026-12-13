import { randomUUID } from 'node:crypto';
import { Redis } from 'ioredis';
import { z } from 'zod';
import { logger } from '../logger.js';
import { redis } from '../redis.js';

// One channel for every board. Each API instance subscribes once and fans events
// out to its own sockets, so a write on instance A reaches sockets on instance B.
// Bump v1 if the event shape ever changes incompatibly.
export const BOARD_EVENTS_CHANNEL = 'chore-board:board-events:v1';

export const boardEventNames = [
  'task.created',
  'task.updated',
  'task.deleted',
  'member.added',
  'member.updated',
  'member.removed',
  'board.updated',
  'board.deleted',
  'presence.changed',
] as const;
export type BoardEventName = (typeof boardEventNames)[number];

// Anything arriving on the channel is checked against this before it reaches a socket.
const boardEventSchema = z.object({
  id: z.uuid(), // lets clients ignore an event they've already applied
  boardId: z.uuid(),
  name: z.enum(boardEventNames),
  data: z.record(z.string(), z.unknown()),
  actorId: z.uuid().nullable(), // who made the change, so the app can skip its own echoes
  occurredAt: z.iso.datetime(),
});
export type BoardEvent = z.infer<typeof boardEventSchema>;

// Fire-and-forget: the database write has already succeeded, so a Redis problem
// must never turn it into a failed request. Uses the shared connection, which has
// its offline queue off, so this fails fast instead of piling up while Redis is down.
export function publishBoardEvent(
  boardId: string,
  name: BoardEventName,
  data: Record<string, unknown>,
  actorId: string | null,
): void {
  const event: BoardEvent = {
    id: randomUUID(),
    boardId,
    name,
    data,
    actorId,
    occurredAt: new Date().toISOString(),
  };
  try {
    redis.publish(BOARD_EVENTS_CHANNEL, JSON.stringify(event)).catch((err: unknown) => {
      logger.warn({ err, boardId, event: name }, 'Board event not published');
    });
  } catch (err) {
    logger.warn({ err, boardId, event: name }, 'Board event not published');
  }
}

// A connection in subscribe mode can't run normal commands, so it gets its own.
// Unlike the shared one, it queues commands and retries forever: it should come
// back by itself after a Redis restart (ioredis re-subscribes automatically).
export function startBoardEventSubscriber(onEvent: (event: BoardEvent) => void): Redis {
  const subscriber = redis.duplicate({
    enableOfflineQueue: true,
    maxRetriesPerRequest: null,
  });
  const log = logger.child({ component: 'board-events' });

  let isDown = false;
  subscriber.on('ready', () => {
    if (isDown) log.info('Board event subscriber reconnected');
    isDown = false;
  });
  subscriber.on('error', (err) => {
    if (isDown) return;
    isDown = true;
    log.error({ err }, 'Board event subscriber lost Redis; reconnecting');
  });

  subscriber.subscribe(BOARD_EVENTS_CHANNEL).then(
    () => log.info({ channel: BOARD_EVENTS_CHANNEL }, 'Subscribed to board events'),
    (err: unknown) => log.error({ err }, 'Could not subscribe to board events'),
  );

  subscriber.on('message', (channel, raw) => {
    if (channel !== BOARD_EVENTS_CHANNEL) return;
    let parsed: unknown;
    try {
      parsed = JSON.parse(raw);
    } catch {
      log.warn('Ignored board event: not JSON');
      return;
    }
    const event = boardEventSchema.safeParse(parsed);
    if (!event.success) {
      log.warn({ issues: event.error.issues.length }, 'Ignored board event: invalid shape');
      return;
    }
    try {
      onEvent(event.data);
    } catch (err) {
      log.error({ err, eventId: event.data.id }, 'Board event handler failed');
    }
  });

  return subscriber;
}
