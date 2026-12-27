// The Garmin watch app's backend: pairing a watch, and a small summary it can show.
//
// Pairing works like signing in to a TV: the watch asks for a code (POST /watch/pair/start)
// and sends its link (/w?pair=…) to the phone. There, a browser that has signed in (see
// account.ts) connects it with one tap. The watch, polling /watch/pair/poll, then gets its
// own long random token, which maps to the person's account: the watch uses the one session
// the server keeps for them. The mapping is encrypted with a key derived from the token.
import { account, randomToken, sha256hex, type AccountEnv } from './account';
import { Rest, RestError, type SupabaseConfig } from './supabase';
import { RollCall, mayCount, parseChanges } from './rollcall';
import { UserContext, addDays, todayInIsrael } from './tools';

type Row = Record<string, any>;

/** What a watch token maps to. Watches paired before accounts kept their own session. */
interface WatchLink {
  userId: string;
  accessToken?: string;
  refreshToken?: string;
  expiresAt?: number; // ms
}

export type WatchEnv = AccountEnv;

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
  return json({
    device_code: deviceCode,
    user_code: code,
    url: `${new URL(origin).host}/w`, // to type on the phone, if the link does not arrive
    link: `${origin}/w?pair=${code}`, // the watch sends this to the phone
    interval: 5,
    expires_in: PAIR_TTL,
  });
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

/** Called from the /w page, in a browser signed in as `userId`, with the code the watch shows. */
export async function pairLink(env: WatchEnv, typedCode: string, userId: string, name: string | null): Promise<'ok' | 'bad_pair_code'> {
  const digits = typedCode.replace(/\D/g, '');
  if (digits.length !== 8) return 'bad_pair_code';
  const pair = await env.OAUTH_KV.get<Row>(`wpair:${digits}`, 'json');
  if (!pair) return 'bad_pair_code';
  const token = randomToken();
  await env.OAUTH_KV.put(`wtok:${await sha256hex(token)}`, await seal(token, { userId } satisfies WatchLink));
  await env.OAUTH_KV.put(`wdev:${pair.dev}`, JSON.stringify({ status: 'linked', token, name }), { expirationTtl: PAIR_TTL });
  await env.OAUTH_KV.delete(`wpair:${digits}`);
  return 'ok';
}

// ---------- summary ----------

