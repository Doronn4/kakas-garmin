// A small client for the Kakas site's Supabase backend: sign-in (Google, PKCE) and
// read-only queries through PostgREST, as the signed-in user. Row Level Security on the
// site's database decides what each user may see; this file never uses a service key.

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

/** Read-only PostgREST access as one user. */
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
   * functions in READ_ONLY_RPC may be called, so the server still never writes.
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
}

/** A value for a PostgREST `in.(...)` list. */
export function inList(values: string[]): string {
  return `in.(${values.map((v) => `"${String(v).replace(/"/g, '')}"`).join(',')})`;
}
