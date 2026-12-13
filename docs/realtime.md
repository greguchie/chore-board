# Real-time protocol

How a client gets live board updates from the Chore Board API: what to send, what
comes back, and what to do when the connection drops. The machine-readable version
is in [`openapi.yaml`](../openapi.yaml): the `/ws` operation plus the
`WsClientMessage`, `WsServerMessage` and `WsBoardEvent` schemas, browsable at
`/docs` in development.

## How it fits together

```mermaid
flowchart LR
    A[iOS app A] -- "PATCH /boards/:id/tasks/:id" --> API1[API instance 1]
    API1 -- "1. write" --> PG[(PostgreSQL)]
    API1 -- "2. PUBLISH event" --> R[(Redis pub/sub<br/>chore-board:board-events:v1)]
    R -- "3. message" --> API1
    R -- "3. message" --> API2[API instance 2]
    API1 -- "4. WebSocket" --> A
    API2 -- "4. WebSocket" --> B[iOS app B]
```

1. A REST write succeeds in PostgreSQL first. The event is only published after
   that, so clients never hear about a change that didn't happen.
2. The route publishes one event to a single Redis channel. Publishing is
   fire-and-forget: if Redis is down, the write still succeeds and only the live
   update is lost.
3. Every API instance subscribes to that channel, so a write handled by instance 1
   reaches sockets connected to instance 2. This lets the API scale past one server.
4. Each instance forwards the event to its own sockets that subscribed to that board.

REST stays the source of truth. The socket only says "something changed".

## Connecting

```
GET /ws HTTP/1.1
Connection: Upgrade
Upgrade: websocket
Authorization: Bearer <access token>
```

- The token goes in a header, never the URL, so it can't end up in access logs.
- It's checked **before** the upgrade. A missing, invalid or expired token gets a
  plain `HTTP 401` and no socket.
- On success the server sends `{"type":"welcome","userId":"…"}`.
- Messages are JSON text frames, at most 16 KB each.

### Close codes

| Code | Meaning | What the client should do |
|------|---------|---------------------------|
| `4001` | The access token expired (sent the moment it does) | Refresh the token, reconnect at once |
| `1006` (no close frame) | Network drop, missed heartbeats, or the server restarted | Reconnect with backoff |
| anything else | Unexpected | Reconnect with backoff |

## Client → server

| Message | Effect |
|---------|--------|
| `{"type":"subscribe","boardId":"<uuid>"}` | Start receiving that board's events. Members only. Up to 50 boards per connection. Board ids are case-insensitive. |
| `{"type":"unsubscribe","boardId":"<uuid>"}` | Stop receiving them. |
| `{"type":"ping"}` | Server answers `{"type":"pong"}`. Useful for detecting dead connections from the client side. |

## Server → client

| Message | When |
|---------|------|
| `welcome` `{userId}` | Right after connecting |
| `subscribed` `{boardId}` | Subscription confirmed (also if you were already subscribed) |
| `unsubscribed` `{boardId}` | Reply to your `unsubscribe` |
| `unsubscribed` `{boardId, reason}` | The server ended it: `removed_from_board` or `board_deleted`. Sent right after the matching event. |
| `pong` | Reply to `ping` |
| `error` `{message, boardId?}` | Message rejected: `Messages must be JSON`, `Invalid message`, `Too many subscriptions`, `Board not found`, `Could not subscribe, try again` |
| `event` | Something changed on a subscribed board (below) |

Subscribing to a board you're not a member of gives `Board not found`, the same
answer as for a board that doesn't exist. This matches the REST API, which returns
404 rather than 403, so non-members can't discover which boards exist.

## Events

```json
{
  "type": "event",
  "id": "0b6c1e3a-…",
  "boardId": "d5a4ab93-…",
  "name": "task.updated",
  "data": { "task": { "id": "…", "title": "Bins (Tuesday)", "updatedAt": "…" } },
  "actorId": "3f02a8f5-…",
  "occurredAt": "2026-12-13T12:00:00.000Z"
}
```

| `name` | `data` | Notes |
|--------|--------|-------|
| `task.created` | `{task}` | Full task, as REST returns it |
| `task.updated` | `{task}` | Full task after the change |
| `task.deleted` | `{taskId}` | |
| `member.added` | `{member}` | Also after an invite is accepted |
| `member.updated` | `{member}` | Role change |
| `member.removed` | `{memberId, userId}` | The removed user then gets `unsubscribed` / `removed_from_board` |
| `board.updated` | `{board}` | Without `myRole`, which is different for each member |
| `board.deleted` | `{boardId}` | Everyone then gets `unsubscribed` / `board_deleted` |
| `presence.changed` | `{online: [userId]}` | Full snapshot of who's viewing, not a diff |

`actorId` is the user who made the change. It's `null` when nobody did, such as
when presence entries expire. The sender gets its own events too ("echoes").

### Delivery guarantees, and how a client copes

Events are **at most once** with **no replay**: Redis pub/sub doesn't store
messages, so anything published while a client is disconnected is gone. Clients
must handle that:

- **After every (re)connect, reload the board over REST** and then apply events on
  top. The iOS app's `RealtimeClient` sends a `.resync` for this.
- **Apply events idempotently.** The iOS app keeps whichever copy of a task has the
  newer `updatedAt`, so echoes and duplicates do nothing.
- **Presence is a full snapshot**, so a missed `presence.changed` is fixed by the
  next one. `GET /boards/:boardId/presence` gives the current list on demand.

At most once keeps the server simple, and it's enough here because REST is the
source of truth. If replay were needed, the next step would be Redis Streams with
a per-client last-seen id.

## Presence ("Here now")

- Each subscribed connection is one entry in a Redis sorted set per board
  (`presence:board:<id>:v1`). Its score is the entry's expiry time.
- The 30-second heartbeat pushes the expiry 90 seconds ahead. If an instance
  crashes without cleaning up, its entries age out within 90 seconds, and the
  sweep that removes them publishes `presence.changed`.
- `online` lists distinct user ids. Two devices for one person count once.

## Heartbeats

- Every 30 seconds the server sends a WebSocket ping frame. A connection that
  didn't answer the previous ping is terminated. Phones often lose signal without
  closing the TCP connection, and this cleans those up.
- The iOS app also sends `{"type":"ping"}` every 25 seconds, so it notices a dead
  connection from its side too.

## Trying it by hand

```bash
TOKEN=<access token> BOARD_ID=<board uuid> node scripts/ws-listen.mjs
```

This prints every message for that board. Change a task over REST (Postman, curl
or the app) and watch the event arrive.

## Related

- Push notifications, for when the app isn't open: `POST /devices` in the OpenAPI
  spec, and [`ios/push-samples/`](../ios/push-samples/README.md).
- Cache invalidation: task-list caching (`X-Cache`) is cleared before the event is
  published, so a client that reloads in response to an event gets fresh data.
