// The MCP tools. All of them only read, as the signed-in user, and the database's own
// policies decide what that user may see. Queries mirror the ones the site itself makes.
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { z } from 'zod';
import { Rest, RestError, inList } from './supabase';

type Row = Record<string, any>;

const TZ = 'Asia/Jerusalem';
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

export function todayInIsrael(now = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(now);
}

export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

/** Drop what only clutters an answer: empty values, internal keys, private media links. */
export function clean(value: any): any {
  if (Array.isArray(value)) return value.map(clean).filter((v) => v !== undefined);
  if (value && typeof value === 'object') {
    const out: Row = {};
    for (const [k, v] of Object.entries(value)) {
      if (k.startsWith('_') || /token|secret|password|endpoint|p256dh|vapid/i.test(k)) continue;
      const c = clean(v);
      if (c === undefined || c === null || c === '' || (Array.isArray(c) && c.length === 0)) continue;
      out[k] = c;
    }
    return out;
  }
  if (typeof value === 'string' && /^r2:\/\/|\.r2\.cloudflarestorage\.com\//i.test(value)) return '[קובץ מצורף]';
  return value;
}

/** Who is asking, and which companies (פלוגות) share their course. Loaded once per request. */
export class UserContext {
  private mePromise?: Promise<Row>;
  private companiesPromise?: Promise<Row[]>;
  constructor(
    private base: Rest,
    readonly userId: string
  ) {}

  me(): Promise<Row> {
    return (this.mePromise ??= this.base.select('users', { id: `eq.${this.userId}`, select: '*' }).then((rows) => {
      if (!rows[0]) throw new Error('לא נמצא פרופיל משתמש בקקסיה עבור החשבון הזה.');
      return rows[0];
    }));
  }

  async companyId(): Promise<string> {
    const me = await this.me();
    if (!me.company_id) throw new Error('המשתמש לא משויך לפלוגה בקקסיה.');
    return me.company_id;
  }

  async rest(): Promise<Rest> {
    return this.base.withCompany(await this.companyId());
  }

  companies(): Promise<Row[]> {
    return (this.companiesPromise ??= this.rest().then((r) => r.select('company', { select: '*' })));
  }

  /** The site's rule (lae): the companies of my course, or, without courses, every non-"kaksia" one. */
  async courseCompanyIds(): Promise<string[]> {
    const [mine, all] = [await this.companyId(), await this.companies()];
    const me = all.find((c) => c.id === mine);
    if (!me) return [mine];
    if ('course_id' in me) return me.course_id ? all.filter((c) => c.course_id === me.course_id).map((c) => c.id) : [mine];
    const regular = (c: Row) => c.variant !== 'kaksia';
    return regular(me) ? all.filter(regular).map((c) => c.id) : [mine];
  }

  /** PostgREST `or` for rows of my company plus course-wide or array rows of my course (the site's PNe). */
  async sharedScope(): Promise<string> {
    const mine = await this.companyId();
    const others = (await this.courseCompanyIds()).filter((id) => id !== mine);
    if (!others.length) return `(company_id.eq.${mine})`;
    const list = others.join(',');
    return `(company_id.eq.${mine},and(course_wide.eq.true,company_id.in.(${list})),and(array_id.not.is.null,company_id.in.(${list})))`;
  }

  async arrayIds(): Promise<string[]> {
    const rows = await (await this.rest()).select('course_array_member', { user_id: `eq.${this.userId}`, select: 'array_id' });
    return rows.map((r) => r.array_id).filter(Boolean);
  }
}

function result(data: unknown) {
  return { content: [{ type: 'text' as const, text: JSON.stringify(clean(data), null, 1) }] };
}

function failure(error: unknown) {
  let text = error instanceof Error ? error.message : String(error);
  if (error instanceof RestError && (error.status === 401 || error.status === 403)) {
    text = `אין הרשאה או שפג תוקף ההתחברות (${error.status}). אם זה חוזר, יש להתנתק ולהתחבר מחדש ל-connector. פרטים: ${text}`;
  }
  return { content: [{ type: 'text' as const, text }], isError: true };
}

const dateArg = z
  .string()
  .regex(ISO_DATE, 'YYYY-MM-DD')
  .optional()
  .describe('Date as YYYY-MM-DD (Israel time). Defaults to today.');

export function buildServer(base: Rest, userId: string): McpServer {
  const server = new McpServer({ name: 'kakas', version: '1.0.0' });
  const ctx = new UserContext(base, userId);
  const readOnly = { readOnlyHint: true, destructiveHint: false, openWorldHint: false };

  const tool = <S extends z.ZodRawShape>(
    name: string,
    title: string,
    description: string,
    inputSchema: S,
    run: (args: z.infer<z.ZodObject<S>>) => Promise<unknown>
  ) =>
    server.registerTool(name, { title, description, inputSchema, annotations: { title, ...readOnly } }, (async (args: any) => {
      try {
        return result(await run(args));
      } catch (e) {
        return failure(e);
      }
    }) as any);

  tool(
    'get_my_profile',
    'הפרופיל שלי',
    'The signed-in user\'s Kakas profile: name, role, position, team (צוות) and company (פלוגה). Call this first when you need to know who the user is or which team they are in.',
    {},
    async () => {
      const me = await ctx.me();
      const company = (await ctx.companies()).find((c) => c.id === me.company_id);
      return { ...me, company: company ? { id: company.id, name: company.name, course_id: company.course_id } : undefined, today: todayInIsrael() };
    }
  );

  tool(
    'get_schedule',
    'לו"ז',
    'The schedule (לו"ז) for a day or a few days: the company schedule, the user\'s team schedule, their array (מערך) schedule if any, and their personal schedule. Times are Israel time.',
    { date: dateArg, days: z.number().int().min(1).max(7).optional().describe('How many days from `date`, 1-7. Default 1.') },
    async ({ date, days }) => {
      const from = date ?? todayInIsrael();
      const to = addDays(from, (days ?? 1) - 1);
      const range = { date: [`gte.${from}`, `lte.${to}`], order: 'date', select: '*' };
      const [rest, me, companyId] = [await ctx.rest(), await ctx.me(), await ctx.companyId()];
      const arrays = await ctx.arrayIds().catch(() => [] as string[]);
      const [company, team, personal, array] = await Promise.all([
        rest.select('daily_schedule', { ...range, company_id: `eq.${companyId}` }),
        me.team ? rest.select('team_schedule', { ...range, company_id: `eq.${companyId}`, team: `eq.${me.team}` }) : [],
        rest.select('personal_schedule', { ...range, company_id: `eq.${companyId}`, user_id: `eq.${userId}` }),
        arrays.length ? rest.select('array_schedule', { ...range, array_id: inList(arrays) }) : [],
      ]);
      return { from, to, team: me.team, company_schedule: company, team_schedule: team, array_schedule: array, personal_schedule: personal };
    }
  );

  tool(
    'get_logistics_tasks',
    'משימות לוגיסטיקה',
    'Logistics tasks (כלפיה): tasks in a date range with their company assignments, plus every assignment of the user\'s company that is still pending.',
    { from: dateArg, to: z.string().regex(ISO_DATE).optional().describe('End date YYYY-MM-DD. Defaults to 7 days after `from`.') },
    async ({ from, to }) => {
      const start = from ?? todayInIsrael();
      const end = to ?? addDays(start, 7);
      const [rest, companyId] = [await ctx.rest(), await ctx.companyId()];
      const [tasks, pending] = await Promise.all([
        rest.select('logistics_task', { task_date: [`gte.${start}`, `lte.${end}`], order: 'task_date,time_start.nullsfirst', select: '*', limit: '300' }),
        rest.select('logistics_task_assignment', {
          select: '*,logistics_task!inner(*)',
          company_id: `eq.${companyId}`,
          status: 'eq.pending',
          limit: '300',
        }),
      ]);
      const ids = tasks.map((t) => t.id);
      const assignments = ids.length
        ? await rest.select('logistics_task_assignment', { task_id: inList(ids.slice(0, 200)), company_id: `eq.${companyId}`, select: '*' })
        : [];
      const byTask = new Map<string, Row[]>();
      for (const a of assignments) byTask.set(a.task_id, [...(byTask.get(a.task_id) ?? []), a]);
      return {
        from: start,
        to: end,
        tasks: tasks.map((t) => ({ ...t, my_company_assignments: byTask.get(t.id) ?? [] })),
        pending_for_my_company: pending,
      };
    }
  );

  tool(
    'list_inquiries',
    'פניות',
    'Inquiries (פניות) of the user\'s company, newest activity first, each marked `unread` when there is activity by someone else since the user last opened it.',
    {
      status: z.string().optional().describe('Only inquiries with this status (as the site stores it, e.g. "open", "closed").'),
      unread_only: z.boolean().optional().describe('Only inquiries with unread activity.'),
      limit: z.number().int().min(1).max(100).optional().describe('Default 30.'),
    },
    async ({ status, unread_only, limit }) => {
      const [rest, companyId] = [await ctx.rest(), await ctx.companyId()];
      const params: Record<string, string> = {
        select: 'id,inbox_id,form_title,subject,confidential,submitter_id,submitter_name,submitter_team,status,assignee_name,resolution,last_activity_at,last_activity_user_id,closed_at,created_at',
        company_id: `eq.${companyId}`,
        order: 'last_activity_at.desc',
        limit: String(unread_only ? 300 : limit ?? 30),
      };
      if (status) params.status = `eq.${status}`;
      const rows = await rest.select('inquiry', params);
      const reads = rows.length
        ? await rest.select('inquiry_read', { user_id: `eq.${userId}`, inquiry_id: inList(rows.map((r) => r.id)), select: 'inquiry_id,last_read_at' })
        : [];
      const lastRead = new Map(reads.map((r) => [r.inquiry_id, r.last_read_at]));
      let out = rows.map((r) => {
        const read = lastRead.get(r.id);
        const unread = r.last_activity_user_id !== userId && (!read || new Date(r.last_activity_at) > new Date(read));
        const { last_activity_user_id, ...rest } = r;
        return { ...rest, mine: r.submitter_id === userId, unread };
      });
      if (unread_only) out = out.filter((r) => r.unread).slice(0, limit ?? 30);
      return { count: out.length, inquiries: out };
    }
  );

  tool(
    'get_inquiry',
    'פרטי פנייה',
    'One inquiry (פנייה) with its full message thread. Get the id from list_inquiries.',
    { inquiry_id: z.string().describe('The inquiry id from list_inquiries.') },
    async ({ inquiry_id }) => {
      const rest = await ctx.rest();
      const [inquiry] = await rest.select('inquiry', { id: `eq.${inquiry_id}`, select: '*' });
      if (!inquiry) throw new Error('הפנייה לא נמצאה, או שאין לך הרשאה לראות אותה.');
      const messages = await rest.select('inquiry_message', { inquiry_id: `eq.${inquiry_id}`, order: 'created_at', limit: '500', select: '*' });
      return { inquiry, messages };
    }
  );

  tool(
    'list_forms',
    'טפסים',
    'Forms (טפסים) the user can see, each marked `answered` if they already submitted it and `open` if it still accepts answers.',
    {
      open_only: z.boolean().optional().describe('Only forms that are still open. Default true.'),
      unanswered_only: z.boolean().optional().describe('Only forms the user has not answered yet.'),
    },
    async ({ open_only, unanswered_only }) => {
      const [rest, companyId] = [await ctx.rest(), await ctx.companyId()];
      const others = (await ctx.courseCompanyIds()).filter((id) => id !== companyId);
      const scope: Record<string, string> = others.length
        ? { or: `(company_id.eq.${companyId},and(audience.in.(course,array),company_id.in.(${others.join(',')})))` }
        : { company_id: `eq.${companyId}` };
      const forms = await rest.select('form', { ...scope, select: '*', order: 'created_at.desc', limit: '300' });
      const responses = forms.length
        ? await rest.select('form_response', { user_id: `eq.${userId}`, form_id: inList(forms.map((f) => f.id)), select: 'form_id,created_at' })
        : [];
      const answered = new Map(responses.map((r) => [r.form_id, r.created_at]));
      const now = Date.now();
      let out = forms.map(({ fields, ...f }) => ({
        ...f,
        questions: Array.isArray(fields) ? fields.map((q: Row) => q?.label ?? q?.title ?? q?.question).filter(Boolean) : undefined,
        open: !f.is_closed && !f.closed && (!f.closes_at || new Date(f.closes_at).getTime() > now),
        answered: answered.has(f.id),
        answered_at: answered.get(f.id),
      }));
      if (open_only ?? true) out = out.filter((f) => f.open);
      if (unanswered_only) out = out.filter((f) => !f.answered);
      return { count: out.length, forms: out };
    }
  );

  tool(
    'list_polls',
    'סקרים',
    'Polls (סקרים / הצבעות) of the user\'s company and course, with whether the user already voted and what.',
    {
      include_completed: z.boolean().optional().describe('Also include completed polls. Default false.'),
      limit: z.number().int().min(1).max(50).optional().describe('Default 20.'),
    },
    async ({ include_completed, limit }) => {
      const rest = await ctx.rest();
      const params: Record<string, string> = { or: await ctx.sharedScope(), select: '*', order: 'created_at.desc', limit: String(limit ?? 20) };
      if (!include_completed) params.is_completed = 'eq.false';
      const polls = await rest.select('poll', params);
      const votes = polls.length
        ? await rest.select('poll_vote', { voter_id: `eq.${userId}`, poll_id: inList(polls.map((p) => p.id)), select: '*' })
        : [];
      const myVote = new Map(votes.map(({ poll_id, voter_id, id, ...v }) => [poll_id, v]));
      return { count: polls.length, polls: polls.map((p) => ({ ...p, voted: myVote.has(p.id), my_vote: myVote.get(p.id) })) };
    }
  );

  tool(
    'search_links',
    'קישורים',
    'Links (קישורים) of the user\'s company, and those shared with their course or array, grouped by category. Pass `query` to search titles, descriptions and URLs.',
    { query: z.string().optional().describe('Text to look for (Hebrew or English). Omit to list everything.') },
    async ({ query }) => {
      const [rest, companyId] = [await ctx.rest(), await ctx.companyId()];
      const course = await ctx.courseCompanyIds();
      const arrays = await ctx.arrayIds().catch(() => [] as string[]);
      const [own, ownCats, courseCats, arrayCats] = await Promise.all([
        rest.select('link', { company_id: `eq.${companyId}`, select: '*', order: 'sort_order', limit: '200' }),
        rest.select('link_category', { company_id: `eq.${companyId}`, select: '*', order: 'sort_order', limit: '100' }),
        course.length > 1 ? rest.select('link_category', { course_wide: 'eq.true', company_id: inList(course), select: '*', order: 'sort_order' }) : [],
        arrays.length ? rest.select('link_category', { array_id: inList(arrays), company_id: inList(course), select: '*', order: 'sort_order' }) : [],
      ]);
      const sharedIds = [...courseCats, ...arrayCats].map((c) => c.id).filter((id) => !ownCats.some((o) => o.id === id));
      const shared = sharedIds.length
        ? await rest.select('link', { category_id: inList(sharedIds), company_id: inList(course), select: '*', order: 'sort_order', limit: '500' })
        : [];
      const cats = new Map([...ownCats, ...courseCats, ...arrayCats].map((c) => [c.id, c.name ?? c.title]));
      const seen = new Set<string>();
      let links = [...own, ...shared].filter((l) => !seen.has(l.id) && seen.add(l.id));
      if (query) {
        const q = query.trim().toLowerCase();
        links = links.filter((l) =>
          [l.title, l.name, l.description, l.url, cats.get(l.category_id)].some((v) => typeof v === 'string' && v.toLowerCase().includes(q))
        );
      }
      return {
        count: links.length,
        links: links.map((l) => ({ title: l.title ?? l.name, url: l.url, description: l.description, category: cats.get(l.category_id) })),
      };
    }
  );

  tool(
    'list_messages',
    'הודעות ועדכונים',
    'Recent messages and announcements (הודעות) on the board of the user\'s company and course that are still showing (not hidden or expired), newest first.',
    { limit: z.number().int().min(1).max(50).optional().describe('Default 15.') },
    async ({ limit }) => {
      const rest = await ctx.rest();
      const messages = await rest.select('message', {
        or: [await ctx.sharedScope(), `(expires_at.is.null,expires_at.gt."${new Date().toISOString()}")`],
        is_hidden: 'eq.false',
        select: '*',
        order: 'created_at.desc',
        limit: String(limit ?? 15),
      });
      return { count: messages.length, messages };
    }
  );

  return server;
}
