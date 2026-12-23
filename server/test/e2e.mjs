// End-to-end check against `wrangler dev` and the mock: register a client, sign in with the
// bookmark's round trip, consent, get tokens, list and call every tool, refresh (with
// single-use refresh tokens, as on the site), disconnect, and check what reached "Supabase".
import crypto from 'node:crypto';
import assert from 'node:assert/strict';

const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const MOCK = 'http://127.0.0.1:54321';
const jar = new Map();
const keepCookies = (res) => {
  for (const c of res.headers.getSetCookie?.() ?? []) {
    const [kv] = c.split(';');
    const [k, ...v] = kv.split('=');
    if (/Max-Age=0/i.test(c)) jar.delete(k.trim());
    else jar.set(k.trim(), v.join('='));
  }
};
const cookie = () => [...jar].map(([k, v]) => `${k}=${v}`).join('; ');
const get = async (url, init = {}) => {
  const res = await fetch(url, { redirect: 'manual', ...init, headers: { ...(init.headers || {}), cookie: cookie() } });
  keepCookies(res);
  return res;
};
// Sessions from the mock "expire" within 5 minutes, so every use refreshes first: this
// exercises the single-use refresh tokens on every call below.
await fetch(`${MOCK}/__config?expires_in=60`);

// Discovery, as a client starts from a 401.
const unauth = await fetch(`${BASE}/mcp`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' });
assert.equal(unauth.status, 401);
console.log('401 challenge:', unauth.headers.get('www-authenticate'));
const prm = await (await fetch(`${BASE}/.well-known/oauth-protected-resource/mcp`)).json();
console.log('protected resource:', prm);
const asm = await (await fetch(`${BASE}/.well-known/oauth-authorization-server`)).json();
console.log('AS endpoints:', asm.authorization_endpoint, asm.token_endpoint, asm.registration_endpoint, asm.scopes_supported);

// Dynamic client registration, as Claude does.
const redirect_uri = 'https://claude.ai/api/mcp/auth_callback';
const reg = await (await fetch(asm.registration_endpoint, {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ client_name: 'Claude', redirect_uris: [redirect_uri], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'] }),
})).json();
assert.ok(reg.client_id, JSON.stringify(reg));

const verifier = crypto.randomBytes(32).toString('base64url');
const challenge = crypto.createHash('sha256').update(verifier).digest('base64url');
const authUrl = new URL(asm.authorization_endpoint);
Object.entries({ response_type: 'code', client_id: reg.client_id, redirect_uri, code_challenge: challenge, code_challenge_method: 'S256', state: 'xyz', resource: prm.resource, scope: 'kakas:read' })
  .forEach(([k, v]) => authUrl.searchParams.set(k, v));

// Not signed in yet: the sign-in page, which remembers where to come back to.
const first = await get(authUrl);
const firstHtml = await first.text();
assert.equal(first.status, 200, firstHtml);
assert.match(firstHtml, /כדי לחבר את Claude/);
assert.match(firstHtml, /kakas\.org/);
assert.ok(jar.has('__Host-kk-next'));

const MODE = process.env.MODE || 'bookmark';
const SITE = `rt-site-${Date.now()}`; // the site's token: single use, so new each run
let back1;
if (MODE === 'bookmark') {
  // The bookmark lands on /link with the site's token in #t=, and the page posts it.
  const link = await get(`${BASE}/link`);
  assert.match(await link.text(), /location\.hash/);
  let r = await get(`${BASE}/link`, { method: 'POST', body: new URLSearchParams({ t: 'not a code!' }) });
  assert.equal(r.status, 400); assert.match(await r.text(), /ההתחברות לא הגיעה/);
  r = await get(`${BASE}/link`, { method: 'POST', body: new URLSearchParams({ t: 'used-token-123' }) });
  assert.equal(r.status, 400); assert.match(await r.text(), /כבר לא תקפה/);
  r = await get(`${BASE}/link`, { method: 'POST', body: new URLSearchParams({ t: SITE }), headers: { origin: 'https://evil.example' } });
  assert.equal(r.status, 403, 'a sign-in posted from another site is refused');
  back1 = await get(`${BASE}/link`, { method: 'POST', body: new URLSearchParams({ t: SITE }) });
  console.log('bookmark: bad and used tokens rejected, then signed in');
} else {
  const go = await get(`${BASE}/signin/google`);
  assert.equal(go.status, 302);
  const toSupabase = go.headers.get('location');
  assert.match(toSupabase, /\/auth\/v1\/authorize\?provider=google/);
  const fromSupabase = await get(toSupabase); // the mock "signs in" and sends us back
  const callback = fromSupabase.headers.get('location');
  assert.match(callback, /\/callback\?state=.+&code=/);
  back1 = await get(callback);
  console.log('google: signed in');
}
assert.equal(back1.status, 303, await back1.text());
assert.ok(jar.has('__Host-kk'), 'the browser is remembered');
assert.ok(!jar.has('__Host-kk-next'));
const resume = new URL(back1.headers.get('location'), BASE);
assert.equal(resume.pathname, '/authorize', 'back to the request Claude started');

const consent = await get(resume);
const html = await consent.text();
assert.equal(consent.status, 200, html);
assert.match(html, /קריאה בלבד/);
assert.match(html, /Test User/);
const handle = html.match(/name="handle" value="([^"]+)"/)[1];
const done = await get(`${BASE}/authorize`, { method: 'POST', body: new URLSearchParams({ handle, decision: 'approve' }) });
assert.equal(done.status, 302, await done.text());
const back = new URL(done.headers.get('location'));
assert.equal(back.origin + back.pathname, redirect_uri);
assert.equal(back.searchParams.get('state'), 'xyz');

