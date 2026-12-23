// The watch's side: pair through the link the watch sends to the phone (signing in there
// with the bookmark), get a token, fetch the summary (full and lite), pair a second watch in
// one tap from the same browser, and unpair.
import assert from 'node:assert/strict';
const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const post = (path, body, headers = {}) =>
  fetch(`${BASE}${path}`, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });

// A phone browser, with its cookies.
const jar = new Map();
const browse = async (path, init = {}) => {
  const res = await fetch(new URL(path, BASE), { redirect: 'manual', ...init, headers: { ...(init.headers || {}), cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; ') } });
  for (const c of res.headers.getSetCookie?.() ?? []) {
    const [kv] = c.split(';');
    const [k, ...v] = kv.split('=');
    if (/Max-Age=0/i.test(c)) jar.delete(k.trim());
    else jar.set(k.trim(), v.join('='));
  }
  return res;
};
const form = (path, fields, headers = {}) => browse(path, { method: 'POST', body: new URLSearchParams(fields), headers });

// The phone may relay the watch's calls with an Origin header: they are not browser forms.
assert.equal((await post('/watch/pair/start', {}, { origin: 'https://connect.garmin.com' })).status, 200);
const start = await (await post('/watch/pair/start', {})).json();
console.log('pair start:', { user_code: start.user_code, url: start.url, link: start.link });
assert.match(start.user_code, /^\d{4}-\d{4}$/);
assert.equal(new URL(start.link).pathname, '/w');
assert.equal(new URL(start.link).searchParams.get('pair'), start.user_code);
assert.equal((await post('/watch/pair/poll', { device_code: start.device_code })).status, 202);

// The phone opens the link: not signed in yet, so the sign-in page; the bookmark brings it back.
let r = await browse(start.link);
assert.equal(r.status, 200);
assert.match(await r.text(), /כדי לחבר את השעון/);
r = await form('/link', { t: `rt-watch-${Date.now()}` });
assert.equal(r.status, 303);
const back = r.headers.get('location');
assert.equal(back, `/w?pair=${start.user_code}`);
r = await browse(back);
const page = await r.text();
assert.match(page, /Test User/);
assert.ok(page.includes(`value="${start.user_code}"`), 'the code is filled in');

r = await form('/w', { pair: '0000-0000' });
assert.equal(r.status, 400); assert.match(await r.text(), /הקוד מהשעון לא נמצא/);
r = await form('/w', { pair: start.user_code }, { origin: 'https://evil.example' });
assert.equal(r.status, 403, 'a pairing posted from another site is refused');
r = await form('/w', { pair: start.user_code.replace('-', ' ') });
assert.equal(r.status, 200); assert.match(await r.text(), /השעון חובר/);

const linked = await post('/watch/pair/poll', { device_code: start.device_code });
assert.equal(linked.status, 200);
const { token, name } = await linked.json();
assert.ok(token.length > 30);
assert.equal(name, 'Test User');
assert.equal((await post('/watch/pair/poll', { device_code: start.device_code })).status, 404, 'a pairing is used once');

const get = (q = '', t = token) => fetch(`${BASE}/watch/summary${q}`, { headers: { authorization: `Bearer ${t}` } });
const full = await (await get()).json();
console.log('full summary:', JSON.stringify(full));
assert.deepEqual(full.ev.map((e) => e[0]), ['08:00', '10:00', '14:00', '16:00'], 'merged, sorted, hidden dropped');
assert.equal(full.ev[3][3], 'בניין 12');
assert.deepEqual(full.ev.map((e) => e[4]), ['r', 't', 'm', ''], 'kinds from the categories');
assert.equal(full.inq, 1); assert.equal(full.lt, 1); assert.equal(full.pl, 1); assert.equal(full.fm, 1);
assert.equal(full.msg[0][1], 'מחר מדים א בשעה 07:30 במגרש');
const lite = await get('?lite=1');
const liteText = await lite.text();
console.log(`lite summary: ${liteText.length} bytes`);
const l = JSON.parse(liteText);
assert.ok(!l.msg && !l.ev2 && l.ev.length === 4, 'lite without next=1: the whole day, for watches up to 1.0.1');
const n = await (await get('?lite=1&next=1')).json();
// With next=1, the lite list is the events not yet over, by the server's Israel time (full.upd, a moment ago).
const mins = (s) => Number(s.slice(0, 2)) * 60 + Number(s.slice(3, 5));
assert.deepEqual(n.ev.map((e) => e[0]), full.ev.filter((e) => mins(e[1]) > mins(full.upd)).map((e) => e[0]), 'lite: upcoming only');
assert.equal((await fetch(`${BASE}/watch/summary`, { headers: { authorization: 'Bearer nope' } })).status, 401);

// A second watch, from the same phone: one tap, no sign-in.
const start2 = await (await post('/watch/pair/start', {})).json();
r = await browse(start2.link);
assert.match(await r.text(), /חיבור השעון/);
r = await form('/w', { pair: start2.user_code });
assert.match(await r.text(), /השעון חובר/);
const token2 = (await (await post('/watch/pair/poll', { device_code: start2.device_code })).json()).token;
assert.equal((await get('?lite=1', token2)).status, 200);
assert.equal((await get('?lite=1')).status, 200, 'both watches share the one session');
console.log('second watch paired in one tap');

// From a computer that has not signed in: /pc, the bookmark, and then straight to typing the code.
const phone = new Map(jar);
jar.clear();
r = await browse('/pc');
assert.equal(r.status, 200);
const pc = await r.text();
assert.match(pc, /javascript:/); assert.match(pc, /href="\/w"/);
r = await form('/link', { t: `rt-pc-${Date.now()}` });
assert.equal(r.headers.get('location'), '/w', 'the bookmark leads to the code');
assert.match(await (await browse('/w')).text(), /name="pair" value=""/);
const start3 = await (await post('/watch/pair/start', {})).json();
r = await form('/w', { pair: start3.user_code.replace('-', '') });
assert.match(await r.text(), /השעון חובר/);
assert.equal((await post('/watch/pair/poll', { device_code: start3.device_code })).status, 200);
const pcAgain = await (await browse('/pc')).text();
assert.match(pcAgain, /כבר מחובר/); assert.doesNotMatch(pcAgain, /javascript:/);
// Reading /pc in the middle of a watch's link keeps the way back to it.
jar.clear();
await browse('/w?pair=1234-5678');
await browse('/pc');
r = await form('/link', { t: `rt-pc2-${Date.now()}` });
assert.equal(r.headers.get('location'), '/w?pair=1234-5678');
jar.clear();
for (const [k, v] of phone) jar.set(k, v);
console.log('watch paired from a computer');

assert.equal((await post('/watch/unpair', {}, { authorization: `Bearer ${token}` })).status, 200);
assert.equal((await get()).status, 401, 'unpaired token stops working');
assert.equal((await get('?lite=1', token2)).status, 200, 'the other watch keeps working');
console.log('WATCH OK');
