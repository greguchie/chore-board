import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { startApi, type Api, type TestUser } from "./helpers/api.js";

// Boards, roles (owner / admin / member), invites, tasks and the free-plan limit,
// through the real HTTP API. One board with one user in each role, plus an outsider.

let api: Api;
let owner: TestUser, admin: TestUser, member: TestUser, outsider: TestUser;
let boardId: string;

const as = (user: TestUser) => ({
  get: (path: string) => api.request("GET", path, { token: user.accessToken }),
  post: (path: string, body?: unknown) => api.request("POST", path, { token: user.accessToken, body: body ?? {} }),
  patch: (path: string, body: unknown) => api.request("PATCH", path, { token: user.accessToken, body }),
  delete: (path: string) => api.request("DELETE", path, { token: user.accessToken }),
});

async function join(user: TestUser, role: "admin" | "member") {
  const invite = await as(owner).post(`/boards/${boardId}/invites`, { role });
  expect(invite.status).toBe(201);
  const accepted = await as(user).post("/invites/accept", { token: invite.body.token });
  expect(accepted.status).toBe(200);
  return accepted.body;
}

/** The user's membership id on the board: what tasks store as assigneeId. */
async function memberId(user: TestUser): Promise<string> {
  const list = await as(owner).get(`/boards/${boardId}/members`);
  return list.body.find((m: { userId: string }) => m.userId === user.id).id;
}

beforeAll(async () => {
  api = await startApi();
  [owner, admin, member, outsider] = await Promise.all([
    api.signUp("Owner"),
    api.signUp("Admin"),
    api.signUp("Member"),
    api.signUp("Outsider"),
  ]);
  const board = await as(owner).post("/boards", { name: "Flat chores" });
  expect(board.status).toBe(201);
  boardId = board.body.id;
  await join(admin, "admin");
  await join(member, "member");
});

afterAll(async () => {
  await api.close();
});

describe("boards", () => {
  it("makes the creator the owner", async () => {
    const res = await as(owner).get(`/boards/${boardId}`);
    expect(res.body).toMatchObject({ id: boardId, name: "Flat chores", ownerId: owner.id, myRole: "owner" });
  });

  it("lists only the boards you belong to", async () => {
    expect((await as(member).get("/boards")).body.map((b: { id: string }) => b.id)).toContain(boardId);
    expect((await as(outsider).get("/boards")).body).toEqual([]);
  });

  it("answers 404, not 403, to non-members, so a board's existence never leaks", async () => {
    expect((await as(outsider).get(`/boards/${boardId}`)).status).toBe(404);
    expect((await as(outsider).get(`/boards/${boardId}/tasks`)).status).toBe(404);
    expect((await as(outsider).get(`/boards/${randomUUID()}`)).status).toBe(404);
  });

  it("rejects a malformed board id", async () => {
    expect((await as(owner).get("/boards/not-a-uuid")).status).toBe(400);
  });

  it("lets owners and admins rename the board, but not members", async () => {
    expect((await as(member).patch(`/boards/${boardId}`, { name: "Mine now" })).status).toBe(403);
    const renamed = await as(admin).patch(`/boards/${boardId}`, { name: "Flat chores (shared)" });
    expect(renamed).toMatchObject({ status: 200, body: { name: "Flat chores (shared)", myRole: "admin" } });
  });

  it("lets only the owner delete the board", async () => {
    expect((await as(admin).delete(`/boards/${boardId}`)).status).toBe(403);
    expect((await as(member).delete(`/boards/${boardId}`)).status).toBe(403);
  });
});

