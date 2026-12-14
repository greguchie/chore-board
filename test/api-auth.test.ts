import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { startApi, type Api } from "./helpers/api.js";

// Sign-up, login, the requireAuth gate, refresh-token rotation with reuse detection,
// and logout, through the real HTTP API.

let api: Api;
beforeAll(async () => {
  api = await startApi();
});
afterAll(async () => {
  await api.close();
});

describe("sign-up", () => {
  it("creates the account and never returns the password hash", async () => {
    const user = await api.signUp("Ada");
    const me = await api.request("GET", "/users/me", { token: user.accessToken });

    expect(me.status).toBe(200);
    expect(me.body).toMatchObject({ id: user.id, email: user.email, displayName: "Ada" });
    expect(JSON.stringify(me.body)).not.toMatch(/password/i);
  });

  it("treats emails case-insensitively, so the same address can't sign up twice", async () => {
    const user = await api.signUp();
    const again = await api.request("POST", "/users", {
      body: { email: user.email.toUpperCase(), password: randomUUID(), displayName: "Copy" },
    });
    expect(again.status).toBe(409);
  });

  it("rejects invalid input with the reasons", async () => {
    const res = await api.request("POST", "/users", {
      body: { email: "not-an-email", password: "short", displayName: "" },
    });
    expect(res.status).toBe(400);
    expect(res.body.details.map((issue: { path: string[] }) => issue.path[0]).sort()).toEqual([
      "displayName",
      "email",
      "password",
    ]);
  });
});

describe("login", () => {
  it("returns an access token, a refresh token and the user", async () => {
    const user = await api.signUp("Grace");
    const res = await api.request("POST", "/auth/login", {
      body: { email: user.email.toUpperCase(), password: user.password },
    });
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({
      tokenType: "Bearer",
      accessToken: expect.any(String),
      refreshToken: expect.any(String),
      user: { id: user.id, email: user.email, displayName: "Grace" },
    });
  });

  it("gives the same answer for a wrong password and an unknown email", async () => {
    const user = await api.signUp();
    const wrongPassword = await api.request("POST", "/auth/login", {
      body: { email: user.email, password: "wrong-password" },
    });
    const unknownEmail = await api.request("POST", "/auth/login", {
      body: { email: `nobody.${randomUUID()}@example.com`, password: "wrong-password" },
    });
    expect(wrongPassword.status).toBe(401);
    expect(unknownEmail.status).toBe(401);
    expect(wrongPassword.body).toEqual(unknownEmail.body); // no account enumeration
  });
});

describe("requireAuth", () => {
  it("refuses a request without a token", async () => {
    const res = await api.request("GET", "/boards");
    expect(res).toMatchObject({ status: 401, body: { error: "Not authenticated" } });
  });

  it("refuses a token that wasn't signed by this server", async () => {
    const header = Buffer.from(JSON.stringify({ alg: "HS256", typ: "JWT" })).toString("base64url");
    const payload = Buffer.from(JSON.stringify({ sub: randomUUID(), exp: 9999999999 })).toString("base64url");
    const forged = `${header}.${payload}.${Buffer.from("not-the-secret").toString("base64url")}`;

    const res = await api.request("GET", "/boards", { token: forged });
    expect(res).toMatchObject({ status: 401, body: { error: "Invalid or expired token" } });
  });

  it("only lets you read your own account", async () => {
    const alice = await api.signUp();
    const bob = await api.signUp();
    expect((await api.request("GET", `/users/${alice.id}`, { token: alice.accessToken })).status).toBe(200);
    expect((await api.request("GET", `/users/${alice.id}`, { token: bob.accessToken })).status).toBe(403);
  });
});

describe("refresh tokens", () => {
  it("rotate: each refresh returns a new pair that works", async () => {
    const user = await api.signUp();
    const res = await api.request("POST", "/auth/refresh", { body: { refreshToken: user.refreshToken } });

    expect(res.status).toBe(200);
    expect(res.body.refreshToken).not.toBe(user.refreshToken);
    expect((await api.request("GET", "/users/me", { token: res.body.accessToken })).status).toBe(200);
  });

  it("revoke the whole session when an already-used token comes back", async () => {
    const user = await api.signUp();
    const first = await api.request("POST", "/auth/refresh", { body: { refreshToken: user.refreshToken } });
    const newest = first.body.refreshToken as string;

    // Someone replays the old token (as an attacker who stole it would)...
    const replay = await api.request("POST", "/auth/refresh", { body: { refreshToken: user.refreshToken } });
    expect(replay.status).toBe(401);

    // ...so the legitimate newest token is dead too: the session is over.
    const afterReplay = await api.request("POST", "/auth/refresh", { body: { refreshToken: newest } });
    expect(afterReplay.status).toBe(401);
  });

  it("refuse a token that was never issued", async () => {
    const res = await api.request("POST", "/auth/refresh", { body: { refreshToken: randomUUID() } });
    expect(res).toMatchObject({ status: 401, body: { error: "Invalid refresh token" } });
  });
});

describe("logout", () => {
  it("ends the session, so its refresh token stops working", async () => {
    const user = await api.signUp();
    expect((await api.request("POST", "/auth/logout", { body: { refreshToken: user.refreshToken } })).status).toBe(204);

    const res = await api.request("POST", "/auth/refresh", { body: { refreshToken: user.refreshToken } });
    expect(res.status).toBe(401);
  });

  it("answers 204 even for an unknown token, revealing nothing", async () => {
    const res = await api.request("POST", "/auth/logout", { body: { refreshToken: randomUUID() } });
    expect(res.status).toBe(204);
  });

  it("only ends that session: another login keeps working", async () => {
    const user = await api.signUp();
    const second = await api.request("POST", "/auth/login", { body: { email: user.email, password: user.password } });
    await api.request("POST", "/auth/logout", { body: { refreshToken: user.refreshToken } });

    const res = await api.request("POST", "/auth/refresh", { body: { refreshToken: second.body.refreshToken } });
    expect(res.status).toBe(200);
  });
});
