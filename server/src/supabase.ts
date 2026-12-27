// A small client for the Kakas site's Supabase backend: sign-in (Google, PKCE) and queries
// through PostgREST, as the signed-in user. It reads, and writes only the roll call tables
// (WRITABLE). Row Level Security on the site's database decides what each user may see and
// change; this file never uses a service key.

export interface SupabaseConfig {
  url: string; // https://<project>.supabase.co
  anonKey: string; // the public key the site itself ships to every browser
}

export interface SupabaseSession {
  access_token: string;
  refresh_token: string;
  expires_in: number;
  user: { id: string; email?: string; user_metadata?: Record<string, unknown> };
}

export class SupabaseAuthError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly code?: string
  ) {
    super(message);
  }
}

export function googleAuthorizeUrl(cfg: SupabaseConfig, redirectTo: string, codeChallenge: string): string {
  const u = new URL(`${cfg.url}/auth/v1/authorize`);
  u.searchParams.set('provider', 'google');
  u.searchParams.set('redirect_to', redirectTo);
  u.searchParams.set('code_challenge', codeChallenge);
  u.searchParams.set('code_challenge_method', 's256');
  return u.toString();
}

async function tokenRequest(cfg: SupabaseConfig, grantType: string, body: unknown): Promise<SupabaseSession> {
  const res = await fetch(`${cfg.url}/auth/v1/token?grant_type=${grantType}`, {
    method: 'POST',
    headers: { apikey: cfg.anonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const data = (await res.json().catch(() => ({}))) as any;
  if (!res.ok || !data.access_token) {
    throw new SupabaseAuthError(
      data.error_description || data.msg || data.message || `Supabase auth failed (${res.status})`,
      res.status,
      data.error_code || data.error
    );
  }
  return data as SupabaseSession;
}

export function exchangeCode(cfg: SupabaseConfig, authCode: string, codeVerifier: string) {
  return tokenRequest(cfg, 'pkce', { auth_code: authCode, code_verifier: codeVerifier });
}

export function refreshSession(cfg: SupabaseConfig, refreshToken: string) {
  return tokenRequest(cfg, 'refresh_token', { refresh_token: refreshToken });
}

/** Ends one session on the site (best effort: a session that already ended is fine). */
export async function logout(cfg: SupabaseConfig, accessToken: string): Promise<void> {
  await fetch(`${cfg.url}/auth/v1/logout?scope=local`, {
    method: 'POST',
    headers: { apikey: cfg.anonKey, Authorization: `Bearer ${accessToken}` },
  }).catch(() => undefined);
}

export async function s256(verifier: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  return btoa(String.fromCharCode(...new Uint8Array(digest)))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
}

export class RestError extends Error {
  constructor(
    message: string,
    readonly status: number
  ) {
    super(message);
  }
}

/** Database functions that only read, and that the server may call (see Rest.rpc). */
const READ_ONLY_RPC = new Set(['my_mashov_progress']);

/** The only tables the server may write to: the team's roll call, counted on the watch (rollcall.ts). */
const WRITABLE = new Set(['roll_call_member', 'roll_call_setting', 'roll_call_count_log', 'roll_call_mark_log']);

/** PostgREST access as one user: reads, and the roll call's writes. */
export class Rest {
  constructor(
    private cfg: SupabaseConfig,
    private accessToken: string,
    private actingCompany: string | null = null
  ) {}

  withCompany(companyId: string | null): Rest {
    return new Rest(this.cfg, this.accessToken, companyId);
  }

  /**
   * GET /rest/v1/<table>. `params` are PostgREST query parameters; give an array to repeat
   * one (two `or` filters, say: PostgREST ANDs them, as supabase-js does for two .or()).
   */
  async select<T = Record<string, any>>(table: string, params: Record<string, string | string[]>): Promise<T[]> {
    const q = new URLSearchParams();
    for (const [k, v] of Object.entries(params)) {
      for (const one of Array.isArray(v) ? v : [v]) q.append(k, one);
    }
    const headers: Record<string, string> = {
      apikey: this.cfg.anonKey,
      Authorization: `Bearer ${this.accessToken}`,
      Accept: 'application/json',
    };
    // The site sends the active company on every REST call (x-acting-company); its
    // policies read it, so do the same.
    if (this.actingCompany) headers['x-acting-company'] = this.actingCompany;
    const res = await fetch(`${this.cfg.url}/rest/v1/${table}?${q}`, { headers });
    if (!res.ok) {
      const body = (await res.json().catch(() => ({}))) as any;
      throw new RestError(body.message || `Query on ${table} failed (${res.status})`, res.status);
    }
    return (await res.json()) as T[];
  }

  /**
   * POST /rest/v1/rpc/<fn>: a database function, as the site calls it. Only the read-only
   * functions in READ_ONLY_RPC may be called, so nothing is written through here.
   */
  async rpc<T = Record<string, any>>(fn: string, args: Record<string, unknown>): Promise<T[]> {
    if (!READ_ONLY_RPC.has(fn)) throw new Error(`Not an allowed read-only function: ${fn}`);
    const headers: Record<string, string> = {
      apikey: this.cfg.anonKey,
      Authorization: `Bearer ${this.accessToken}`,
      Accept: 'application/json',
      'Content-Type': 'application/json',
    };
    if (this.actingCompany) headers['x-acting-company'] = this.actingCompany;
    const res = await fetch(`${this.cfg.url}/rest/v1/rpc/${fn}`, { method: 'POST', headers, body: JSON.stringify(args) });
    if (!res.ok) {
      const body = (await res.json().catch(() => ({}))) as any;
      throw new RestError(body.message || `Function ${fn} failed (${res.status})`, res.status);
    }
    return (await res.json()) as T[];
  }

  private async write(method: 'POST' | 'PATCH', table: string, query: string, body: unknown): Promise<Record<string, any>[]> {
    if (!WRITABLE.has(table)) throw new Error(`Not a table the server may write to: ${table}`);
    const headers: Record<string, string> = {
      apikey: this.cfg.anonKey,
      Authorization: `Bearer ${this.accessToken}`,
      Accept: 'application/json',
      'Content-Type': 'application/json',
      Prefer: 'return=representation',
    };
    if (this.actingCompany) headers['x-acting-company'] = this.actingCompany;
    const res = await fetch(`${this.cfg.url}/rest/v1/${table}${query}`, { method, headers, body: JSON.stringify(body) });
    if (!res.ok) {
      const err = (await res.json().catch(() => ({}))) as any;
      throw new RestError(err.message || `Writing ${table} failed (${res.status})`, res.status);
    }
    return (await res.json()) as Record<string, any>[];
  }

  /** PATCH the rows that match `params`, and return them. An update of a whole table is refused. */
  update(table: string, params: Record<string, string>, values: Record<string, unknown>) {
    if (!params.id) throw new Error('An update needs the ids of its rows');
    return this.write('PATCH', table, `?${new URLSearchParams(params)}`, values);
  }

  insert(table: string, rows: Record<string, unknown>[]) {
    return this.write('POST', table, '', rows);
  }

  /** The site's own function that adds who joined a team to its roll call, and drops who left. */
  async syncRollCall(companyId: string): Promise<void> {
    const headers: Record<string, string> = { apikey: this.cfg.anonKey, Authorization: `Bearer ${this.accessToken}`, 'Content-Type': 'application/json' };
    if (this.actingCompany) headers['x-acting-company'] = this.actingCompany;
    const res = await fetch(`${this.cfg.url}/rest/v1/rpc/sync_roll_call_members`, { method: 'POST', headers, body: JSON.stringify({ p_company_id: companyId }) });
    if (!res.ok) throw new RestError(`sync_roll_call_members failed (${res.status})`, res.status);
  }

  /** The company's people, with their display names, from the site's own function. It only reads. */
  async roster(companyId: string): Promise<Record<string, any>[]> {
    const res = await fetch(`${this.cfg.url}/functions/v1/getRoster`, {
      method: 'POST',
      headers: { apikey: this.cfg.anonKey, Authorization: `Bearer ${this.accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ company_id: companyId }),
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) throw new RestError(`getRoster failed (${res.status})`, res.status);
    const data = (await res.json()) as any;
    return Array.isArray(data?.users) ? data.users : [];
  }
}

/** A value for a PostgREST `in.(...)` list. */
export function inList(values: string[]): string {
  return `in.(${values.map((v) => `"${String(v).replace(/"/g, '')}"`).join(',')})`;
}
