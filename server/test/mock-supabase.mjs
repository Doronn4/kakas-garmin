// A stand-in for the Kakas Supabase project, for local tests only: fake sign-in and a few
// fixture rows. It logs every REST query so the tests can check what the Worker asked for.
import http from 'node:http';
import crypto from 'node:crypto';

const ME = '11111111-1111-1111-1111-111111111111';
const CO = 'c0000000-0000-0000-0000-000000000001';
const CO2 = 'c0000000-0000-0000-0000-000000000002';
const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Jerusalem' }).format(new Date());
const codes = new Map();
let refreshCount = 0;
let expiresIn = 3600; // POST /__config?expires_in=60 makes every use refresh first
let failNext = 0; // POST /__config?fail=429 answers the next refresh with that status
const used = new Set(); // refresh tokens are single use, as on the real site
const revoked = new Set(); // access tokens signed out
export const log = [];

const tables = {
  users: [{ id: ME, company_id: CO, team: 'צוות 3', role: 'user', position: 'חניך', full_name: 'Test User' }],
  company: [{ id: CO, name: 'פלוגה א', course_id: 'k1' }, { id: CO2, name: 'פלוגה ב', course_id: 'k1' }],
  daily_schedule: [{ id: 'd1', company_id: CO, date: today, events: [{ time_start: '08:00', time_end: '08:30', title: 'מסדר בוקר', category: 'שגרה' }, { time_start: '13:00', time_end: '14:00', title: 'ארוחת צהריים', hidden: true }, { time_start: '16:00', time_end: '18:00', title: 'שיעור טקטיקה (כיתה 3)', location: 'בניין 12' }] }],
  team_schedule: [{ id: 't1', company_id: CO, team: 'צוות 3', date: today, events: [{ time_start: '10:00', time_end: '12:00', title: 'שיעור ניווט', category: 'לוזים צוותיים' }] }],
  personal_schedule: [],
  course_array_member: [{ user_id: ME, array_id: 'a1' }],
  array_schedule: [{ id: 'as1', array_id: 'a1', date: today, events: [{ time_start: '14:00', time_end: '15:00', title: 'הרצאת מערך', category: 'ארוחות ותפילות' }] }],
  logistics_task: [{ id: 'lt1', title: 'החזרת ציוד', task_date: today, time_start: '09:00' }],
  logistics_task_assignment: [{ id: 'la1', task_id: 'lt1', company_id: CO, status: 'pending', logistics_task: { id: 'lt1', title: 'החזרת ציוד', task_date: today, time_start: '09:00:00' } }],
  inquiry: [
    { id: 'i1', company_id: CO, subject: 'בקשת יציאה', status: 'open', submitter_id: ME, last_activity_at: '2026-12-16T10:00:00Z', last_activity_user_id: 'x' },
    { id: 'i2', company_id: CO, subject: 'תקלה בחדר', status: 'closed', submitter_id: 'x', last_activity_at: '2026-12-10T10:00:00Z', last_activity_user_id: 'x' },
  ],
  inquiry_read: [{ inquiry_id: 'i2', last_read_at: '2026-12-11T00:00:00Z' }],
  inquiry_message: [{ id: 'm1', inquiry_id: 'i1', body: 'אושר', created_at: '2026-12-16T10:00:00Z' }],
  form: [
    { id: 'f1', company_id: CO, title: 'סקר שביעות רצון', closes_at: null, fields: [{ label: 'איך היה?' }] },
    { id: 'f2', company_id: CO, title: 'טופס ישן', closes_at: '2020-01-01T00:00:00Z', fields: [] },
  ],
  form_response: [],
  poll: [{ id: 'p1', company_id: CO, title: 'איפה ארוחת סיום?', is_completed: false }, { id: 'p2', company_id: CO, title: 'צבע חולצת מחזור', is_completed: false }],
  poll_vote: [{ id: 'v1', poll_id: 'p1', voter_id: ME, option: 1 }],
  link: [{ id: 'l1', company_id: CO, title: 'טופס גימלים', url: 'https://example.org/gimel', category_id: 'c1' }],
  link_category: [{ id: 'c1', company_id: CO, name: 'מנהלה' }],
  roll_call_member: [
    { id: 'rc1', company_id: CO, team: 'צוות 3', user_id: 'cmd', full_name: 'מפקד לדוגמה', is_present: false, absence_reason: null, sort_order: 0 },
    { id: 'rc2', company_id: CO, team: 'צוות 3', user_id: null, full_name: 'אלף בדיקה', is_present: false, absence_reason: '', sort_order: 1 },
    { id: 'rc3', company_id: CO, team: 'צוות 3', user_id: null, full_name: 'בית בדיקה', is_present: false, absence_reason: 'בתים', sort_order: 2 },
    { id: 'rc9', company_id: CO, team: 'צוות 4', user_id: null, full_name: 'צוות אחר', is_present: false, absence_reason: '', sort_order: 0 },
  ],
  roll_call_setting: [],
  roll_call_count_log: [],
  roll_call_mark_log: [],
  message: [{ id: 'msg1', company_id: CO, title: 'תזכורת', content: 'מחר מדים א\nבשעה 07:30 במגרש', is_hidden: false, expires_at: null, image: 'r2://abc.jpg' }],
};

