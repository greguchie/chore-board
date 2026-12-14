#!/usr/bin/env node
// Seeds the demo used in docs/demo.md: two users who share one board, and enough
// boards for Alex to be at the free-plan limit (3), so creating a 4th opens the paywall.
//
//   DEMO_PASSWORD=<at least 8 chars> node scripts/demo-seed.mjs [http://localhost:3000]
//
// Safe to re-run: it logs in if the users exist and replaces Alex's boards.
// For local development only; it refuses to run against anything but localhost.

const base = process.argv[2] ?? 'http://localhost:3000';
const password = process.env.DEMO_PASSWORD;

if (!password || password.length < 8) {
  console.error('Set DEMO_PASSWORD (8+ characters).');
  process.exit(1);
}
if (!['localhost', '127.0.0.1'].includes(new URL(base).hostname)) {
  console.error('Refusing to seed a non-local API.');
  process.exit(1);
}

async function call(method, path, { token, body } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: {
      ...(body ? { 'content-type': 'application/json' } : {}),
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = res.status === 204 ? null : await res.json().catch(() => null);
  return { status: res.status, data };
}

async function must(method, path, opts) {
  const r = await call(method, path, opts);
  if (r.status >= 300) throw new Error(`${method} ${path} -> ${r.status} ${JSON.stringify(r.data)}`);
  return r.data;
}

async function user(displayName, email) {
  const created = await call('POST', '/users', { body: { displayName, email, password } });
  if (created.status !== 201 && created.status !== 409) {
    throw new Error(`POST /users -> ${created.status} ${JSON.stringify(created.data)}`);
  }
  const { accessToken } = await must('POST', '/auth/login', { body: { email, password } });
  const me = await must('GET', '/users/me', { token: accessToken });
  return { token: accessToken, id: me.id, displayName };
}

const alex = await user('Alex', 'alex.demo@example.com');
const sam = await user('Sam', 'sam.demo@example.com');

// Start clean: remove every board either demo user owns.
for (const u of [alex, sam]) {
  const boards = await must('GET', '/boards', { token: u.token });
  for (const b of boards) {
    if (b.myRole === 'owner') await must('DELETE', `/boards/${b.id}`, { token: u.token });
  }
}

const flat = await must('POST', '/boards', {
  token: alex.token,
  body: { name: 'Flat 4B', description: 'Shared chores for the flat' },
});
await must('POST', '/boards', { token: alex.token, body: { name: 'Allotment' } });
await must('POST', '/boards', { token: alex.token, body: { name: 'Band practice' } });

// Sam joins Flat 4B through an invite, the same way the app's share link works.
const invite = await must('POST', `/boards/${flat.id}/invites`, { token: alex.token, body: {} });
await must('POST', '/invites/accept', { token: sam.token, body: { token: invite.token } });

const members = await must('GET', `/boards/${flat.id}/members`, { token: alex.token });
const memberId = (u) => members.find((m) => m.userId === u.id).id;

const tasks = [
  { title: 'Take the bins out', assigneeId: memberId(sam) },
  { title: 'Clean the bathroom', assigneeId: memberId(alex) },
  { title: 'Buy washing-up liquid' },
  { title: 'Defrost the freezer' },
];
for (const body of tasks) {
  await must('POST', `/boards/${flat.id}/tasks`, { token: alex.token, body });
}

console.log(`Seeded: Alex owns 3 boards (free-plan limit); Sam is a member of "${flat.name}" with ${tasks.length} tasks.`);
