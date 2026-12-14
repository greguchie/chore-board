import { createServer, request, type Server } from "node:http";
import type { AddressInfo, Socket } from "node:net";
import { pino } from "pino";
import { afterEach, describe, expect, it, vi } from "vitest";
import { WebSocket, WebSocketServer } from "ws";
import { closeRealtime } from "../src/realtime/server.js";
import { closeHttpServer, createShutdown } from "../src/shutdown.js";

const log = pino({ level: "silent" });

describe("createShutdown", () => {
  it("runs the steps in order, then exits 0", async () => {
    const order: string[] = [];
    const exit = vi.fn();
    const shutdown = createShutdown({
      log,
      exit,
      timeoutMs: 1000,
      steps: [
        { name: "http", run: async () => void order.push("http") },
        { name: "redis", run: () => void order.push("redis") },
        { name: "postgres", run: async () => void order.push("postgres") },
      ],
    });

    await shutdown("SIGTERM");

    expect(order).toEqual(["http", "redis", "postgres"]);
    expect(exit).toHaveBeenCalledExactlyOnceWith(0);
  });

  it("keeps going when a step fails, so later connections still close", async () => {
    const closedPostgres = vi.fn();
    const exit = vi.fn();
    const shutdown = createShutdown({
      log,
      exit,
      timeoutMs: 1000,
      steps: [
        { name: "redis", run: async () => Promise.reject(new Error("Redis is down")) },
        { name: "postgres", run: closedPostgres },
      ],
    });

    await shutdown("SIGTERM");

    expect(closedPostgres).toHaveBeenCalledOnce();
    expect(exit).toHaveBeenCalledExactlyOnceWith(0);
  });

  it("exits 1 when the steps take longer than the timeout", async () => {
    const exit = vi.fn();
    const shutdown = createShutdown({
      log,
      exit,
      timeoutMs: 50,
      steps: [{ name: "stuck", run: () => new Promise(() => {}) }],
    });

    void shutdown("SIGTERM");
    await vi.waitFor(() => expect(exit).toHaveBeenCalledExactlyOnceWith(1), { timeout: 1000 });
  });

  it("exits 1 at once on a second signal, without running the steps again", async () => {
    const step = vi.fn(() => new Promise(() => {}));
    const exit = vi.fn();
    const shutdown = createShutdown({ log, exit, timeoutMs: 10_000, steps: [{ name: "slow", run: step }] });

    void shutdown("SIGINT");
    await shutdown("SIGINT");

    expect(step).toHaveBeenCalledOnce();
    expect(exit).toHaveBeenCalledExactlyOnceWith(1);
  });
});

// Real servers on random local ports.
const servers: Server[] = [];
afterEach(() => {
  for (const server of servers.splice(0)) server.closeAllConnections?.();
});

function listen(server: Server): Promise<number> {
  servers.push(server);
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve((server.address() as AddressInfo).port)));
}

function get(port: number): Promise<{ status: number; body: string }> {
  return new Promise((resolve, reject) => {
    request({ host: "127.0.0.1", port, path: "/" }, (res) => {
      let body = "";
      res.on("data", (chunk: Buffer) => (body += chunk.toString()));
      res.on("end", () => resolve({ status: res.statusCode ?? 0, body }));
    })
      .on("error", reject)
      .end();
  });
}

describe("closeHttpServer", () => {
  it("lets an in-flight request finish but refuses new connections", async () => {
    let requestArrived!: () => void;
    const arrived = new Promise<void>((resolve) => (requestArrived = resolve));
    const server = createServer((_req, res) => {
      requestArrived();
      setTimeout(() => res.end("finished"), 200); // a slow request
    });
    const port = await listen(server);

    const inFlight = get(port);
    await arrived;
    const closed = closeHttpServer(server);

    await expect(get(port)).rejects.toMatchObject({ code: "ECONNREFUSED" });
    await expect(inFlight).resolves.toEqual({ status: 200, body: "finished" });
    await expect(closed).resolves.toBeUndefined();
  });
});

describe("closeRealtime", () => {
  async function wsServer() {
    const server = createServer();
    const wss = new WebSocketServer({ server });
    const port = await listen(server);
    return { wss, url: `ws://127.0.0.1:${port}` };
  }

  async function connect(url: string): Promise<WebSocket> {
    const ws = new WebSocket(url);
    await new Promise((resolve, reject) => ws.once("open", resolve).once("error", reject));
    return ws;
  }

  it("closes clients with 1001 (going away) so they reconnect elsewhere", async () => {
    const { wss, url } = await wsServer();
    const client = await connect(url);
    const closedWith = new Promise<{ code: number; reason: string }>((resolve) =>
      client.once("close", (code, reason) => resolve({ code, reason: reason.toString() })),
    );

    await closeRealtime(wss, 1000);

    await expect(closedWith).resolves.toEqual({ code: 1001, reason: "Server shutting down" });
    expect(wss.clients.size).toBe(0);
  });

  it("cuts off a client that doesn't answer within the grace period", async () => {
    const { wss, url } = await wsServer();
    const client = await connect(url);
    // Stop reading, so this client never sees the close frame or answers it.
    (client as unknown as { _socket: Socket })._socket.pause();

    const started = Date.now();
    await closeRealtime(wss, 100);

    const elapsed = Date.now() - started;
    expect(elapsed).toBeGreaterThanOrEqual(90); // it really waited for the silent client
    expect(elapsed).toBeLessThan(1000);
    expect(wss.clients.size).toBe(0);
    client.terminate();
  });
});