function json(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
}

// Many users (test/many-users.mjs): a session whose refresh token starts "rt-u7-" belongs to
// user 7, "User 7", and so do the tokens it is refreshed into. Other tokens are Test User.
const userOf = (t) => /^(?:rt|at)-u(\d+)-/.exec(t ?? '')?.[1] ?? null;
const idOf = (u) => `22222222-2222-2222-2222-${u.padStart(12, '0')}`;

function session(u = null) {
  const tag = u ? `u${u}-` : '';
  return {
    access_token: `at-${tag}${crypto.randomUUID()}`,
    refresh_token: `rt-${tag}${++refreshCount}`,
    expires_in: expiresIn,
    user: { id: u ? idOf(u) : ME, email: u ? `u${u}@example.org` : 'test@example.org' },
  };
}

// What a numbered user sees: their own row, and a message with their name in it, so a test can
// tell whose data a summary holds.
function rowsFor(table, u) {
  if (u && table === 'users') return [{ ...tables.users[0], id: idOf(u), full_name: `User ${u}` }];
  if (u && table === 'message') return tables.message.map((m) => ({ ...m, title: `${m.title} ל-User ${u}` }));
  return tables[table] ?? [];
}

// The roll call tables can be written to (rollcall.ts), so their filters work like the real ones.
const ROLL = /^roll_call_/;
const matches = (row, params) =>
  [...params].every(([k, v]) => {
    if (['select', 'order', 'limit'].includes(k)) return true;
    if (v.startsWith('eq.')) return String(row[k]) === v.slice(3);
    if (v.startsWith('gte.')) return Date.parse(row[k]) >= Date.parse(v.slice(4));
    const list = /^in\.\((.*)\)$/.exec(v);
    return !!list && list[1].split(',').map((s) => s.replace(/^"|"$/g, '')).includes(String(row[k]));
  });