/** The access token a watch's requests use, or null when it must pair again. */
async function sessionFor(env: WatchEnv, token: string): Promise<{ access: string; userId: string } | null> {
  const key = `wtok:${await sha256hex(token)}`;
  const sealed = await env.OAUTH_KV.get(key);
  if (!sealed) return null;
  const link = await unseal<WatchLink>(token, sealed);
  const acct = account(env, link.userId);
  if (link.refreshToken && link.accessToken) {
    // Paired before accounts: its session moves to the account (unless it has one already).
    await acct.adopt({ userId: link.userId, access: link.accessToken, refresh: link.refreshToken, exp: link.expiresAt ?? 0 }, true);
    await env.OAUTH_KV.put(key, await seal(token, { userId: link.userId } satisfies WatchLink));
  }
  const t = await acct.token();
  if (!t) await env.OAUTH_KV.delete(key); // signed out on the site, or disconnected: pair again
  return t;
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
const minutesOf = (v: string) => (/^\d\d:\d\d$/.test(v) ? Number(v.slice(0, 2)) * 60 + Number(v.slice(3, 5)) : -1);

/**
 * An event's kind, one letter from the site's category, for the watch's colours and for "skip breaks
 * and meals": a(cademy), t(eam), c(ompany), b(reak), m(eals and prayers), l (ל"ע), r(outine), or
 * '' (general). The site's own `color` is the same default for most events, so it tells less.
 */
export function kind(category: unknown): string {
  const c = String(category ?? '');
  if (c.includes('הפסק')) return 'b';
  if (c.includes('ארוחות') || c.includes('תפילות')) return 'm';
  if (c.includes('אקדמיה')) return 'a';
  if (c.includes('צוותי')) return 't';
  if (c.includes('פלוגתי')) return 'c';
  if (c.includes('ל"ע') || c.includes('ל.ע')) return 'l';
  if (c.includes('שגרה')) return 'r';
  return '';
}

/** Over at its end, or an hour after its start if it has no end (the watch's Store.isOver). */
function isOver(e: Row, nowMin: number): boolean {
  const start = minutesOf(hhmm(e.time_start));
  const end = minutesOf(hhmm(e.time_end));
  if (start >= 0 && end >= 0 && end < start) return false; // ends at midnight or after it: on until the day ends
  if (end < 0 || end === start) return start >= 0 && start + 60 <= nowMin;
  return end <= nowMin;
}

/** The day's events as the site shows them: a personal schedule replaces the merged one. */
function eventsFor(date: string, company: Row[], team: Row[], array: Row[], personal: Row[]): Row[] {
  const on = (rows: Row[]) => rows.filter((r) => r.date === date).flatMap((r) => (Array.isArray(r.events) ? r.events : []));
  const own = personal.find((r) => r.date === date);
  const events = own && Array.isArray(own.events) ? own.events : [...on(company), ...on(team), ...on(array)];
  // Exact repeats (same start, end and title) are dropped: the site's data has had them.
  const seen = new Set<string>();
  return events
    .filter((e: Row) => e && !e.hidden)
    .filter((e: Row) => {
      const key = `${hhmm(e.time_start)}|${hhmm(e.time_end)}|${oneLine(e.title, 48)}`;
      return !seen.has(key) && !!seen.add(key);
    })
    .sort((a: Row, b: Row) => String(a.time_start ?? '').localeCompare(String(b.time_start ?? '')));
}

export async function buildSummary(rest: Rest, userId: string, lite: boolean, next = false): Promise<Row> {
  const ctx = new UserContext(rest, userId);
  const [r, me, companyId] = [await ctx.rest(), await ctx.me(), await ctx.companyId()];
  const today = todayInIsrael();
  const last = lite ? today : addDays(today, 1);
  // Only team_schedule has a `team` column; asking the others for it fails the whole summary.
  const range = { date: [`gte.${today}`, `lte.${last}`], select: 'date,events' };
  const arrays = await ctx.arrayIds().catch(() => [] as string[]);
  const inList = (ids: string[]) => `in.(${ids.map((i) => `"${i}"`).join(',')})`;

  // Task deadlines (from the past week on, with my own status) and active feedback forms. Newer
  // than the rest of the summary: if either fails, it is logged and left out, not fatal.
  const warn = (what: string) => (e: unknown) => {
    console.warn(`watch summary: ${what} left out:`, e instanceof RestError ? `${e.status} ${e.message}` : e);
    return null;
  };
  const deadlinesP = r
    .select('task_deadline', {
      company_id: `eq.${companyId}`,
      due_date: `gte.${addDays(today, -7)}`,
      select: 'id,title,due_date,team,task_status(status)',
      'task_status.user_id': `eq.${userId}`,
      order: 'due_date.asc',
      limit: '50',
    })
    .catch(warn('task_deadline'));
  const mashovsP = lite
    ? Promise.resolve(null)
    : r.select('mashov', { company_id: `eq.${companyId}`, is_active: 'eq.true', select: 'id,title', order: 'created_at.desc', limit: '20' }).catch(warn('mashov'));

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

  const [deadlines, mashovs] = await Promise.all([deadlinesP, mashovsP]);
  const isDone = (d: Row) => Array.isArray(d.task_status) && d.task_status.some((s: Row) => s?.status === 'done');
  const openDeadlines =
    deadlines === null ? null : deadlines.filter((d) => (!d.team || !me.team || d.team === me.team) && !isDone(d));

  const [reads, votes, answers, progress] = await Promise.all([
    inquiries.length ? r.select('inquiry_read', { user_id: `eq.${userId}`, inquiry_id: inList(inquiries.map((i) => i.id)), select: 'inquiry_id,last_read_at' }) : [],
    polls.length ? r.select('poll_vote', { voter_id: `eq.${userId}`, poll_id: inList(polls.map((p) => p.id)), select: 'poll_id' }) : [],
    forms.length ? r.select('form_response', { user_id: `eq.${userId}`, form_id: inList(forms.map((f) => f.id)), select: 'form_id' }) : [],
    mashovs?.length ? r.rpc('my_mashov_progress', { p_mashov_ids: mashovs.map((m) => m.id) }).catch(warn('my_mashov_progress')) : mashovs && [],
  ]);
  const finished = new Set((progress ?? []).filter((p) => p.complete).map((p) => p.mashov_id));
  const openMashov = mashovs === null || progress === null ? null : mashovs.filter((m) => !finished.has(m.id));
  const lastRead = new Map(reads.map((x) => [x.inquiry_id, x.last_read_at]));
  const unread = inquiries.filter((i) => {
    const read = lastRead.get(i.id);
    return i.last_activity_user_id !== userId && (!read || new Date(i.last_activity_at) > new Date(read));
  }).length;
  const voted = new Set(votes.map((v) => v.poll_id));
  const answered = new Set(answers.map((a) => a.form_id));
  const now = Date.now();
  const openForms = forms.filter((f) => !answered.has(f.id) && (!f.closes_at || new Date(f.closes_at).getTime() > now));

  // With `next`, the lite (background) list is the next 12 events, not the day's first 12: the
  // watch's alerts and its glance need what is still to come. Only a watch that keeps the past
  // ones itself asks for it: up to 1.0.1 the lite list replaces the watch's whole day.
  const upd = new Intl.DateTimeFormat('en-GB', { timeZone: 'Asia/Jerusalem', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date());
  const nowMin = minutesOf(upd);
  const ev = (date: string) =>
    eventsFor(date, company, team, array, personal)
      .filter((e: Row) => !(lite && next) || !isOver(e, nowMin))
      .slice(0, lite ? 12 : 30)
      .map((e: Row) => [hhmm(e.time_start), hhmm(e.time_end), oneLine(e.title, 48), lite ? '' : oneLine(e.location, 32), kind(e.category)]);
  const tasks = pending
    .map((a) => a.logistics_task as Row)
    .sort((a, b) => String(a.task_date ?? a.due_date ?? '9999').localeCompare(String(b.task_date ?? b.due_date ?? '9999')));

  const out: Row = {
    v: 1,
    day: today,
    upd,
    ev: ev(today),
    inq: unread,
    lt: tasks.length,
    pl: polls.filter((p) => !voted.has(p.id)).length,
    ltl: tasks.slice(0, lite ? 3 : 8).map((t) => [t.task_date ? t.task_date.slice(8, 10) + '.' + t.task_date.slice(5, 7) : '', hhmm(t.time_start), oneLine(t.title, 48)]),
  };
  // Task deadlines not marked done: a count and [DD.MM, title] to show.
  if (openDeadlines) {
    out.dt = openDeadlines.length;
    out.dtl = openDeadlines.slice(0, lite ? 3 : 8).map((d) => [String(d.due_date).slice(8, 10) + '.' + String(d.due_date).slice(5, 7), oneLine(d.title, 48)]);
  }
  if (!lite) {
    if (mayCount(me)) out.rc = 1; // the watch offers the team's roll call
    out.ev2 = ev(addDays(today, 1));
    out.fm = openForms.length;
    out.pll = polls.filter((p) => !voted.has(p.id)).slice(0, 5).map((p) => oneLine(p.title, 60));
    out.fml = openForms.slice(0, 5).map((f) => oneLine(f.title, 60));
    out.msg = messages.map((m) => [oneLine(m.title, 60), oneLine(m.content, 160)]);
    if (openMashov) {
      out.mb = openMashov.length;
      out.mbl = openMashov.slice(0, 5).map((m) => oneLine(m.title, 60));
    }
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
    const q = new URL(req.url).searchParams;
    const lite = q.get('lite') === '1';
    return json(await buildSummary(new Rest(cfg(env), session.access), session.userId, lite, q.get('next') === '1'));
  } catch (e) {
    if (e instanceof RestError) {
      console.error('watch summary:', e.status, e.message);
      return json({ error: 'upstream', status: e.status, message: e.message }, 502);
    }
    throw e;
  }
}

/** The team's roll call: applies what was counted on the watch, if anything, and returns the list. */
export async function rollCall(env: WatchEnv, req: Request): Promise<Response> {
  const auth = req.headers.get('Authorization') ?? '';
  const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
  const session = token ? await sessionFor(env, token) : null;
  if (!session) return json({ error: 'unpaired' }, 401);
  const changes = parseChanges(await req.json().catch(() => null));
  try {
    const ctx = new UserContext(new Rest(cfg(env), session.access), session.userId);
    const me = await ctx.me();
    if (!mayCount(me)) return json({ no: 1 });
    return json(await new RollCall(await ctx.rest(), await ctx.companyId(), me).run(changes));
  } catch (e) {
    if (e instanceof RestError) {
      // The site refused the change. Sending it again would not help, so the watch drops it.
      if (e.status === 403) return json({ no: 1 });
      console.error('watch roll call:', e.status, e.message);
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
