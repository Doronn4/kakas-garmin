// The watch's side: pair with a code, get a token, fetch the summary (full and lite), unpair.
import assert from 'node:assert/strict';
const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const post = (path, body, headers = {}) =>
  fetch(`${BASE}${path}`, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });

const start = await (await post('/watch/pair/start', {})).json();
console.log('pair start:', { user_code: start.user_code, url: start.url });
assert.match(start.user_code, /^\d{4}-\d{4}$/);
assert.equal((await post('/watch/pair/poll', { device_code: start.device_code })).status, 202);

// The phone: a wrong pairing code, a bad connection code, then both right.
const form = (pair, code) => fetch(`${BASE}/w`, { method: 'POST', body: new URLSearchParams({ pair, code }) });
let r = await form('0000-0000', 'rt-xxxxxx');
assert.equal(r.status, 400); assert.match(await r.text(), /הקוד מהשעון לא נמצא/);
r = await form(start.user_code, 'used-token-123');
assert.equal(r.status, 400); assert.match(await r.text(), /קוד החיבור לא תקף/);
r = await form(start.user_code.replace('-', ' '), 'rt-for-watch');
assert.equal(r.status, 200); assert.match(await r.text(), /השעון חובר/);

const linked = await post('/watch/pair/poll', { device_code: start.device_code });
assert.equal(linked.status, 200);
const { token, name } = await linked.json();
assert.ok(token.length > 30);
console.log('paired as', name);
assert.equal((await post('/watch/pair/poll', { device_code: start.device_code })).status, 404, 'a pairing is used once');

const get = (q = '') => fetch(`${BASE}/watch/summary${q}`, { headers: { authorization: `Bearer ${token}` } });
const full = await (await get()).json();
console.log('full summary:', JSON.stringify(full));
assert.deepEqual(full.ev.map((e) => e[0]), ['08:00', '10:00', '14:00', '16:00'], 'merged, sorted, hidden dropped');
assert.equal(full.ev[3][3], 'בניין 12');
assert.equal(full.inq, 1); assert.equal(full.lt, 1); assert.equal(full.pl, 1); assert.equal(full.fm, 1);
assert.equal(full.msg[0][1], 'מחר מדים א בשעה 07:30 במגרש');
const lite = await get('?lite=1');
const liteText = await lite.text();
console.log(`lite summary: ${liteText.length} bytes`);
const l = JSON.parse(liteText);
assert.ok(!l.msg && !l.ev2 && l.ev.length === 4);
assert.equal((await fetch(`${BASE}/watch/summary`, { headers: { authorization: 'Bearer nope' } })).status, 401);

assert.equal((await post('/watch/unpair', {}, { authorization: `Bearer ${token}` })).status, 200);
assert.equal((await get()).status, 401, 'unpaired token stops working');
console.log('WATCH OK');