const tokenRes = await fetch(asm.token_endpoint, {
  method: 'POST',
  body: new URLSearchParams({ grant_type: 'authorization_code', code: back.searchParams.get('code'), redirect_uri, client_id: reg.client_id, code_verifier: verifier, resource: prm.resource }),
});
const tokens = await tokenRes.json();
assert.ok(tokens.access_token, JSON.stringify(tokens));
console.log('token:', { expires_in: tokens.expires_in, scope: tokens.scope, refresh: !!tokens.refresh_token });

let id = 0;
const rpc = async (token, method, params = {}) => {
  const res = await fetch(`${BASE}/mcp`, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json', accept: 'application/json, text/event-stream', 'mcp-protocol-version': '2025-06-18' },
    body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }),
  });
  const text = await res.text();
  assert.equal(res.status, 200, text);
  return JSON.parse(text);
};

const init = await rpc(tokens.access_token, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'e2e', version: '1' } });
console.log('server:', init.result.serverInfo);
const list = await rpc(tokens.access_token, 'tools/list');
console.log('tools:', list.result.tools.map((t) => `${t.name}${t.annotations?.readOnlyHint ? ' (read-only)' : ''}`).join(', '));
assert.ok(list.result.tools.every((t) => t.annotations?.readOnlyHint));

const calls = {
  get_my_profile: {},
  get_schedule: {},
  get_logistics_tasks: {},
  list_inquiries: {},
  get_inquiry: { inquiry_id: 'i1' },
  list_forms: {},
  list_polls: {},
  search_links: { query: 'גימלים' },
  list_messages: {},
};
for (const [name, args] of Object.entries(calls)) {
  const r = await rpc(tokens.access_token, 'tools/call', { name, arguments: args });
  assert.ok(!r.result.isError, `${name}: ${r.result.content[0].text}`);
  console.log(`\n== ${name}\n${r.result.content[0].text.slice(0, 600)}`);
}

// Every use refreshes the site session first: parallel calls must share one refresh, since a
// reused refresh token fails.
const many = await Promise.all([1, 2, 3, 4].map(() => rpc(tokens.access_token, 'tools/call', { name: 'get_my_profile', arguments: {} })));
assert.ok(many.every((r) => !r.result.isError), JSON.stringify(many.map((r) => r.result.content[0].text)));
for (let i = 0; i < 3; i++) assert.ok(!(await rpc(tokens.access_token, 'tools/call', { name: 'get_schedule', arguments: {} })).result.isError);
console.log('\nsite session refreshed under load, never reused');

