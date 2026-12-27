// The team's roll call (the site's /rollcall page, ממ"יה), for the watch: who is here, and why the
// others are not. The one thing this server writes on the site: only when the user counts on
// their watch, only in the site's roll call tables, and only for their own team.
//
// The watch counts without waiting for the phone and sends what changed when it can, so a request
// may hold a count from hours ago, or one it already sent (its answer got lost). Applying a
// request twice changes nothing, and marks older than a newer count on the site are dropped.
import { inList, RestError, type Rest } from './supabase';

type Row = Record<string, any>;

const DEFAULT_CLEAR = 15; // minutes from the end of a count until the site clears it
const OLD = 12 * 3600; // seconds: marks older than this are another day's
const GRACE = 60; // seconds of difference between the clocks

/** The site's rule for who may count (course staff only look), and a team of their own to count. */
export function mayCount(me: Row): boolean {
  return (
    !!me.team &&
    (me.role === 'admin' ||
      ['ktzin_kaksia', 'segel_rohav'].includes(me.permissions_role) ||
      ['kaah', 'platoon_commander', 'samam', 'samap', 'samsap'].includes(me.position))
  );
}

/** What the watch sends. Times are seconds since 1970 by the watch's clock; `now` is its time. */
export interface Changes {
  now: number;
  marks: Map<string, { here: boolean; at: number }>;
  reasons: Map<string, { text: string; at: number }>;
  cleared: number; // a new count was started then, before the marks; or 0
  finished: { from: number; at: number; here: number; of: number }[];
  ended: boolean; // the last of `finished` is the count on the watch's screen
}

const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? Math.floor(v) : 0);
const entries = (v: unknown): [string, unknown[]][] =>
  v && typeof v === 'object' && !Array.isArray(v)
    ? Object.entries(v).slice(0, 200).filter((e): e is [string, unknown[]] => Array.isArray(e[1]))
    : [];

/** {now, m: {id: [1|0, at]}, r: {id: [reason, at]}, c: at, f: [[from, at, here, of]], e: 1|0}. */
export function parseChanges(body: unknown): Changes {
  const b = (body && typeof body === 'object' ? body : {}) as Row;
  return {
    now: num(b.now),
    marks: new Map(entries(b.m).map(([id, v]) => [id, { here: v[0] === 1 || v[0] === true, at: num(v[1]) }])),
    reasons: new Map(entries(b.r).map(([id, v]) => [id, { text: String(v[0] ?? '').trim().slice(0, 60), at: num(v[1]) }])),
    cleared: num(b.c),
    finished: (Array.isArray(b.f) ? b.f : [])
      .slice(0, 5)
      .filter(Array.isArray)
      .map((f: unknown[]) => ({ from: num(f[0]), at: num(f[1]), here: num(f[2]), of: num(f[3]) })),
    ended: b.e === 1 || b.e === true,
  };
}

const seconds = (v: unknown) => (typeof v === 'string' ? Math.floor(Date.parse(v) / 1000) || 0 : 0);
const iso = (s: number) => new Date(s * 1000).toISOString();

export class RollCall {
  constructor(
    private r: Rest, // with the user's company
    private companyId: string,
    private me: Row
  ) {}

  private get scope() {
    return { company_id: `eq.${this.companyId}`, team: `eq.${this.me.team}` };
  }

  private async members(): Promise<Row[]> {
    return this.r.select('roll_call_member', { ...this.scope, select: '*', order: 'sort_order.asc', limit: '100' });
  }

  private async setting(): Promise<Row | null> {
    return (await this.r.select('roll_call_setting', { ...this.scope, select: '*', limit: '1' }))[0] ?? null;
  }

  /** When the site's current count ended, and whether its time to be cleared has come. */
  private static ended(setting: Row | null, now: number) {
    const at = seconds(setting?.count_finished_at);
    const until = at ? at + (setting?.auto_clear_minutes ?? DEFAULT_CLEAR) * 60 : 0;
    return { at, until, expired: !!at && until <= now };
  }

  async run(c: Changes): Promise<Row> {
    const changed = c.marks.size || c.reasons.size || c.cleared || c.finished.length;
    // Brings the site's list up to date with who is in the team, as opening its page does. The
    // list is good enough without it.
    if (!changed) await this.r.syncRollCall(this.companyId).catch((e) => console.warn('roll call: sync:', e instanceof RestError ? e.message : e));
    let [members, setting] = await Promise.all([this.members(), this.setting()]);
    if (changed) {
      await this.apply(c, members, setting);
      [members, setting] = await Promise.all([this.members(), this.setting()]);
    }
    return this.view(members, setting);
  }

