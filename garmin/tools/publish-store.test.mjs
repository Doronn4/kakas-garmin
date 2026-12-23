// The store script against a made-up store: node --test garmin/tools/publish-store.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Store, StoreError, parseNotes, publish, check, APP_ID } from './publish-store.mjs';

const DEV = '11111111-2222-3333-4444-555555555555';
const NOTES = { he: 'שעונים חדשים', en: 'New watches' };
let server, base, iq, state;

const listing = () => ({
  externalAppVersion: '1.1.0', betaApp: false, category: 'tools', policyUrl: 'https://example.test/privacy',
  devEmail: 'dev@example.test', selectedCountries: ['IL'], paymentModel: 0, serverOnly: 'not a form field',
  localizedAppModel: [
    { appLocale: 'he', appTitle: 'קקסיה', appDescription: 'תיאור', appWhatsNew: 'ישן', heroImageUrl: '/hero.png' },
    { appLocale: 'en', appTitle: 'Kakas', appDescription: 'Text', appWhatsNew: 'Old', heroImageUrl: '/hero.png' },
  ],
});
const body = async (req) => { const parts = []; for await (const c of req) parts.push(c); return Buffer.concat(parts); };

before(async () => {
  server = http.createServer(async (req, res) => {
    const url = new URL(req.url, base);
    const send = (status, data, headers = {}) => { res.writeHead(status, headers); res.end(typeof data === 'string' ? data : JSON.stringify(data)); };
    const api = `/api/ciq-developerservices`;
    const app = `${api}/developers/${DEV}/apps/${APP_ID}`;
    if (url.pathname === '/sso/signin' && req.method === 'GET')
      return send(200, '<form><input type="hidden" value="c&amp;1" name="_csrf"/></form>', { 'set-cookie': 'sso=1; Path=/' });
    if (url.pathname === '/sso/signin') {
      const form = new URLSearchParams((await body(req)).toString());
      assert.equal(form.get('_csrf'), 'c&1');
      assert.match(req.headers.cookie ?? '', /sso=1/);
      if (state.mfa) return send(200, 'var status = "MFA_REQUIRED";');
      return form.get('password') === 'right' ? send(200, 'x?ticket=ST-1-abc"') : send(200, 'var status = "FAIL";');
    }
    if (url.pathname === '/api/auth/login') return send(302, '', { location: '/home', 'set-cookie': 'session=ok; Path=/; HttpOnly' });
    if (url.pathname === '/home') return send(200, 'hi');
    if (!/session=ok/.test(req.headers.cookie ?? '')) return send(401, 'no session');
    if (url.pathname === `${api}/developers`) return send(200, { id: '99999999-2222-3333-4444-555555555555', developer: { id: DEV } });
    if (url.pathname === `${api}/developers/${DEV}/apps`) return send(200, [{ id: APP_ID }]);
    if (url.pathname.endsWith('/apps')) return send(403, 'no');
    if (url.pathname === `${app}/metadata`) return send(200, state.listing);
    state.writes.push(`${req.method} ${url.pathname}`);
    if (url.pathname === `${api}/iqFiles/validate`) {
      assert.equal(url.searchParams.get('appId'), APP_ID);
      assert.match((await body(req)).toString('latin1'), /name="appBinaryFile"; filename="kakas\.iq"[\s\S]*PACKAGE/);
      return state.rejects ? send(200, { errors: ['bad package'] }) : send(200, { tempFileId: 'tmp-1' });
    }
    if (url.pathname === `${app}/version`) {
      assert.deepEqual(JSON.parse(await body(req)), { tempFileId: 'tmp-1', appVersion: '1.2.0' });
      state.listing.externalAppVersion = '1.2.0';
      return send(200, '');
    }
    if (url.pathname === app && req.method === 'PUT') {
      if (state.saveFails) return send(500, 'token=SECRET broke');
      const text = (await body(req)).toString('utf8');
      assert.match(text, /name="appMetadata"/);
      state.saved = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
      return send(200, '');
    }
    send(404, 'none');
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  base = `http://127.0.0.1:${server.address().port}`;
  iq = join(mkdtempSync(join(tmpdir(), 'kakas-')), 'kakas.iq');
  writeFileSync(iq, 'PACKAGE');
});
after(() => server.close());
beforeEach(() => { state = { listing: listing(), writes: [] }; });

const signedIn = async () => { const s = new Store({ store: base, sso: base }); await s.signIn('me', 'right'); return s; };

test('uploads the version, and changes only the version and What\'s New', async () => {
  assert.equal(await publish(await signedIn(), { iq, version: '1.2.0', notes: NOTES }), 'uploaded');
  const { localizedAppModel: [he, en], ...rest } = state.saved;
  assert.equal(he.appWhatsNew, NOTES.he);
  assert.equal(en.appWhatsNew, NOTES.en);
  assert.equal(he.appTitle, 'קקסיה');
  assert.equal(en.appDescription, 'Text');
  assert.equal(he.deleteHeroImage, false);
  assert.deepEqual(rest.selectedCountries, ['IL']);
  assert.equal(rest.devEmail, 'dev@example.test');
  assert.equal(rest.tempFileId, 'tmp-1');
  assert.equal(rest.externalAppVersion, '1.2.0');
  assert.equal('serverOnly' in rest, false);
});

test('checking writes nothing', async () => {
  await check(await signedIn(), { version: '1.2.0', notes: NOTES });
  assert.deepEqual(state.writes, []);
});

test('a version that is already there is not uploaded again', async () => {
  state.listing.externalAppVersion = '1.2.0';
  for (const m of state.listing.localizedAppModel) m.appWhatsNew = m.appLocale === 'he' ? NOTES.he : NOTES.en;
  assert.equal(await publish(await signedIn(), { iq, version: '1.2.0', notes: NOTES }), 'already there');
  assert.deepEqual(state.writes, []);
});

test('after an upload whose details were not saved, only the details are sent', async () => {
  state.saveFails = true;
  const store = await signedIn();
  await assert.rejects(publish(store, { iq, version: '1.2.0', notes: NOTES }), (e) => e instanceof StoreError && !/SECRET/.test(e.message));
  state.saveFails = false;
  state.writes = [];
  assert.equal(await publish(store, { iq, version: '1.2.0', notes: NOTES }), 'details saved');
  assert.deepEqual(state.writes.map((w) => w.split(' ')[0]), ['PUT']);
});

// The real store had 1.1.0 out, but no usable externalAppVersion (seen 2026-12-23).
test('finds the version in the package\'s details when the listing has none', async () => {
  for (const missing of [undefined, null, '']) {
    state.listing.externalAppVersion = missing;
    state.listing.appIqFileInfoResult = { newAppVersion: '1.1.0' };
    assert.match(await check(await signedIn(), { version: '1.1.0', notes: null }), /has 1\.1\.0 .*Nothing to publish/);
    assert.match(await check(await signedIn(), { version: '1.2.0', notes: NOTES }), /would upload 1\.2\.0/);
  }
});

test('a version whose details were not saved is not uploaded twice', async () => {
  state.listing.appIqFileInfoResult = { newAppVersion: '1.2.0' }; // externalAppVersion is still 1.1.0
  assert.equal(await publish(await signedIn(), { iq, version: '1.2.0', notes: NOTES }), 'details saved');
  assert.deepEqual(state.writes.map((w) => w.split(' ')[0]), ['PUT']);
  assert.equal(state.saved.externalAppVersion, '1.2.0');
});

test('with no version anywhere, names the fields but not what is in them', async () => {
  state.listing.externalAppVersion = null;
  state.listing.appIqFileInfoResult = { someVersion: 'PRIVATE' };
  await assert.rejects(check(await signedIn(), { version: '1.2.0', notes: NOTES }), (e) =>
    e instanceof StoreError && /externalAppVersion: null/.test(e.message) && /someVersion: string/.test(e.message)
    && !/PRIVATE|dev@example/.test(e.message));
});

for (const [name, change, message] of [
  ['an older version', (l) => { l.externalAppVersion = '1.10.0'; }, /1\.10\.0/],
  ['a listing with no regional limits', (l) => { l.selectedCountries = []; }, /countr/],
  ['a beta app', (l) => { l.betaApp = true; }, /beta/],
  ['a missing language', (l) => { l.localizedAppModel.pop(); }, /English/],
  ['a language with no notes', (l) => { l.localizedAppModel.push({ appLocale: 'fr' }); }, /fr/],
]) {
  test(`stops before uploading on ${name}`, async () => {
    change(state.listing);
    await assert.rejects(publish(await signedIn(), { iq, version: '1.2.0', notes: NOTES }), message);
    assert.deepEqual(state.writes, []);
  });
}

test('a refused package stops before a version is made', async () => {
  state.rejects = true;
  await assert.rejects(publish(await signedIn(), { iq, version: '1.2.0', notes: NOTES }), /bad package/);
  assert.equal(state.writes.length, 1);
});

test('says why a sign-in failed', async () => {
  const store = new Store({ store: base, sso: base });
  await assert.rejects(store.signIn('me', 'wrong'), /username or password/);
  state.mfa = true;
  await assert.rejects(store.signIn('me', 'right'), /two-step/);
});

test('reads What\'s New in both languages, and wants both', () => {
  const text = '# 1.2.0\r\n\r\n## עברית\r\n\r\n• שורה\r\n• עוד\r\n\r\n## English\r\n\r\n• Line\r\n';
  assert.deepEqual(parseNotes(text), { he: '• שורה\n• עוד', en: '• Line' });
  assert.throws(() => parseNotes('## עברית\n\nטקסט\n\n## English\n\n'), /English/);
  assert.throws(() => parseNotes('## English\n\ntext'), /עברית/);
});