// A rate limit on refreshing is an outage, not a sign-out: the next call works again.
await fetch(`${MOCK}/__config?fail=429`);
const limited = await fetch(`${BASE}/mcp`, {
  method: 'POST',
  headers: { authorization: `Bearer ${tokens.access_token}`, 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
  body: JSON.stringify({ jsonrpc: '2.0', id: 98, method: 'tools/call', params: { name: 'get_my_profile', arguments: {} } }),
});
assert.notEqual(limited.status, 200, 'the call fails while refreshing is rate limited');
assert.ok(!(await rpc(tokens.access_token, 'tools/call', { name: 'get_my_profile', arguments: {} })).result.isError, 'still signed in after a 429');
console.log('a 429 keeps the session');

// Refresh: a new access token for Claude.
const refresh = () => fetch(asm.token_endpoint, {
  method: 'POST',
  body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token, client_id: reg.client_id, resource: prm.resource }),
});
const refreshed = await (await refresh()).json();
assert.ok(refreshed.access_token, JSON.stringify(refreshed));
tokens.refresh_token = refreshed.refresh_token;
const after = await rpc(refreshed.access_token, 'tools/call', { name: 'get_my_profile', arguments: {} });
assert.ok(!after.result.isError);
console.log('refresh ok');

// The account page, then the same browser connects Claude again in one tap.
const acct = await (await get(`${BASE}/`)).text();
assert.match(acct, /Test User/);
const again = await get(authUrl);
assert.match(await again.text(), /name="handle"/, 'a remembered browser goes straight to the consent page');

const help = await (await fetch(`${BASE}/help`)).text();
assert.match(help, /javascript:/);
assert.ok(help.includes(JSON.stringify(BASE).replace(/"/g, '&#34;')), 'the bookmark brings the session to this server');
// Each device gets its own steps, whether told by its browser or picked with ?d=.
const helpFor = async (q, ua) => (await fetch(`${BASE}/help${q}`, { headers: { 'user-agent': ua } })).text();
const ANDROID = 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/160.0.0.0 Mobile Safari/537.36';
const IPHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1';
const android = await helpFor('', ANDROID);
assert.match(android, /כאן ב-Chrome/);
assert.doesNotMatch(android, /Ctrl\+Shift\+B|כאן ב-Safari/);
assert.ok(android.includes(`${new URL(BASE).host}/pc`), 'a phone is told where to go on a computer');
assert.match(await helpFor('', IPHONE), /כאן ב-Safari/);
assert.match(await helpFor('?d=pc', IPHONE), /Ctrl\+Shift\+B/);
for (const h of [help, android, await helpFor('', IPHONE)]) assert.match(h, /javascript:/);

const privacy = await fetch(`${BASE}/privacy`); // the store listing links here: open to everyone
assert.equal(privacy.status, 200);
assert.match(await privacy.text(), /In English/);

// Disconnect everything: Claude stops, and must connect again.
await fetch(`${MOCK}/__config?expires_in=3600`);
const off = await get(`${BASE}/`, { method: 'POST', body: new URLSearchParams({ do: 'all' }) });
assert.match(await off.text(), /נותקו/);
assert.ok(!jar.has('__Host-kk'));
const gone = await fetch(`${BASE}/mcp`, {
  method: 'POST',
  headers: { authorization: `Bearer ${refreshed.access_token}`, 'content-type': 'application/json', accept: 'application/json, text/event-stream' },
  body: JSON.stringify({ jsonrpc: '2.0', id: 99, method: 'tools/list', params: {} }),
});
assert.equal(gone.status, 401);
const dead = await (await refresh()).json();
assert.equal(dead.error, 'invalid_grant', JSON.stringify(dead));
console.log('disconnect ok');

const log = await (await fetch(`${MOCK}/__log`)).json();
assert.ok(log.every((l) => l.auth), 'every REST call carries the user token');
console.log(`\nREST calls: ${log.length}; without x-acting-company: ${log.filter((l) => !l.company).map((l) => l.table).join(', ')}`);
for (const l of log.slice(0, 40)) console.log(' ', l.table, decodeURIComponent(l.query));
console.log('\nALL OK');
