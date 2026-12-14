import { randomUUID } from "node:crypto";
import { once } from "node:events";
import type { Server } from "node:http";
import type { AddressInfo } from "node:net";
import { app } from "../../src/app.js";
import { pool } from "../../src/db.js";
import { redis } from "../../src/redis.js";

// HTTP-level integration tests: the real Express app on a random local port, the real
// database and Redis, called with fetch. Same path a client takes, minus the network.

export type Response = { status: number; body: any; headers: Headers };

export type TestUser = {
  id: string;
  email: string;
  password: string;
  accessToken: string;
  refreshToken: string;
};

export type Api = {
  request(method: string, path: string, options?: { token?: string; body?: unknown }): Promise<Response>;
  /** Signs up a fresh user (POST /users) and logs in (POST /auth/login). */
  signUp(name?: string): Promise<TestUser>;
  /** Deletes every user made here (and the boards they own), then closes connections. */
  close(): Promise<void>;
};

export async function startApi(): Promise<Api> {
  const server: Server = app.listen(0, "127.0.0.1");
  await once(server, "listening");
  const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const userIds: string[] = [];

  async function request(method: string, path: string, options: { token?: string; body?: unknown } = {}) {
    const headers: Record<string, string> = {};
    if (options.token) headers.authorization = `Bearer ${options.token}`;
    if (options.body !== undefined) headers["content-type"] = "application/json";
    const res = await fetch(base + path, {
      method,
      headers,
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
    });
    const text = await res.text();
    return { status: res.status, body: text ? JSON.parse(text) : undefined, headers: res.headers };
  }

  async function signUp(name = "Test User"): Promise<TestUser> {
    const email = `api-test.${randomUUID()}@example.com`;
    const password = randomUUID();
    const created = await request("POST", "/users", { body: { email, password, displayName: name } });
    if (created.status !== 201) throw new Error(`sign-up failed: ${created.status}`);
    userIds.push(created.body.id);
    const login = await request("POST", "/auth/login", { body: { email, password } });
    if (login.status !== 200) throw new Error(`login failed: ${login.status}`);
    return {
      id: created.body.id,
      email,
      password,
      accessToken: login.body.accessToken,
      refreshToken: login.body.refreshToken,
    };
  }

  async function close() {
    server.close();
    server.closeAllConnections();
    // Boards reference their owner, so remove them first (members and tasks cascade).
    await pool.query("DELETE FROM boards WHERE owner_id = ANY($1)", [userIds]);
    await pool.query("DELETE FROM users WHERE id = ANY($1)", [userIds]);
    await pool.end();
    redis.disconnect();
  }

  return { request, signUp, close };
}
