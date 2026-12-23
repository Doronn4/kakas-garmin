// The store script against a made-up store: node --test garmin/tools/publish-store.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Store, StoreError, parseNotes, readListing, publish, check, checkListing, updateListing, APP_ID } from './publish-store.mjs';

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
// The store's images are its files, by address. What the repo wants is in WANTED.
const image = (text) => ({ name: `${text}.png`, content: Buffer.from(text) });
const WANTED = {
  description: { he: 'תיאור חדש', en: 'New text' },
  icons: [
    { ...image('new-icon'), label: 'icon', field: 'iconFile', url: 'iconUrl' },
    { ...image('new-24'), label: 'device icon', field: 'iconFile24bit', url: 'appIconUrl24bit', optional: true },
    { ...image('new-64'), label: 'device icon in 64 colours', field: 'iconFile64bit', url: 'appIconUrl64bit', optional: true },
  ],
  hero: image('new-hero'),
  screens: [image('a'), image('b'), image('c')],
};
const withImages = (screens = ['a', 'old-1', 'old-2', 'old-3', 'old-4']) => {
  state.screens = screens.map((content, i) => ({ id: `s${i}`, content }));
  state.files = { '/icon.png': 'old-icon', '/24.png': 'old-24', '/hero.png': 'old-hero' };
};
const parts = (text) => Object.fromEntries([...text.matchAll(/name="(\w+)"; filename="([^"]+)"\r\n[^\r]*\r\n\r\n([\s\S]*?)\r\n--/g)].map((m) => [m[1], m[3]]));
const RELEASE = { version: '1.1.0', notes: NOTES };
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
    if (url.pathname === `${app}/metadata`) return send(200, !state.screens ? state.listing : {
      ...state.listing, screenshotIds: state.screens.map((s) => s.id),
      appFileCoordinates: { iconUrl: '/icon.png', appIconUrl24bit: '/24.png', appIconUrl64bit: null, screenshotUrls: state.screens.map((s) => `/screens/${s.id}`) },
    });
    if (req.method === 'GET' && url.pathname.startsWith('/screens/')) return send(200, state.screens.find((s) => `/screens/${s.id}` === url.pathname).content);
    if (req.method === 'GET' && state.files?.[url.pathname]) return send(200, state.files[url.pathname]);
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
    if (url.pathname === `${app}/screenshots` && req.method === 'POST') {
      if (state.screens.length >= 5) return send(400, 'too many');
      if (state.addFails) return send(500, 'broke');
      const { screenshotFile } = parts((await body(req)).toString('utf8'));
      state.screens.splice(Number(url.searchParams.get('orderValue')), 0, { id: `n${state.writes.length}`, content: screenshotFile });
      return send(200, '');
    }
    if (url.pathname.startsWith(`${app}/screenshots/`) && req.method === 'DELETE') {
      if (state.screens.length <= 1) return send(400, 'at least one');
      state.screens = state.screens.filter((s) => s.id !== url.pathname.split('/').pop());
      return send(204, '');
    }
    if (url.pathname === app && req.method === 'PUT') {
      if (state.saveFails) return send(500, 'token=SECRET broke');
      const text = (await body(req)).toString('utf8');
      assert.match(text, /name="appMetadata"/);
      state.saved = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
      state.icons = parts(text);
      delete state.icons.appMetadata;
      if (state.screens) { // keep it, so that a second run sees it
        const { iconFile, iconFile24bit } = state.icons;
        if (iconFile) state.files['/icon.png'] = iconFile;
        if (iconFile24bit) state.files['/24.png'] = iconFile24bit;
        for (const m of state.saved.localizedAppModel) if (m.heroImageBase64Encoded) {
          state.files['/hero.png'] = Buffer.from(m.heroImageBase64Encoded, 'base64').toString();
          m.heroImageUrl = '/hero.png';
        }
        Object.assign(state.listing, state.saved);
      }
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
  assert.deepEqual(parseNotes(text), { he: '\u202b• שורה\u202c\n\u202b• עוד\u202c', en: '• Line' });
  assert.throws(() => parseNotes('## עברית\n\nטקסט\n\n## English\n\n'), /English/);
  assert.throws(() => parseNotes('## English\n\ntext'), /עברית/);
});

test('updates the description, What\'s New and images, and nothing else', async () => {
  withImages();
  const store = await signedIn();
  await updateListing(store, WANTED, RELEASE);
  assert.deepEqual(state.screens.map((x) => x.content), ['a', 'b', 'c']);
  // The store has no 64-colour device icon, so it does not get one.
  assert.deepEqual(state.icons, { iconFile: 'new-icon', iconFile24bit: 'new-24' });
  const { localizedAppModel: [he, en], ...rest } = state.saved;
  assert.deepEqual([he.appDescription, en.appDescription], ['תיאור חדש', 'New text']);
  assert.deepEqual([he.appWhatsNew, en.appWhatsNew], [NOTES.he, NOTES.en]);
  assert.deepEqual([he.appTitle, en.appTitle], ['קקסיה', 'Kakas']);
  assert.equal(state.files['/hero.png'], 'new-hero');
  assert.equal(he.deleteHeroImage, undefined);
  assert.deepEqual(rest.selectedCountries, ['IL']);
  assert.equal(rest.devEmail, 'dev@example.test');
  assert.equal(rest.externalAppVersion, '1.1.0');
  assert.equal('tempFileId' in rest, false);
  // Nothing is left to do.
  state.writes = [];
  assert.equal(await updateListing(store, WANTED, RELEASE), 'the listing is up to date');
  assert.deepEqual(state.writes, []);
});

test('checking the listing writes nothing', async () => {
  withImages();
  const text = await checkListing(await signedIn(), WANTED, RELEASE);
  for (const part of ['he description', 'en banner', 'icon', 'screen 2', '2 screen(s) removed']) assert.ok(text.includes(part), `${part}: ${text}`);
  assert.doesNotMatch(text, /screen 1\b/);
  assert.deepEqual(state.writes, []);
});

test('an update that stopped in the middle is finished by the next one', async () => {
  withImages(['x', 'y', 'z']);
  const store = await signedIn();
  state.addFails = true;
  await assert.rejects(updateListing(store, WANTED, RELEASE), StoreError);
  assert.equal(state.screens.length, 2);
  state.addFails = false;
  await updateListing(store, WANTED, RELEASE);
  assert.deepEqual(state.screens.map((x) => x.content), ['a', 'b', 'c']);
});

test('the only screen is replaced without leaving the store with none', async () => {
  withImages(['x']);
  await updateListing(await signedIn(), WANTED, RELEASE);
  assert.deepEqual(state.screens.map((x) => x.content), ['a', 'b', 'c']);
});

test('What\'s New of a version the store does not have yet stays out', async () => {
  withImages();
  await updateListing(await signedIn(), WANTED, { version: '1.2.0', notes: NOTES });
  assert.deepEqual(state.saved.localizedAppModel.map((m) => m.appWhatsNew), ['ישן', 'Old']);
});

test('a listing with its images elsewhere stops before any change', async () => {
  await assert.rejects(updateListing(await signedIn(), WANTED, RELEASE), /list of images.*screenshotIds|list of images/);
  assert.deepEqual(state.writes, []);
});

test('the files in store/ fit the store', () => {
  const real = readListing(fileURLToPath(new URL('../store', import.meta.url)));
  assert.ok(real.screens.length >= 1 && real.screens.length <= 5);
  assert.ok(real.description.he.startsWith('\u202b'));
  assert.throws(() => readListing(tmpdir()), StoreError);
});