describe("board list summary", () => {
  const summary = async (user: TestUser, id: string) =>
    (await as(user).get("/boards")).body.find((b: { id: string }) => b.id === id);

  it("counts open tasks and names the one due first, ignoring done tasks and other boards", async () => {
    const board = (await as(owner).post("/boards", { name: "Summary" })).body.id;
    const other = (await as(owner).post("/boards", { name: "Other" })).body.id;
    const tasks = `/boards/${board}/tasks`;
    expect(await summary(owner, board)).toMatchObject({ openTaskCount: 0, nextDueTask: null });

    await as(owner).post(tasks, { title: "No date" });
    expect(await summary(owner, board)).toMatchObject({ openTaskCount: 1, nextDueTask: null });

    await as(owner).post(tasks, { title: "Later", dueDate: "2030-02-01" });
    const bins = await as(owner).post(tasks, { title: "Bins", dueDate: "2020-01-31" });
    await as(owner).post(`/boards/${other}/tasks`, { title: "Elsewhere", dueDate: "2019-01-01" });
    expect(await summary(owner, board)).toMatchObject({
      openTaskCount: 3,
      nextDueTask: { title: "Bins", dueDate: "2020-01-31" },
    });

    // In progress is still open; done is not.
    await as(owner).patch(`${tasks}/${bins.body.id}`, { status: "in_progress" });
    expect((await summary(owner, board)).openTaskCount).toBe(3);
    await as(owner).patch(`${tasks}/${bins.body.id}`, { status: "done" });
    expect(await summary(owner, board)).toMatchObject({
      openTaskCount: 2,
      nextDueTask: { title: "Later", dueDate: "2030-02-01" },
    });

    // Free up the plan slots for the limit tests below.
    await as(owner).delete(`/boards/${board}`);
    await as(owner).delete(`/boards/${other}`);
  });
});

describe("invites", () => {
  it("gave each invitee the role on their link", async () => {
    expect((await as(admin).get(`/boards/${boardId}`)).body.myRole).toBe("admin");
    expect((await as(member).get(`/boards/${boardId}`)).body.myRole).toBe("member");
  });

  it("is idempotent: using a link again never changes your role", async () => {
    const adminLink = await as(owner).post(`/boards/${boardId}/invites`, { role: "admin" });
    const again = await as(member).post("/invites/accept", { token: adminLink.body.token });
    expect(again).toMatchObject({ status: 200, body: { id: boardId, myRole: "member" } });
  });

  it("lets admins invite members but only the owner invite admins", async () => {
    expect((await as(admin).post(`/boards/${boardId}/invites`, { role: "member" })).status).toBe(201);
    expect((await as(admin).post(`/boards/${boardId}/invites`, { role: "admin" })).status).toBe(403);
    expect((await as(member).post(`/boards/${boardId}/invites`, { role: "member" })).status).toBe(403);
  });

  it("returns a choreboard:// link and refuses unknown tokens", async () => {
    const invite = await as(owner).post(`/boards/${boardId}/invites`, {});
    expect(invite.body.url).toBe(`choreboard://invite/${invite.body.token}`);
    expect((await as(outsider).post("/invites/accept", { token: randomUUID() })).status).toBe(404);
  });
});