  private async apply(c: Changes, members: Row[], setting: Row | null): Promise<void> {
    const now = Math.floor(Date.now() / 1000);
    const skew = c.now ? now - c.now : 0; // the watch's clock may be off
    const time = (at: number) => Math.min(at + skew, now);
    const logged = seconds(
      (await this.r.select('roll_call_count_log', { ...this.scope, select: 'finished_at', order: 'finished_at.desc', limit: '1' }))[0]?.finished_at
    );
    // A count that began or ended on the site after a mark was made on the watch is newer.
    const newer = Math.max(seconds(setting?.count_started_at), seconds(setting?.count_finished_at), logged) - GRACE;
    const fresh = (at: number) => at > 0 && time(at) >= newer && now - time(at) <= OLD;

    // Reasons outlive a count on the site, so they are only checked for age.
    const byReason = new Map<string, string[]>();
    for (const m of members) {
      const w = c.reasons.get(m.id);
      if (w && now - time(w.at) <= OLD && w.text !== (m.absence_reason ?? '')) byReason.set(w.text, [...(byReason.get(w.text) ?? []), m.id]);
    }
    for (const [text, ids] of byReason) await this.update('roll_call_member', ids, { absence_reason: text });

    const marks = new Map([...c.marks].filter(([, m]) => fresh(m.at)));
    const cleared = fresh(c.cleared);
    const site = RollCall.ended(setting, now);
    const last = c.finished.at(-1);
    const logs = await this.newLogs(c.finished.map((f) => ({ ...f, from: f.from ? time(f.from) : 0, at: time(f.at) })));
    const finish = c.ended && !!last && fresh(last.at) && logs.some((l) => l.at === time(last.at));

    if (marks.size || cleared || finish) {
      // The site clears an ended count when someone opens the page. If nobody has, clear it first.
      const reset = cleared || site.expired;
      const here = (m: Row) => marks.get(m.id)?.here ?? (!reset && !!m.is_present);
      const on = members.filter((m) => here(m) && !m.is_present);
      const off = members.filter((m) => !here(m) && m.is_present);
      if (on.length) await this.update('roll_call_member', on.map((m) => m.id), { is_present: true });
      if (off.length) await this.update('roll_call_member', off.map((m) => m.id), { is_present: false });

      let started = reset ? 0 : seconds(setting?.count_started_at);
      const values: Row = {};
      if (reset && (setting?.count_finished_at || setting?.count_started_at)) Object.assign(values, { count_finished_at: null, count_started_at: null });
      if (!started && members.some(here) && (reset || !site.at)) {
        const at = [...marks.values()].filter((m) => m.here).map((m) => time(m.at));
        if (at.length) values.count_started_at = iso((started = Math.min(...at)));
      }
      // The time until it is cleared runs from when the count reached the site. From when it
      // ended on the watch, a count made away from the phone would be gone as it arrives.
      if (finish) Object.assign(values, { count_finished_at: iso(now - time(last!.at) > GRACE ? now : time(last!.at)), count_started_at: null });
      if (Object.keys(values).length) {
        if (setting) await this.update('roll_call_setting', [setting.id], values);
        else await this.r.insert('roll_call_setting', [{ company_id: this.companyId, team: this.me.team, auto_clear_minutes: DEFAULT_CLEAR, ...values }]);
      }
      // For the site's statistics. As on the site, a failure here does not fail the count.
      if (on.length) {
        const rows = on.map((m) => {
          const at = time(marks.get(m.id)!.at);
          return {
            company_id: this.companyId,
            team: this.me.team,
            member_id: m.id,
            user_id: m.user_id ?? null,
            member_name: m.full_name || '—',
            marked_at: iso(at),
            count_started_at: started ? iso(started) : null,
            seconds_from_start: started ? Math.max(0, at - started) : null,
          };
        });
        await this.r.insert('roll_call_mark_log', rows).catch((e) => console.warn('roll call: mark log:', e instanceof RestError ? e.message : e));
      }
    }
    if (logs.length) {
      await this.r.insert(
        'roll_call_count_log',
        logs.map((f) => ({
          company_id: this.companyId,
          team: this.me.team,
          finished_at: iso(f.at),
          started_at: f.from ? iso(f.from) : null,
          duration_seconds: f.from ? Math.max(0, f.at - f.from) : null,
          present_count: f.here,
          total_count: f.of,
        }))
      );
    }
  }

  /** The finished counts the site does not have yet: the same one may be sent twice. */
  private async newLogs<T extends { at: number }>(finished: T[]): Promise<T[]> {
    if (!finished.length) return [];
    const first = Math.min(...finished.map((f) => f.at)) - GRACE;
    const have = (await this.r.select('roll_call_count_log', { ...this.scope, finished_at: `gte.${iso(first)}`, select: 'finished_at', limit: '100' })).map((l) =>
      seconds(l.finished_at)
    );
    return finished.filter((f) => f.at > 0 && !have.some((h) => Math.abs(h - f.at) < 10));
  }

  /** Row Level Security answers a refused update with no rows, not with an error. */
  private async update(table: string, ids: string[], values: Row): Promise<void> {
    const rows = await this.r.update(table, { ...this.scope, id: inList(ids) }, values);
    if (rows.length < ids.length) throw new RestError(`${table}: ${rows.length} of ${ids.length} rows updated`, 403);
  }

  /**
   * {m: [[id, name, here, reason, commander]], s: started, f: ended, x: seconds until it is cleared,
   * a: minutes from the end of a count until then, n: now}.
   */
  private async view(members: Row[], setting: Row | null): Promise<Row> {
    const now = Math.floor(Date.now() / 1000);
    const end = RollCall.ended(setting, now);
    const roster = members.length ? await this.r.roster(this.companyId).catch(() => [] as Row[]) : [];
    const users = new Map(roster.map((u) => [u.id, u]));
    if (!users.has(this.me.id)) users.set(this.me.id, this.me);
    const clean = (v: unknown, max: number) => String(v ?? '').replace(/\s+/g, ' ').trim().slice(0, max);
    return {
      m: members
        .map((m) => {
          const u = m.user_id ? users.get(m.user_id) : null;
          const commander = u?.position === 'platoon_commander' && u?.team === this.me.team;
          return [m.id, clean(u?.display_name || m.full_name, 32), m.is_present && !end.expired ? 1 : 0, clean(m.absence_reason, 32), commander ? 1 : 0];
        })
        .sort((a, b) => String(a[1]).localeCompare(String(b[1]), 'he')),
      s: end.at ? 0 : seconds(setting?.count_started_at),
      f: end.expired ? 0 : end.at,
      x: end.at && !end.expired ? end.until - now : 0,
      a: setting?.auto_clear_minutes ?? DEFAULT_CLEAR,
      n: now,
    };
  }
}
