// The Garmin watch app's backend: pairing a watch, and a small summary it can show.
//
// Pairing works like signing in to a TV: the watch asks for a code (POST /watch/pair/start)
// and shows it; on the phone, the user opens /w, types that code and pastes a connection
// code from kakas.org (the same bookmarklet as for Claude). The watch, polling
// /watch/pair/poll, then gets its own long random token. The Supabase session stays here,
// encrypted with a key derived from that token, so KV alone reveals nothing.
import { Rest, RestError, SupabaseAuthError, refreshSession, type SupabaseConfig } from './supabase';
import { UserContext, addDays, todayInIsrael } from './tools';

type Row = Record<string, any>;

interface WatchSession {
  userId: string;
  accessToken: string;
  refreshToken: string;
  expiresAt: number; // ms
}

export interface WatchEnv {
  OAUTH_KV: KVNamespace;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
}

const PAIR_TTL = 600; // seconds a pairing code lives
const enc = new TextEncoder();

const cfg = (env: WatchEnv): SupabaseConfig => ({ url: env.SUPABASE_URL, anonKey: env.SUPABASE_ANON_KEY });

function b64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
function fromB64url(s: string): Uint8Array {
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}
const randomToken = (n = 32) => b64url(crypto.getRandomValues(new Uint8Array(n)));

async function sha256hex(s: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(s)));
  return [...d].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function keyFor(secret: string): Promise<CryptoKey> {
  const raw = await crypto.subtle.digest('SHA-256', enc.encode(`kakas-watch-session:${secret}`));
  return crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt']);
}

async function seal(secret: string, data: unknown): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await keyFor(secret), enc.encode(JSON.stringify(data))));
  return `${b64url(iv)}.${b64url(ct)}`;
}

async function unseal<T>(secret: string, sealed: string): Promise<T> {
  const [iv, ct] = sealed.split('.');
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: fromB64url(iv) }, await keyFor(secret), fromB64url(ct));
  return JSON.parse(new TextDecoder().decode(pt));
}

function userCode(): string {
  const n = crypto.getRandomValues(new Uint32Array(1))[0] % 100_000_000;
  const s = String(n).padStart(8, '0');
  return `${s.slice(0, 4)}-${s.slice(4)}`;
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' } });

async function readJson(req: Request): Promise<Row> {
  try {
    return (await req.json()) as Row;
  } catch {
    return {};
  }
}

// ---------- pairing ----------

export async function pairStart(env: WatchEnv, origin: string): Promise<Response> {
  const deviceCode = randomToken();
  const code = userCode();
  const devKey = await sha256hex(deviceCode);
  await env.OAUTH_KV.put(`wpair:${code.replace('-', '')}`, JSON.stringify({ dev: devKey }), { expirationTtl: PAIR_TTL });
  await env.OAUTH_KV.put(`wdev:${devKey}`, JSON.stringify({ status: 'pending' }), { expirationTtl: PAIR_TTL });
  return json({ device_code: deviceCode, user_code: code, url: `${new URL(origin).host}/w`, interval: 5, expires_in: PAIR_TTL });
}

export async function pairPoll(env: WatchEnv, req: Request): Promise<Response> {
  const { device_code } = await readJson(req);
  if (typeof device_code !== 'string' || !device_code) return json({ error: 'bad_request' }, 400);
  const key = `wdev:${await sha256hex(device_code)}`;
  const entry = await env.OAUTH_KV.get<Row>(key, 'json');
  if (!entry) return json({ error: 'expired' }, 404);
  if (entry.status !== 'linked') return json({ status: 'pending' }, 202);
  await env.OAUTH_KV.delete(key);
  return json({ token: entry.token, name: entry.name ?? null });
}

/** Called from the /w page once the user typed the watch's code and a valid connection code. */
export async function pairLink(env: WatchEnv, typedCode: string, refreshToken: string): Promise<'ok' | 'bad_pair_code' | 'bad_connection_code'> {
  const digits = typedCode.replace(/\D/g, '');
  if (digits.length !== 8) return 'bad_pair_code';
  const pair = await env.OAUTH_KV.get<Row>(`wpair:${digits}`, 'json');
  if (!pair) return 'bad_pair_code';
  let s;
  try {
    s = await refreshSession(cfg(env), refreshToken);
  } catch (e) {
    if (e instanceof SupabaseAuthError && e.status < 500) return 'bad_connection_code';
    throw e;
  }
  const token = randomToken();
  const session: WatchSession = { userId: s.user.id, accessToken: s.access_token, refreshToken: s.refresh_token, expiresAt: Date.now() + s.expires_in * 1000 };
  await env.OAUTH_KV.put(`wtok:${await sha256hex(token)}`, await seal(token, session));
  const me = await new Rest(cfg(env), s.access_token).select('users', { id: `eq.${s.user.id}`, select: 'full_name' }).catch(() => []);
  await env.OAUTH_KV.put(`wdev:${pair.dev}`, JSON.stringify({ status: 'linked', token, name: me[0]?.full_name ?? null }), { expirationTtl: PAIR_TTL });
  await env.OAUTH_KV.delete(`wpair:${digits}`);
  return 'ok';
}

// ---------- summary ----------

async function sessionFor(env: WatchEnv, token: string): Promise<WatchSession | null> {
  const key = `wtok:${await sha256hex(token)}`;
  const sealed = await env.OAUTH_KV.get(key);
  if (!sealed) return null;
  let session = await unseal<WatchSession>(token, sealed);
  if (session.expiresAt - Date.now() < 5 * 60_000) {
    try {
      const s = await refreshSession(cfg(env), session.refreshToken);
      session = { ...session, accessToken: s.access_token, refreshToken: s.refresh_token, expiresAt: Date.now() + s.expires_in * 1000 };
      await env.OAUTH_KV.put(key, await seal(token, session));
    } catch (e) {
      if (e instanceof SupabaseAuthError && e.status < 500) {
        await env.OAUTH_KV.delete(key); // the session ended on the site: the watch must pair again
        return null;
      }
      throw e;
    }
  }
  return session;
}

const ENTITIES: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };

