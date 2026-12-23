// Is a deployed server up? Signed-out requests only, so it is safe against the live one.
//   node test/live.mjs https://kakas-mcp.doronm.workers.dev
import assert from 'node:assert/strict';

const BASE = (process.argv[2] || process.env.BASE || 'http://127.0.0.1:8787').replace(/\/$/, '');
const ask = (path, init) => fetch(BASE + path, { redirect: 'manual', signal: AbortSignal.timeout(15_000), ...init });

async function look() {
  const privacy = await ask('/privacy');
  assert.equal(privacy.status, 200, '/privacy');
  assert.match(await privacy.text(), /<html[^>]*lang="he"/, '/privacy is the Hebrew page');
  const oauth = await ask('/.well-known/oauth-authorization-server');
  assert.equal(oauth.status, 200, 'OAuth metadata');
  assert.equal(new URL((await oauth.json()).token_endpoint).origin, new URL(BASE).origin, 'OAuth token endpoint');
  assert.equal((await ask('/mcp', { method: 'POST' })).status, 401, '/mcp without a login');
  assert.equal((await ask('/watch/summary')).status, 401, '/watch/summary without a token');
}

// A new version takes a few seconds to reach everywhere.
for (let left = 5; ; left--) {
  try {
    await look();
    break;
  } catch (e) {
    if (!left) throw e;
    await new Promise((done) => setTimeout(done, 4000));
  }
}
console.log(`LIVE OK: ${BASE}`);