describe("tasks", () => {
  it("can be created by any member, assigned only to members", async () => {
    // assigneeId is the membership id (members.id), not the user id.
    const adminMemberId = await memberId(admin);
    const task = await as(member).post(`/boards/${boardId}/tasks`, { title: "Take out the bins", assigneeId: adminMemberId });
    expect(task).toMatchObject({ status: 201, body: { title: "Take out the bins", status: "todo", assigneeId: adminMemberId } });

    const outsiderBoard = await as(outsider).post("/boards", { name: "Outsider's own" });
    const outsiderMemberships = await as(outsider).get(`/boards/${outsiderBoard.body.id}/members`);
    const toOutsider = await as(owner).post(`/boards/${boardId}/tasks`, {
      title: "Nope",
      assigneeId: outsiderMemberships.body[0].id, // a real membership, but on another board
    });
    expect(toOutsider).toMatchObject({ status: 400, body: { error: "Assignee is not a member of this board" } });
  });

  it("caches the task list and drops the cache when a task changes", async () => {
    const created = await as(owner).post(`/boards/${boardId}/tasks`, { title: "Water the plants" });
    const path = `/boards/${boardId}/tasks`;

    const first = await as(owner).get(path);
    const second = await as(owner).get(path);
    expect(first.headers.get("x-cache")).toBe("MISS");
    expect(second.headers.get("x-cache")).toBe("HIT");
    expect(second.body).toEqual(first.body);

    await as(member).patch(`${path}/${created.body.id}`, { status: "done" });
    const afterUpdate = await as(owner).get(path);
    expect(afterUpdate.headers.get("x-cache")).toBe("MISS");
    expect(afterUpdate.body.find((t: { id: string }) => t.id === created.body.id).status).toBe("done");
  });

  it("filters by status", async () => {
    const done = await as(owner).get(`/boards/${boardId}/tasks?status=done`);
    expect(done.body.length).toBeGreaterThan(0);
    expect(done.body.every((t: { status: string }) => t.status === "done")).toBe(true);
    expect((await as(owner).get(`/boards/${boardId}/tasks?status=finished`)).status).toBe(400);
  });

  it("can only be deleted by owners and admins", async () => {
    const task = await as(member).post(`/boards/${boardId}/tasks`, { title: "Defrost the freezer" });
    const path = `/boards/${boardId}/tasks/${task.body.id}`;
    expect((await as(member).delete(path)).status).toBe(403);
    expect((await as(admin).delete(path)).status).toBe(204);
    expect((await as(owner).get(path)).status).toBe(404);
  });

  it("can't be reached through another board's URL", async () => {
    const task = await as(owner).post(`/boards/${boardId}/tasks`, { title: "Mop the floor" });
    const otherBoard = await as(outsider).post("/boards", { name: "Outsider's board" });
    const res = await as(outsider).get(`/boards/${otherBoard.body.id}/tasks/${task.body.id}`);
    expect(res.status).toBe(404);
  });
});

describe("members", () => {
  it("never lets the owner be removed", async () => {
    const res = await as(owner).delete(`/boards/${boardId}/members/${await memberId(owner)}`);
    expect(res.status).toBe(409);
  });

  it("doesn't let an admin remove another admin", async () => {
    const second = await api.signUp("Second admin");
    await join(second, "admin");
    expect((await as(admin).delete(`/boards/${boardId}/members/${await memberId(second)}`)).status).toBe(403);
  });

  it("lets a member leave, after which the board is gone for them", async () => {
    const leaver = await api.signUp("Leaver");
    await join(leaver, "member");
    expect((await as(leaver).delete(`/boards/${boardId}/members/${await memberId(leaver)}`)).status).toBe(204);
    expect((await as(leaver).get(`/boards/${boardId}`)).status).toBe(404);
  });
});

describe("free plan", () => {
  it("allows 3 owned boards, then answers 403 board_limit_reached", async () => {
    const user = await api.signUp("Free user");
    for (const name of ["One", "Two", "Three"]) {
      expect((await as(user).post("/boards", { name })).status).toBe(201);
    }
    const fourth = await as(user).post("/boards", { name: "Four" });
    expect(fourth).toMatchObject({ status: 403, body: { code: "board_limit_reached", boardLimit: 3 } });
    expect((await as(user).get("/entitlements")).body).toMatchObject({ canCreateBoard: false });
  });

  it("doesn't count boards you only joined", async () => {
    // The admin is on the shared board but owns none, so they can still create.
    expect((await as(admin).get("/entitlements")).body).toMatchObject({ canCreateBoard: true });
  });

  it("lets the owner delete a board, removing it for everyone", async () => {
    const board = await as(owner).post("/boards", { name: "Temporary" });
    expect((await as(owner).delete(`/boards/${board.body.id}`)).status).toBe(204);
    expect((await as(owner).get(`/boards/${board.body.id}`)).status).toBe(404);
  });
});
