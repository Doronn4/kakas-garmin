// Many users at once (default 60, USERS=n): each one signs in with the bookmark in their own
// browser, pairs a watch, and then fetches the summary over and over, all at the same time.
// Every answer must be that user's own (the mock puts "User n" in their row and message), and
// with ROUNDS > 1 every access token has expired, so each account refreshes under load.
// Run against the mock (see "בדיקה מקומית" in README.md):
//   USERS=60 ROUNDS=4 node test/many-users.mjs
import assert from 'node:assert/strict';
const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const MOCK = process.env.MOCK || 'http://127.0.0.1:54321';
const USERS = Number(process.env.USERS || 60);
const ROUNDS = Number(process.env.ROUNDS || 4);
const RUN = Date.now(); // refresh tokens are single use: new ones each run

const times = [];
const timed = async (f) => {
  const t = performance.now();
  try {
    return await f();
  } finally {
    times.push(performance.now() - t);
  }
};
const post = (path, body) =>
  timed(() => fetch(`${BASE}${path}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }));

// Every user signs in and fetches once with long-lived tokens; once all have (or failed), all
// sessions expire at once, so the later rounds each start with a refresh.
let arrived = 0;
let release;
const ready = new Promise((r) => (release = r));
async function arrive() {
  if (++arrived === USERS) {
    await fetch(`${MOCK}/__config?expires_in=0`, { method: 'POST' });
    release();
  }
}

async function user(n) {
  let came = false;
  try {
    await signedIn(n, async () => {
      came = true;
      await arrive();
      await ready;
    });
  } finally {
    if (!came) await arrive();
  }
}

async function signedIn(n, afterFirst) {
  // Their own browser, with its own cookies.
  const jar = new Map();
  const browse = (path, init = {}) =>
    timed(async () => {
      const res = await fetch(new URL(path, BASE), { redirect: 'manual', ...init, headers: { ...(init.headers || {}), cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; ') } });
      for (const c of res.headers.getSetCookie?.() ?? []) {
        const [kv] = c.split(';');
        const [k, ...v] = kv.split('=');
        jar.set(k.trim(), v.join('='));
      }
      return res;
    });
  const form = (path, fields) => browse(path, { method: 'POST', body: new URLSearchParams(fields) });

  const start = await (await post('/watch/pair/start', {})).json();
  await browse(start.link);
  let r = await form('/link', { t: `rt-u${n}-start${RUN}` });
  assert.equal(r.status, 303, `user ${n}: the bookmark's sign-in`);
  await browse(r.headers.get('location'));
  r = await form('/w', { pair: start.user_code });
  assert.match(await r.text(), /השעון חובר/, `user ${n}: pairing`);
  const linked = await post('/watch/pair/poll', { device_code: start.device_code });
  assert.equal(linked.status, 200, `user ${n}: poll`);
  const { token, name } = await linked.json();
  assert.equal(name, `User ${n}`, `user ${n}: paired as someone else`);

  for (let i = 0; i < ROUNDS; i++) {
    const q = i % 2 ? '?lite=1' : '';
    const res = await timed(() => fetch(`${BASE}/watch/summary${q}`, { headers: { authorization: `Bearer ${token}` } }));
    assert.equal(res.status, 200, `user ${n}, round ${i}: summary ${res.status} ${await res.clone().text()}`);
    const sum = await res.json();
    assert.match(sum.day ?? '', /^\d{4}-\d{2}-\d{2}$/, `user ${n}, round ${i}: no day`);
    if (!q) {
      // The full summary has the messages (the lite one, the background's, has no lists).
      assert.ok(Array.isArray(sum.msg) && sum.msg.length > 0, `user ${n}, round ${i}: no messages`);
      for (const [title] of sum.msg) assert.ok(title.endsWith(`User ${n}`), `user ${n}, round ${i}: saw "${title}"`);
    }
    if (i === 0) await afterFirst();
  }
}

const t0 = performance.now();
const results = await Promise.allSettled(Array.from({ length: USERS }, (_, i) => user(i + 1)));
await fetch(`${MOCK}/__config?expires_in=3600`, { method: 'POST' });

const failed = results.filter((r) => r.status === 'rejected');
const sorted = [...times].sort((a, b) => a - b);
const pct = (p) => Math.round(sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))]);
console.log(`${USERS} users, ${ROUNDS} summaries each: ${times.length} requests in ${Math.round(performance.now() - t0)} ms`);
console.log(`request time: median ${pct(50)} ms, 95% ${pct(95)} ms, slowest ${pct(100)} ms`);
for (const f of failed.slice(0, 5)) console.log('FAILED:', f.reason?.message ?? f.reason);
if (failed.length) {
  console.log(`${failed.length} of ${USERS} users failed`);
  process.exit(1);
}
console.log('MANY USERS OK');
