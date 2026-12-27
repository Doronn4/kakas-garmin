// The team's roll call from the watch (/watch/rollcall): who may count, a count made with the
// phone near, one made away from it and sent later, a request sent twice, a newer count on the
// site, and that nothing else is ever written.
import assert from 'node:assert/strict';
const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const MOCK = process.env.MOCK || 'http://127.0.0.1:54321';
const post = (path, body, headers = {}) =>
  fetch(`${BASE}${path}`, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
const config = async (q, body) => (await fetch(`${MOCK}/__config?${q}`, { method: 'POST', body: body && JSON.stringify(body) })).json();
const table = (name) => config(`table=${name}`);
const members = async () => Object.fromEntries((await table('roll_call_member')).map((m) => [m.id, m]));

// Pair a watch.
const jar = new Map();
const browse = async (path, fields) => {
  const res = await fetch(new URL(path, BASE), {
    redirect: 'manual', method: fields ? 'POST' : 'GET', body: fields && new URLSearchParams(fields),
    headers: { cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; ') },
  });
  for (const c of res.headers.getSetCookie()) {
    const [k, ...v] = c.split(';')[0].split('=');
    jar.set(k.trim(), v.join('='));
  }
  return res;
};
const start = await (await post('/watch/pair/start', {})).json();
await browse(start.link);
await browse('/link', { t: `rt-roll-${Date.now()}` });
assert.equal((await browse('/w', { pair: start.user_code })).status, 200);
const { token } = await (await post('/watch/pair/poll', { device_code: start.device_code })).json();
const auth = { authorization: `Bearer ${token}` };
const roll = async (body = {}) => {
  const res = await post('/watch/rollcall', body, auth);
  assert.equal(res.status, 200, await res.clone().text());
  return res.json();
};
const summary = async (q = '') => (await fetch(`${BASE}/watch/summary${q}`, { headers: auth })).json();
const now = () => Math.floor(Date.now() / 1000);
const reset = async (setting = []) => {
  await config('set=roll_call_member', (await table('roll_call_member')).map((m) => ({ ...m, is_present: false, absence_reason: m.id === 'rc3' ? 'בתים' : '' })));
  await config('set=roll_call_setting', setting);
  await config('set=roll_call_count_log', []);
  await config('set=roll_call_mark_log', []);
};
const CO = 'c0000000-0000-0000-0000-000000000001';
const TEAM = 'צוות 3';
const at = (s) => new Date(s * 1000).toISOString();
const setting = (o) => ({ id: 'set1', company_id: CO, team: TEAM, auto_clear_minutes: 15, count_started_at: null, count_finished_at: null, ...o });

// Who may: not a cadet, and not course staff, who only look.
assert.equal((await post('/watch/rollcall', {})).status, 401);
for (const position of ['חניך', 'course_staff']) {
  await config(`position=${encodeURIComponent(position)}`);
  assert.deepEqual(await roll({ now: now(), m: { rc2: [1, now()] } }), { no: 1 });
  assert.ok(!('rc' in (await summary())));
}
assert.equal((await members()).rc2.is_present, false);
await config('position=samam');
assert.equal((await summary()).rc, 1);
assert.ok(!('rc' in (await summary('?lite=1&next=1'))), 'the background fetch stays small');

// The list: my team only, with the site's names.
await reset();
let r = await roll();
console.log('list:', JSON.stringify(r));
assert.deepEqual(r.m, [['rc2', 'אלף בדיקה', 0, '', 0], ['rc3', 'בית בדיקה', 0, 'בתים', 0], ['rc1', 'מפקד הצוות', 0, '', 1]]);
assert.deepEqual([r.s, r.f, r.x, r.a], [0, 0, 0, 15]);

// A count with the phone near: marks, a reason, the end.
let t = now();
r = await roll({ now: t, m: { rc1: [1, t - 2], rc2: [1, t - 2], rc9: [1, t] }, r: { rc3: ['מרפאה', t], rc9: ['x', t] } });
assert.deepEqual(r.m.map((m) => [m[0], m[2], m[3]]), [['rc2', 1, ''], ['rc3', 0, 'מרפאה'], ['rc1', 1, '']]);
assert.equal(r.s, t - 2, 'the count began with the first mark');
let m = await members();
assert.deepEqual([m.rc9.is_present, m.rc9.absence_reason], [false, ''], 'another team is not touched');
let marks = await table('roll_call_mark_log');
assert.deepEqual(marks.map((l) => [l.member_id, l.seconds_from_start]).sort(), [['rc1', 0], ['rc2', 0]]);
const finish = { now: now(), f: [[t - 2, now(), 2, 3]], e: 1 };
r = await roll(finish);
assert.ok(r.f > 0 && r.s === 0 && r.x > 890 && r.x <= 900, JSON.stringify(r));
r = await roll(finish);
let logs = await table('roll_call_count_log');
assert.equal(logs.length, 1, 'sent twice, logged once');
assert.deepEqual([logs[0].present_count, logs[0].total_count, logs[0].team], [2, 3, TEAM]);
assert.equal((await table('roll_call_setting')).length, 1);

// A correction after the end, and a new count.
r = await roll({ now: now(), m: { rc3: [1, now()] } });
assert.ok(r.f > 0 && r.s === 0 && r.m.every((x) => x[2] === 1));
r = await roll({ now: now(), c: now() });
assert.ok(r.f === 0 && r.s === 0 && r.m.every((x) => x[2] === 0));
assert.equal(r.m[1][3], 'מרפאה', 'clearing keeps the reasons, as on the site');

// Counted 40 minutes ago, away from the phone, with the watch's clock 5 minutes off.
await reset([setting({ count_finished_at: at(now() - 86400), auto_clear_minutes: 15 })]);
await config('set=roll_call_member', (await table('roll_call_member')).map((x) => ({ ...x, is_present: x.id === 'rc3' }))); // yesterday's, never cleared
t = now() + 300;
const away = { now: t, m: { rc1: [1, t - 2400], rc2: [1, t - 2390] }, f: [[t - 2400, t - 2300, 2, 3]], e: 1 };
r = await roll(away);
assert.deepEqual(r.m.map((x) => x[2]), [1, 0, 1], "yesterday's marks are gone");
assert.ok(r.x > 890, 'it stays on the site for the full time');
logs = await table('roll_call_count_log');
assert.ok(Math.abs(Date.parse(logs[0].finished_at) / 1000 - (now() - 2300)) < 5, 'logged at the real time');
assert.equal(logs[0].duration_seconds, 100);
const before = JSON.stringify([await members(), await table('roll_call_setting')]);
await roll(away);
assert.equal(JSON.stringify([await members(), await table('roll_call_setting')]), before, 'sent twice, applied once');
assert.equal((await table('roll_call_count_log')).length, 1);
assert.equal((await table('roll_call_mark_log')).length, 2);

// The site has a newer count than the watch's marks: they do not change it, but a finished count is logged.
await reset([setting({ count_started_at: at(now() - 600) })]);
t = now();
r = await roll({ now: t, m: { rc2: [1, t - 3000] }, f: [[t - 3100, t - 2900, 1, 3]], e: 1 });
assert.ok(r.m.every((x) => x[2] === 0) && r.f === 0 && r.s > 0, JSON.stringify(r));
assert.equal((await table('roll_call_count_log')).length, 1);
// Nor do marks from another day, or reasons.
await reset();
r = await roll({ now: t, m: { rc2: [1, t - 50000] }, r: { rc2: ['ישן', t - 50000] } });
assert.deepEqual(r.m[0], ['rc2', 'אלף בדיקה', 0, '', 0]);

// Two counts while away: the first is logged, the second is what the site shows.
r = await roll({ now: t, c: t - 700, m: { rc2: [1, t - 600] }, f: [[t - 2000, t - 1900, 3, 3]], e: 0 });
assert.deepEqual(r.m.map((x) => x[2]), [1, 0, 0]);
assert.ok(r.f === 0 && Math.abs(r.s - (t - 600)) < 3);
assert.equal((await table('roll_call_count_log'))[0].present_count, 3);

// Exactly what a watch sends, its own fields included.
await reset();
t = now();
r = await roll({ now: t, m: { rc2: [1, t - 9], rc1: [1, t - 9] }, c: 0, e: 0, f: [], r: { rc2: ['', t - 5] }, st: [t - 9, 0, t - 20], t: t - 5 });
assert.deepEqual([r.m.map((x) => x[2]), r.s], [[1, 0, 1], t - 9]);
r = await roll({ now: t, m: {}, c: 0, e: 1, f: [[t - 9, t - 2, 2, 3]], r: {}, st: [0, t - 2, t + 898], t: t - 2 });
assert.deepEqual([r.m.map((x) => x[2]), r.s, r.f], [[1, 0, 1], 0, t - 2]);

// Junk does no harm, and a change the site refuses is answered as such.
for (const bad of [null, [], 'x', { m: 5, r: [1], f: {}, c: 'x' }, { m: { rc2: 1 } }, { f: [1, null, []] }]) assert.ok((await roll(bad)).m.length === 3);
await reset();
await config('rls=1');
assert.deepEqual(await roll({ now: now(), m: { rc2: [1, now()] } }), { no: 1 });
await config('rls=0');

const log = await (await fetch(`${MOCK}/__log`)).json();
const writes = log.filter((l) => l.method);
assert.ok(writes.length > 10 && writes.every((w) => /^roll_call_/.test(w.table) && w.company === CO));
assert.ok(writes.filter((w) => w.method === 'PATCH').every((w) => /[?&]id=in\./.test(w.query) && w.query.includes('team=eq.') && w.query.includes('company_id=eq.')));
console.log(`${writes.length} writes, all to the roll call of my team`);
await config('position=%D7%97%D7%A0%D7%99%D7%9A');
await reset();
console.log('ROLL CALL OK');
