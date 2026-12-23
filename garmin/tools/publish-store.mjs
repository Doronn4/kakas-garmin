// Puts new versions of the public watch app on the Connect IQ store, and keeps its description and
// images there the same as in store/. No dependencies.
//
//   node garmin/tools/publish-store.mjs notes              the version in manifest.xml has its What's New
//   node garmin/tools/publish-store.mjs files              the description and images fit the store's limits
//   node garmin/tools/publish-store.mjs check              signs in, and says what the next two would do
//   node garmin/tools/publish-store.mjs publish --iq <file>
//   node garmin/tools/publish-store.mjs listing            the description, What's New and images
//
// What's New comes from store/whats-new/<version>.md. The sign-in is GARMIN_USERNAME and
// GARMIN_PASSWORD; it can't pass a two-step sign-in.
//
// Garmin has no public upload API. These are the calls its own developer dashboard makes, as worked
// out in https://github.com/NxT-Solutions/Traceway (MIT), so they can change without notice. Every
// step checks its answer. The listing's other fields are sent back as they are. The repository and its logs are public, so nothing here prints a password,
// a cookie, a ticket or an answer in full.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

// The public app's page on the store (not the app ID inside the package: see build-store.ps1).
export const APP_ID = '4328764a-2024-454a-8142-39c83561c003';
const GARMIN = fileURLToPath(new URL('..', import.meta.url));
const AGENT = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36';
const TEXT_LIMIT = 4000;
const SCREEN_LIMIT = 5;
// Each icon: its file, its width, the form field it goes up in, and where the listing has its address.
const ICONS = [
  { label: 'icon', file: 'cover-500.png', width: 500, field: 'iconFile', url: 'iconUrl' },
  { label: 'device icon', file: 'icon-128.png', width: 128, field: 'iconFile24bit', url: 'appIconUrl24bit', optional: true },
  { label: 'device icon in 64 colours', file: 'icon-128-64.png', width: 128, field: 'iconFile64bit', url: 'appIconUrl64bit', optional: true },
];
// The fields the dashboard's form sends. The store's answer has more, which it doesn't take back.
const FORM_FIELDS = [
  'category', 'subCategory', 'policyUrl', 'devEmail', 'sourceUrl', 'videoUrl', 'reviewNotificationActive',
  'migrationAllowed', 'paymentModel', 'selectedAntPlusProfiles', 'hardwareProductUrl', 'selectedCountries',
  'iosAppUrl', 'androidAppUrl', 'additionalAndroidAppUrls', 'additionalIosAppUrls', 'betaApp', 'shadowApp',
  'selectedActivityTypes', 'requiringExternalSubscription', 'requestingTips', 'externalAppVersion',
];

export class StoreError extends Error {}