/** Rich text from the site (messages are HTML: <div class="rt">…<br>…) as plain text. */
const plain = (s: string): string =>
  s
    .replace(/<(br|\/p|\/div|\/li|\/h\d)\b[^>]*>/gi, ' ')
    .replace(/<[^>]*>/g, '')
    .replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e: string) => {
      if (e[0] === '#') {
        const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
        return Number.isFinite(n) && n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : m;
      }
      return ENTITIES[e.toLowerCase()] ?? m;
    })
    // A link is useless on a watch, and wider than its screen.
    .replace(/\b(?:https?:\/\/|www\.)\S*?(?=[.,;:!?)"'\]]*(?:\s|$))/gi, '(קישור)')
    // Emoji: the watch's fonts have none, so they would show as empty boxes.
    .replace(/[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u{FE0E}\u{FE0F}\u{200D}\u{20E3}]/gu, '');

const oneLine = (v: unknown, max: number): string => {
  const s = plain(String(v ?? '')).replace(/\s+/g, ' ').trim();
  return s.length > max ? `${s.slice(0, max - 1).trimEnd()}…` : s;
};
const hhmm = (v: unknown) => (typeof v === 'string' ? v.slice(0, 5) : '');

/** The day's events as the site shows them: a personal schedule replaces the merged one. */
function eventsFor(date: string, company: Row[], team: Row[], array: Row[], personal: Row[]): Row[] {
  const on = (rows: Row[]) => rows.filter((r) => r.date === date).flatMap((r) => (Array.isArray(r.events) ? r.events : []));
  const own = personal.find((r) => r.date === date);
  const events = own && Array.isArray(own.events) ? own.events : [...on(company), ...on(team), ...on(array)];
  return events
    .filter((e: Row) => e && !e.hidden)
    .sort((a: Row, b: Row) => String(a.time_start ?? '').localeCompare(String(b.time_start ?? '')));
}

export async function buildSummary(rest: Rest, userId: string, lite: boolean): Promise<Row> {
  const ctx = new UserContext(rest, userId);
  const [r, me, companyId] = [await ctx.rest(), await ctx.me(), await ctx.companyId()];
  const today = todayInIsrael();
  const last = lite ? today : addDays(today, 1);
  // Only team_schedule has a `team` column; asking the others for it fails the whole summary.
  const range = { date: [`gte.${today}`, `lte.${last}`], select: 'date,events' };
  const arrays = await ctx.arrayIds().catch(() => [] as string[]);
  const inList = (ids: string[]) => `in.(${ids.map((i) => `"${i}"`).join(',')})`;

  const [company, team, personal, array, inquiries, pending, polls, forms, messages] = await Promise.all([
    r.select('daily_schedule', { ...range, company_id: `eq.${companyId}` }),
    me.team ? r.select('team_schedule', { ...range, company_id: `eq.${companyId}`, team: `eq.${me.team}` }) : [],
    r.select('personal_schedule', { ...range, company_id: `eq.${companyId}`, user_id: `eq.${userId}` }),
    arrays.length ? r.select('array_schedule', { ...range, array_id: inList(arrays) }) : [],
    r.select('inquiry', { company_id: `eq.${companyId}`, select: 'id,last_activity_at,last_activity_user_id', order: 'last_activity_at.desc', limit: '200' }),
    r.select('logistics_task_assignment', {
      select: 'status,logistics_task!inner(title,task_date,time_start,due_date)',
      company_id: `eq.${companyId}`,
      status: 'eq.pending',
      limit: '100',
    }),
    r.select('poll', { or: await ctx.sharedScope(), is_completed: 'eq.false', select: 'id,title,expires_at', order: 'created_at.desc', limit: '30' }),
    lite ? Promise.resolve([] as Row[]) : r.select('form', { company_id: `eq.${companyId}`, select: 'id,title,closes_at', order: 'created_at.desc', limit: '100' }),
    lite
      ? Promise.resolve([] as Row[])
      : r.select('message', {
          or: [await ctx.sharedScope(), `(expires_at.is.null,expires_at.gt."${new Date().toISOString()}")`],
          is_hidden: 'eq.false',
          select: 'title,content,created_at',
          order: 'created_at.desc',
          limit: '5',
        }),
  ]);

  const [reads, votes, answers] = await Promise.all([
    inquiries.length ? r.select('inquiry_read', { user_id: `eq.${userId}`, inquiry_id: inList(inquiries.map((i) => i.id)), select: 'inquiry_id,last_read_at' }) : [],
    polls.length ? r.select('poll_vote', { voter_id: `eq.${userId}`, poll_id: inList(polls.map((p) => p.id)), select: 'poll_id' }) : [],
    forms.length ? r.select('form_response', { user_id: `eq.${userId}`, form_id: inList(forms.map((f) => f.id)), select: 'form_id' }) : [],
  ]);
  const lastRead = new Map(reads.map((x) => [x.inquiry_id, x.last_read_at]));
  const unread = inquiries.filter((i) => {
    const read = lastRead.get(i.id);
    return i.last_activity_user_id !== userId && (!read || new Date(i.last_activity_at) > new Date(read));
  }).length;
  const voted = new Set(votes.map((v) => v.poll_id));
  const answered = new Set(answers.map((a) => a.form_id));
  const now = Date.now();
  const openForms = forms.filter((f) => !answered.has(f.id) && (!f.closes_at || new Date(f.closes_at).getTime() > now));

  const ev = (date: string) =>
    eventsFor(date, company, team, array, personal)
      .slice(0, lite ? 12 : 30)
      .map((e: Row) => [hhmm(e.time_start), hhmm(e.time_end), oneLine(e.title, 48), lite ? '' : oneLine(e.location, 32)]);
  const tasks = pending
    .map((a) => a.logistics_task as Row)
    .sort((a, b) => String(a.task_date ?? a.due_date ?? '9999').localeCompare(String(b.task_date ?? b.due_date ?? '9999')));

  const out: Row = {
    v: 1,
    day: today,
    upd: new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Jerusalem', hour: '2-digit', minute: '2-digit' }).format(new Date()),
    ev: ev(today),
    inq: unread,
    lt: tasks.length,
    pl: polls.filter((p) => !voted.has(p.id)).length,
    ltl: tasks.slice(0, lite ? 3 : 8).map((t) => [t.task_date ? t.task_date.slice(8, 10) + '.' + t.task_date.slice(5, 7) : '', hhmm(t.time_start), oneLine(t.title, 48)]),
  };
  if (!lite) {
    out.ev2 = ev(addDays(today, 1));
    out.fm = openForms.length;
    out.pll = polls.filter((p) => !voted.has(p.id)).slice(0, 5).map((p) => oneLine(p.title, 60));
    out.fml = openForms.slice(0, 5).map((f) => oneLine(f.title, 60));
    out.msg = messages.map((m) => [oneLine(m.title, 60), oneLine(m.content, 160)]);
  }
  return out;
}

export async function summary(env: WatchEnv, req: Request): Promise<Response> {
  const auth = req.headers.get('Authorization') ?? '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (!token) return json({ error: 'unpaired' }, 401);
  const session = await sessionFor(env, token);
  if (!session) return json({ error: 'unpaired' }, 401);
  try {
    const lite = new URL(req.url).searchParams.get('lite') === '1';
    return json(await buildSummary(new Rest(cfg(env), session.accessToken), session.userId, lite));
  } catch (e) {
    if (e instanceof RestError) {
      console.error('watch summary:', e.status, e.message);
      return json({ error: 'upstream', status: e.status, message: e.message }, 502);
    }
    throw e;
  }
}

export async function unpair(env: WatchEnv, req: Request): Promise<Response> {
  const auth = req.headers.get('Authorization') ?? '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  if (token) await env.OAUTH_KV.delete(`wtok:${await sha256hex(token)}`);
  return json({ ok: true });
}