let refuseWrites = false; // POST /__config?rls=1: Row Level Security hides the rows from updates

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  let body = '';
  for await (const c of req) body += c;
  if (url.pathname === '/auth/v1/authorize') {
    const code = crypto.randomUUID();
    codes.set(code, url.searchParams.get('code_challenge'));
    const back = new URL(url.searchParams.get('redirect_to'));
    back.searchParams.set('code', code);
    res.writeHead(302, { Location: back.toString() });
    return res.end();
  }
  if (url.pathname === '/auth/v1/token') {
    const b = JSON.parse(body || '{}');
    if (url.searchParams.get('grant_type') === 'pkce') {
      const challenge = codes.get(b.auth_code);
      const actual = crypto.createHash('sha256').update(b.code_verifier).digest('base64url');
      if (!challenge || challenge !== actual) return json(res, 400, { error_code: 'bad_code_verifier', msg: 'bad verifier' });
      codes.delete(b.auth_code);
      return json(res, 200, session());
    }
    if (url.searchParams.get('grant_type') === 'refresh_token') {
      if (!/^rt-/.test(b.refresh_token)) return json(res, 400, { error_code: 'refresh_token_not_found', msg: 'Invalid Refresh Token' });
      if (failNext) {
        const status = failNext;
        failNext = 0;
        return json(res, status, { error_code: 'over_request_rate_limit', msg: 'Request rate limit reached' });
      }
      if (used.has(b.refresh_token)) return json(res, 400, { error_code: 'refresh_token_already_used', msg: 'Invalid Refresh Token: Already Used' });
      used.add(b.refresh_token);
      return json(res, 200, session(userOf(b.refresh_token)));
    }
  }
  if (url.pathname === '/__log') return json(res, 200, log);
  if (url.pathname === '/__config') {
    if (url.searchParams.has('expires_in')) expiresIn = Number(url.searchParams.get('expires_in'));
    failNext = Number(url.searchParams.get('fail') ?? 0);
    refuseWrites = url.searchParams.get('rls') === '1';
    if (url.searchParams.has('position')) tables.users[0].position = url.searchParams.get('position');
    if (url.searchParams.has('set')) tables[url.searchParams.get('set')] = JSON.parse(body); // a table's rows
    return json(res, 200, url.searchParams.has('table') ? tables[url.searchParams.get('table')] : { expiresIn });
  }
  if (url.pathname === '/auth/v1/logout') {
    revoked.add((req.headers.authorization ?? '').slice(7));
    res.writeHead(204);
    return res.end();
  }
  if (url.pathname === '/functions/v1/getRoster') {
    return json(res, 200, { users: [{ id: 'cmd', display_name: 'מפקד הצוות', full_name: 'מפקד לדוגמה', team: 'צוות 3', position: 'platoon_commander' }] });
  }
  if (url.pathname === '/rest/v1/rpc/sync_roll_call_members') {
    log.push({ table: 'rpc/sync_roll_call_members', query: '', company: req.headers['x-acting-company'] || null, auth: !!req.headers.authorization });
    res.writeHead(204);
    return res.end();
  }
  const m = url.pathname.match(/^\/rest\/v1\/(\w+)$/);
  if (m && req.method !== 'GET') {
    log.push({ table: m[1], method: req.method, query: url.search, body, company: req.headers['x-acting-company'] || null, auth: !!req.headers.authorization });
    if (!ROLL.test(m[1])) return json(res, 403, { message: 'the tests expect no write here' });
    if (req.method === 'POST') {
      const rows = JSON.parse(body).map((r) => ({ id: crypto.randomUUID(), ...r }));
      tables[m[1]].push(...rows);
      return json(res, 201, rows);
    }
    const rows = refuseWrites ? [] : tables[m[1]].filter((r) => matches(r, url.searchParams));
    for (const r of rows) Object.assign(r, JSON.parse(body));
    return json(res, 200, rows);
  }
  if (m && ROLL.test(m[1])) {
    const key = url.searchParams.get('order')?.split('.');
    const rows = tables[m[1]].filter((r) => matches(r, url.searchParams));
    if (key) rows.sort((a, b) => (a[key[0]] < b[key[0]] ? -1 : 1) * (key[1] === 'desc' ? -1 : 1));
    return json(res, 200, rows.slice(0, Number(url.searchParams.get('limit') ?? 1000)));
  }
  if (m) {
    log.push({ table: m[1], query: url.search, company: req.headers['x-acting-company'] || null, auth: !!req.headers.authorization });
    const at = (req.headers.authorization ?? '').slice(7);
    if (!at.startsWith('at-') || revoked.has(at)) return json(res, 401, { message: 'JWT expired' });
    return json(res, 200, rowsFor(m[1], userOf(at)));
  }
  json(res, 404, { message: 'not found' });
});
server.listen(54321, () => console.log('mock supabase on :54321'));