const isId = (v) => typeof v === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v);
const brief = (text) => text.replace(/(ticket|token|session|cookie)["']?\s*[=:]\s*\S+/gi, '$1=…').replace(/\s+/g, ' ').slice(0, 300);
const unescape = (s) => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const attribute = (tag, name) => tag.match(new RegExp(`\\b${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, 'i'))?.slice(1).find((v) => v !== undefined);
const language = (locale) => (/^(he|iw)/i.test(locale) ? 'he' : /^en/i.test(locale) ? 'en' : null);

function newer(a, b) {
  const [x, y] = [a, b].map((v) => v.split('.').map(Number));
  for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0);
  return false;
}

// Names and kinds of an answer's fields, never what is in them.
const kind = (v) => (v === null ? 'null' : Array.isArray(v) ? `list of ${v.length}` : v === '' ? 'empty' : typeof v);
const shape = (o) => Object.entries(o ?? {}).map(([k, v]) => `${k}: ${kind(v)}`).join(', ') || 'none';

/**
 * The newest version the listing knows. externalAppVersion can be empty, or still the old one when an
 * upload's details were not saved; the package's own details have the uploaded version.
 */
function storeVersion(listing) {
  const found = [listing.externalAppVersion, listing.appIqFileInfoResult?.newAppVersion].filter((v) => /^\d+(\.\d+)*$/.test(v ?? ''));
  if (!found.length) throw new StoreError(`The store did not say which version it has. Its fields: ${shape(listing)}. In appIqFileInfoResult: ${shape(listing.appIqFileInfoResult)}.`);
  return found.reduce((a, b) => (newer(b, a) ? b : a));
}

// The store lays its texts out left to right, so each Hebrew line carries its own direction marks.
const rightToLeft = (text) => text.split('\n').map((l) => (l.trim() ? `\u202b${l}\u202c` : l)).join('\n');

/** The Hebrew and English texts of a store/whats-new/<version>.md file, or of store/description.md. */
export function parseNotes(text, what = 'What\'s New') {
  const section = (title) => {
    const found = text.replace(/\r/g, '').split(/^## +/m).slice(1).find((s) => s.split('\n')[0].trim() === title);
    const body = found?.slice(found.indexOf('\n') + 1).trim();
    if (!body || !found.includes('\n')) throw new StoreError(`${what} has no text under "## ${title}".`);
    const ready = title === 'English' ? body : rightToLeft(body);
    if (ready.length > TEXT_LIMIT) throw new StoreError(`${what} in ${title} is over ${TEXT_LIMIT} characters.`);
    return ready;
  };
  return { he: section('עברית'), en: section('English') };
}

/** The description and images as the store should have them, within the dashboard's own limits. */
export function readListing(dir) {
  const image = (name, kilobytes, width, height = width) => {
    const content = existsSync(join(dir, name)) ? readFileSync(join(dir, name)) : null;
    if (content?.toString('latin1', 1, 4) !== 'PNG') throw new StoreError(`store/${name} is missing, or is not a PNG.`);
    if (content.length > kilobytes * 1024) throw new StoreError(`store/${name} is over ${kilobytes} KB.`);
    const size = [content.readUInt32BE(16), content.readUInt32BE(20)];
    if (width && (size[0] !== width || size[1] !== height)) throw new StoreError(`store/${name} is ${size.join('x')}, not ${width}x${height}.`);
    return { name, content };
  };
  const screens = readdirSync(dir).filter((f) => /^screen-.*\.png$/.test(f)).sort();
  if (!screens.length || screens.length > SCREEN_LIMIT) throw new StoreError(`store/ has ${screens.length} screen images, and the store takes 1 to ${SCREEN_LIMIT}.`);
  return {
    description: parseNotes(readFileSync(join(dir, 'description.md'), 'utf8'), 'The description'),
    icons: ICONS.map((icon) => ({ ...icon, ...image(icon.file, icon.optional ? 150 : 300, icon.width) })),
    hero: image('hero-1440x720.png', 2048, 1440, 720),
    screens: screens.map((name) => image(name, 150)),
  };
}

export class Store {
  constructor({ store = 'https://apps.garmin.com', sso = 'https://sso.garmin.com' } = {}) {
    this.store = store;
    this.sso = sso;
    this.api = `${store}/api/ciq-developerservices`;
    this.cookies = [];
  }

  // fetch keeps no cookies, so follow redirects here and send each host its own.
  async request(method, address, { body, headers = {}, expect = [200], binary = false } = {}) {
    let url = new URL(address);
    const what = `${method} ${url.host}${url.pathname}`;
    for (let hop = 0; hop < 10; hop++) {
      const cookie = this.cookies.filter((c) => c.host === url.hostname || (c.wide && url.hostname.endsWith(`.${c.host}`))).map((c) => `${c.name}=${c.value}`).join('; ');
      const res = await fetch(url, { method, body, redirect: 'manual', signal: AbortSignal.timeout(180_000), headers: { 'user-agent': AGENT, ...headers, ...(cookie && { cookie }) } })
        .catch((e) => { throw new StoreError(`${what} got no answer: ${e.cause?.code ?? e.name}.`); });
      for (const line of res.headers.getSetCookie()) this.keep(line, url.hostname);
      const next = res.headers.get('location');
      if (res.status >= 300 && res.status < 400 && next) {
        await res.arrayBuffer();
        url = new URL(next, url);
        [method, body, headers] = ['GET', undefined, {}];
        continue;
      }
      if (binary && res.status === 200) return { status: 200, bytes: Buffer.from(await res.arrayBuffer()) };
      const text = await res.text();
      if (!expect.includes(res.status)) throw new StoreError(`${what} answered ${res.status}: ${brief(text)}`);
      return { status: res.status, text };
    }
    throw new StoreError(`${what} redirected too many times.`);
  }

  keep(line, host) {
    const [pair, ...rest] = line.split(';');
    const name = pair.slice(0, pair.indexOf('=')).trim();
    const domain = rest.map((r) => r.trim().match(/^domain=\.?(.+)$/i)?.[1]).find(Boolean)?.toLowerCase();
    if (domain && host !== domain && !host.endsWith(`.${domain}`)) return;
    const cookie = { name, value: pair.slice(pair.indexOf('=') + 1).trim(), host: domain ?? host, wide: Boolean(domain) };
    this.cookies = this.cookies.filter((c) => c.name !== name || c.host !== cookie.host);
    if (cookie.value && !/max-age=0\b/i.test(line)) this.cookies.push(cookie);
  }

  async json(method, url, options) {
    const { text } = await this.request(method, url, { ...options, headers: { accept: 'application/json', ...options?.headers } });
    try {
      return text.trim() ? JSON.parse(text) : null;
    } catch {
      throw new StoreError(`${method} ${new URL(url).pathname} did not answer with JSON.`);
    }
  }

  async signIn(username, password) {
    const service = `${this.store}/api/auth/login?returnTo=%2Fen-US%2Fdeveloper%2Fdashboard`;
    const address = `${this.sso}/sso/signin?${new URLSearchParams({ service, clientId: 'APPS_LIBRARY', embedWidget: 'true' })}`;
    const { text: page } = await this.request('GET', address);
    const form = new URLSearchParams();
    for (const [tag] of page.matchAll(/<input\b[^>]*>/gi)) {
      const name = attribute(tag, 'name');
      if (name) form.set(name, unescape(attribute(tag, 'value') ?? ''));
    }
    form.set('username', username);
    form.set('password', password);
    form.set('embed', 'true');
    const { text } = await this.request('POST', address, {
      body: form.toString(),
      headers: { 'content-type': 'application/x-www-form-urlencoded', origin: this.sso, referer: address },
    });
    const ticket = text.match(/ticket=([A-Za-z0-9-]+)/)?.[1];
    if (!ticket) {
      const status = text.match(/var\s+status\s*=\s*"([^"]+)"/)?.[1] ?? 'no ticket came back';
      const why = status === 'FAIL' ? 'Garmin refused the username or password'
        : /mfa/i.test(status) ? 'the account has a two-step sign-in, which this script can\'t pass' : status;
      throw new StoreError(`Could not sign in to Garmin: ${brief(why)}.`);
    }
    await this.request('GET', `${service}&ticket=${ticket}`);
    this.developer = await this.findDeveloper();
  }

  // The account has several ids. The right one is the one whose apps include ours.
  async findDeveloper() {
    const user = await this.json('GET', `${this.api}/developers`);
    for (const id of [...Object.values(user?.developer ?? {}), ...Object.values(user ?? {})].filter(isId)) {
      const { status, text } = await this.request('GET', `${this.api}/developers/${id}/apps?locale=en-US`, { expect: [200, 400, 403, 404] });
      if (status === 200 && text.includes(APP_ID)) return id;
    }
    throw new StoreError('Signed in to Garmin, but this account does not own the Kakas app.');
  }

  get app() { return `${this.api}/developers/${this.developer}/apps/${APP_ID}`; }

  listing() { return this.json('GET', `${this.app}/metadata?isShadowApp=false`); }

  async upload(iq, version) {
    const form = new FormData();
    form.append('appBinaryFile', new Blob([readFileSync(iq)], { type: 'application/octet-stream' }), basename(iq));
    const query = new URLSearchParams({ isNewAppVersion: 'true', appVersion: version, appId: APP_ID });
    const answer = await this.json('POST', `${this.api}/iqFiles/validate?${query}`, { body: form });
    if (!answer?.tempFileId) throw new StoreError(`The store did not accept the package: ${brief(JSON.stringify(answer))}`);
    await this.request('POST', `${this.app}/version?locale=en-US&juniorAppUpdate=false`, {
      body: JSON.stringify({ tempFileId: answer.tempFileId, appVersion: version }),
      headers: { 'content-type': 'application/json', accept: 'application/json' },
      expect: [200, 201, 204],
    });
    return answer.tempFileId;
  }

  /** The file at an address the listing gave, or null if there is none. */
  async download(address) {
    if (!address) return null;
    return (await this.request('GET', new URL(address, this.store), { binary: true, expect: [200, 404] })).bytes ?? null;
  }

  async addScreen({ name, content }, order) {
    const form = new FormData();
    form.append('screenshotFile', new Blob([content], { type: 'image/png' }), name);
    await this.request('POST', `${this.app}/screenshots?orderValue=${order}&juniorAppUpdate=false`, { body: form, headers: { accept: 'application/json' }, expect: [200, 201, 204] });
  }

  async deleteScreen(id) {
    await this.request('DELETE', `${this.app}/screenshots/${encodeURIComponent(id)}?juniorAppUpdate=false`, { expect: [200, 204] });
  }

  async save(details, icons = []) {
    const form = new FormData();
    for (const { field, name, content } of icons) form.append(field, new Blob([content], { type: 'image/png' }), name);
    form.append('appMetadata', new Blob([JSON.stringify(details)], { type: 'application/json' }), 'blob');
    await this.request('PUT', this.app, { body: form, headers: { accept: 'application/json' }, expect: [200, 201, 204] });
  }
}

// Stops on a listing that is not the one this script was made for.
function verify(listing) {
  if (!Array.isArray(listing?.localizedAppModel)) throw new StoreError('The store\'s answer about the listing is not what it used to be.');
  if (listing.betaApp) throw new StoreError('This is the beta app\'s listing, not the public one\'s.');
  // The app is for Israel only. An empty list would be sent as no limit at all.
  if (!listing.selectedCountries?.length) throw new StoreError('The listing has no countries set. Set its regional limits on the dashboard first.');
  const locales = listing.localizedAppModel.map((m) => m.appLocale ?? '');
  for (const locale of locales) if (!language(locale)) throw new StoreError(`The listing has a language this script has no texts for: ${locale}.`);
  for (const [code, name] of [['he', 'Hebrew'], ['en', 'English']]) if (!locales.some((l) => language(l) === code)) throw new StoreError(`The listing has no ${name} texts.`);
}

/** What the form would send: the listing as it is, except for what change() returns for each language. */
function asForm(listing, version, change) {
  const details = Object.fromEntries(FORM_FIELDS.filter((f) => listing[f] != null).map((f) => [f, listing[f]]));
  details.localizedAppModel = listing.localizedAppModel.map(({ heroImageBase64Encoded, ...model }) =>
    ({ ...model, ...(model.heroImageUrl && { deleteHeroImage: false }), ...change(model, language(model.appLocale)) }));
  details.externalAppVersion = version;
  return details;
}

const same = (there, wanted) => (there ?? '').replace(/\r/g, '').trim() === wanted;

/** What publishing the version would send. Stops on anything unexpected. */
function plan(listing, version, notes) {
  verify(listing);
  const live = storeVersion(listing);
  if (newer(live, version)) throw new StoreError(`The store already has ${live}, which is newer than ${version}.`);
  const there = live === version;
  if (!notes) {
    if (there) return { live, there, changed: false };
    throw new StoreError(`Version ${version} has no What's New file.`);
  }
  const changed = listing.localizedAppModel.some((m) => !same(m.appWhatsNew, notes[language(m.appLocale)]));
  return { live, there, changed, details: asForm(listing, version, (_, lang) => ({ appWhatsNew: notes[lang] })) };
}

/** What differs between the store's description, What's New and images, and the files in store/. */
async function compare(store, listing, wanted, { version, notes }) {
  verify(listing);
  const live = storeVersion(listing);
  const files = listing.appFileCoordinates ?? {};
  const [ids, urls] = [listing.screenshotIds, files.screenshotUrls];
  if (!files.iconUrl || !Array.isArray(ids) || !Array.isArray(urls) || ids.length !== urls.length)
    throw new StoreError(`The store's list of images is not what it used to be. Its fields: ${shape(listing)}. In appFileCoordinates: ${shape(files)}.`);
  const differs = async (url, image) => !(await store.download(url))?.equals(image.content);
  // An optional icon is only replaced: the script does not add one the store never had.
  const kept = wanted.icons.filter((i) => files[i.url] || !i.optional);
  const [icons, heroes, screens] = await Promise.all([
    Promise.all(kept.map((i) => differs(files[i.url], i))),
    Promise.all(listing.localizedAppModel.map((m) => differs(m.heroImageUrl, wanted.hero))),
    Promise.all(wanted.screens.map((s, i) => differs(urls[i], s))),
  ]);
  const newIcons = kept.filter((_, i) => icons[i]);
  const newScreens = wanted.screens.map((image, order) => ({ image, order, old: ids[order] })).filter((_, i) => screens[i]);
  const extra = ids.slice(wanted.screens.length);

  const changes = [];
  const hero = wanted.hero.content.toString('base64');
  const details = asForm(listing, live, (model, lang) => {
    const texts = { appDescription: wanted.description[lang], ...(notes && live === version && { appWhatsNew: notes[lang] }) };
    if (!same(model.appDescription, texts.appDescription)) changes.push(`${model.appLocale} description`);
    if (texts.appWhatsNew && !same(model.appWhatsNew, texts.appWhatsNew)) changes.push(`${model.appLocale} What's New`);
    if (!heroes[listing.localizedAppModel.findIndex((m) => m.appLocale === model.appLocale)]) return texts;
    changes.push(`${model.appLocale} banner`);
    return { ...texts, heroImageBase64Encoded: hero, heroImageUrl: `data:image/png;base64,${hero}`, deleteHeroImage: undefined };
  });
  changes.push(...newIcons.map((i) => i.label), ...newScreens.map((s) => `screen ${s.order + 1}`));
  if (extra.length) changes.push(`${extra.length} screen(s) removed`);
  return { changes, details, newIcons, newScreens, extra, count: ids.length };
}

/** Says what updateListing() would change. Writes nothing. */
export async function checkListing(store, wanted, release) {
  const { changes } = await compare(store, await store.listing(), wanted, release);
  return changes.length ? `The listing would get a new: ${changes.join(', ')}.` : 'The listing is up to date.';
}

/** Makes the listing the same as store/. Safe to repeat: it sends only what still differs. */
export async function updateListing(store, wanted, release) {
  const { changes, details, newIcons, newScreens, extra, count } = await compare(store, await store.listing(), wanted, release);
  if (!changes.length) return 'the listing is up to date';
  // The dashboard's own order: the screens one by one, then everything else in one form. The store
  // takes at most five screens and at least one, so an old one goes first unless it is the last.
  for (const { image, order, old } of newScreens) {
    if (old && count > 1) await store.deleteScreen(old);
    await store.addScreen(image, order);
    if (old && count <= 1) await store.deleteScreen(old);
  }
  for (const id of extra) await store.deleteScreen(id);
  await store.save(details, newIcons);
  return `updated ${changes.join(', ')}`;
}

/** Says what publish() would do. Writes nothing. */
export async function check(store, { version, notes }) {
  const listing = await store.listing();
  const { live, there, changed } = plan(listing, version, notes);
  const languages = listing.localizedAppModel.map((m) => m.appLocale).join(', ');
  return `The store has ${live} (${languages}). ` + (!there ? `Publishing would upload ${version}.` : changed ? 'Publishing would only save What\'s New.' : 'Nothing to publish.');
}

/** Uploads the version and saves its What's New. Safe to repeat: it does only what is still missing. */
export async function publish(store, { iq, version, notes }) {
  const now = plan(await store.listing(), version, notes);
  if (now.there && !now.changed) return 'already there';
  if (now.there) {
    await store.save(now.details);
    return 'details saved';
  }
  const tempFileId = await store.upload(iq, version);
  // Read the listing again: the new version may have changed it.
  const { details } = plan(await store.listing(), version, notes);
  await store.save({ ...details, tempFileId });
  return 'uploaded';
}

async function main([command, ...args]) {
  const version = readFileSync(join(GARMIN, 'manifest.xml'), 'utf8').match(/<iq:application\b[^>]*\sversion="(\d+\.\d+\.\d+)"/)?.[1];
  if (!version) throw new StoreError('manifest.xml has no version like 1.2.0.');
  const dir = join(GARMIN, 'store');
  const file = join(dir, 'whats-new', `${version}.md`);
  const notes = existsSync(file) ? parseNotes(readFileSync(file, 'utf8')) : null;
  if (command === 'notes') {
    if (!notes) throw new StoreError(`Version ${version} is new, so it needs garmin/store/whats-new/${version}.md.`);
    return `What's New for ${version} is ready.`;
  }
  const iq = args[args.indexOf('--iq') + 1];
  if (!['files', 'check', 'listing'].includes(command) && (command !== 'publish' || !args.includes('--iq') || !iq))
    throw new StoreError('Use: publish-store.mjs notes | files | check | publish --iq <file> | listing');
  const wanted = readListing(dir);
  if (command === 'files') return `The description and ${wanted.screens.length} screens are ready.`;
  const { GARMIN_USERNAME: username, GARMIN_PASSWORD: password } = process.env;
  if (!username || !password) throw new StoreError('Set GARMIN_USERNAME and GARMIN_PASSWORD.');
  const store = new Store();
  await store.signIn(username, password);
  if (command === 'check') return `${await check(store, { version, notes })}\n${await checkListing(store, wanted, { version, notes })}`;
  if (command === 'listing') return `Store listing: ${await updateListing(store, wanted, { version, notes })}.`;
  return `${version}: ${await publish(store, { iq, version, notes })}.`;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    console.log(await main(process.argv.slice(2)));
  } catch (e) {
    if (!(e instanceof StoreError)) throw e;
    console.error(`${process.env.GITHUB_ACTIONS ? '::error::' : ''}${e.message}`);
    process.exitCode = 1;
  }
}
