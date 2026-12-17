// End-to-end check against `wrangler dev` and the mock: register a client, consent, sign
// in, get tokens, list and call every tool, refresh, and check what reached "Supabase".
import crypto from 'node:crypto';
import assert from 'node:assert/strict';

const BASE = process.env.BASE || 'http://127.0.0.1:8787';
const jar = new Map();
const keepCookies = (res) => {
  for (const c of res.headers.getSetCookie?.() ?? []) {
    const [kv] = c.split(';');
    const [k, ...v] = kv.split('=');
    jar.set(k.trim(), v.join('='));
  }
};
const cookie = () => [...jar].map(([k, v]) => `${k}=${v}`).join('; ');
const get = async (url, init = {}) => {
  const res = await fetch(url, { redirect: 'manual', ...init, headers: { ...(init.headers || {}), cookie: cookie() } });
  keepCookies(res);
  return res;
};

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

const consent = await get(authUrl);
const html = await consent.text();
assert.equal(consent.status, 200, html);
assert.match(html, /קריאה בלבד/);
const handle = html.match(/name="handle" value="([^"]+)"/)[1];

const MODE = process.env.MODE || 'paste';
let done;
if (MODE === 'paste') {
  assert.match(html, /name="code"/);
  const bad = await get(`${BASE}/authorize`, { method: 'POST', body: new URLSearchParams({ handle, decision: 'approve', code: 'not a code!' }) });
  assert.equal(bad.status, 400);
  assert.match(await bad.text(), /לא הודבק קוד חיבור תקין/);
  const expired = await get(`${BASE}/authorize`, { method: 'POST', body: new URLSearchParams({ handle, decision: 'approve', code: 'used-token-123' }) });
  assert.equal(expired.status, 400);
  assert.match(await expired.text(), /הקוד לא תקף/);
  // The whole stored session JSON works too, and the same handle is still good after errors.
  done = await get(`${BASE}/authorize`, { method: 'POST', body: new URLSearchParams({ handle, decision: 'approve', code: JSON.stringify({ access_token: 'x', refresh_token: 'rt-from-site' }) }) });
  console.log('paste mode: bad code and used code rejected, then accepted');
  const help = await (await fetch(`${BASE}/help`)).text();
  assert.match(help, /javascript:/);
} else {
  const approve = await get(`${BASE}/authorize`, { method: 'POST', body: new URLSearchParams({ handle, decision: 'approve' }) });
  assert.equal(approve.status, 302);
  const toSupabase = approve.headers.get('location');
  console.log('redirects to supabase:', toSupabase.replace(/code_challenge=[^&]+/, 'code_challenge=…'));
  assert.match(toSupabase, /\/auth\/v1\/authorize\?provider=google/);
  const fromSupabase = await get(toSupabase); // the mock "signs in" and sends us back
  const callback = fromSupabase.headers.get('location');
  assert.match(callback, /\/callback\?state=.+&code=/);
  done = await get(callback);
}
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

// Refresh: a new access token, backed by a refreshed Supabase session.
const refreshed = await (await fetch(asm.token_endpoint, {
  method: 'POST',
  body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token, client_id: reg.client_id, resource: prm.resource }),
})).json();
assert.ok(refreshed.access_token, JSON.stringify(refreshed));
const after = await rpc(refreshed.access_token, 'tools/call', { name: 'get_my_profile', arguments: {} });
assert.ok(!after.result.isError);
console.log('\nrefresh ok');

const log = await (await fetch('http://127.0.0.1:54321/__log')).json();
assert.ok(log.every((l) => l.auth), 'every REST call carries the user token');
console.log(`\nREST calls: ${log.length}; without x-acting-company: ${log.filter((l) => !l.company).map((l) => l.table).join(', ')}`);
for (const l of log.slice(0, 40)) console.log(' ', l.table, decodeURIComponent(l.query));
console.log('\nALL OK');
