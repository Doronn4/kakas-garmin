// One kakas.org session per person, kept in a Durable Object named after their user id.
// Claude and every watch the person pairs use this one session, so signing in once covers
// all of them. Supabase refresh tokens are single use, so only this object ever refreshes
// the session, one refresh at a time.
//
// A browser that has signed in is remembered by a cookie (`__Host-kk`): connecting Claude
// or another watch from it again is one tap.
import { DurableObject } from 'cloudflare:workers';
import { Rest, SupabaseAuthError, logout, refreshSession, type SupabaseConfig, type SupabaseSession } from './supabase';

export interface AccountEnv {
  OAUTH_KV: KVNamespace;
  ACCOUNT: DurableObjectNamespace<Account>;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
}

/** A session to keep. `exp` is when the access token ends (ms); 0 means "refresh first". */
export interface Held {
  userId: string;
  email?: string;
  access: string;
  refresh: string;
  exp: number;
}

interface Stored extends Held {
  name: string | null;
}

const cfg = (env: AccountEnv): SupabaseConfig => ({ url: env.SUPABASE_URL, anonKey: env.SUPABASE_ANON_KEY });
const EARLY = 5 * 60_000; // refresh this long before the access token ends

export const held = (s: SupabaseSession): Held => ({
  userId: s.user.id,
  email: s.user.email,
  access: s.access_token,
  refresh: s.refresh_token,
  exp: Date.now() + (s.expires_in || 3600) * 1000,
});

export class Account extends DurableObject<AccountEnv> {
  private refreshing: Promise<Stored | null> | null = null;

  /**
   * Keep `s` as this person's session. A new sign-in replaces the session kept before, which
   * is then signed out on the site. With `ifEmpty` (moving an older connection over), `s`
   * is kept only when there is none yet.
   */
  async adopt(s: Held, ifEmpty = false): Promise<{ name: string | null }> {
    const old = await this.ctx.storage.get<Stored>('s');
    if (old && (ifEmpty || old.refresh === s.refresh)) return { name: old.name };
    if (ifEmpty && (await this.ctx.storage.get('out'))) {
      // Everything was disconnected: an older connection must not bring the account back.
      await logout(cfg(this.env), s.access);
      return { name: null };
    }
    let name = old?.name ?? null;
    if (s.exp > Date.now()) {
      const rows = await new Rest(cfg(this.env), s.access).select('users', { id: `eq.${s.userId}`, select: 'full_name' }).catch(() => []);
      name = (rows[0]?.full_name as string | undefined) ?? name;
    }
    await this.ctx.storage.put('s', { ...s, name } satisfies Stored);
    if (old) await logout(cfg(this.env), old.access);
    return { name };
  }

  /** A current access token, or null when there is no session (never signed in, or it ended). */
  async token(): Promise<{ access: string; userId: string } | null> {
    let s = (await this.ctx.storage.get<Stored>('s')) ?? null;
    if (s && s.exp - Date.now() < EARLY) {
      this.refreshing ??= this.refresh(s).finally(() => (this.refreshing = null));
      s = await this.refreshing;
    }
    return s && { access: s.access, userId: s.userId };
  }

  /** Who is signed in, for the pages. */
  async info(): Promise<{ name: string | null; email?: string } | null> {
    const s = await this.ctx.storage.get<Stored>('s');
    return s ? { name: s.name, email: s.email } : null;
  }

  /** Disconnects everything: Claude and the watches stop until the person signs in again. */
  async signOut(): Promise<void> {
    const s = await this.ctx.storage.get<Stored>('s');
    await this.ctx.storage.deleteAll();
    await this.ctx.storage.put('out', Date.now()); // see adopt()
    if (s) await logout(cfg(this.env), s.access);
  }

  private async refresh(s: Stored): Promise<Stored | null> {
    try {
      const fresh = held(await refreshSession(cfg(this.env), s.refresh));
      const now = await this.ctx.storage.get<Stored>('s');
      if (now && now.refresh !== s.refresh) return now; // a new sign-in came in meanwhile
      const next: Stored = { ...fresh, email: fresh.email ?? s.email, name: s.name };
      await this.ctx.storage.put('s', next);
      return next;
    } catch (e) {
      // Errors do not keep their class across a Durable Object call, so callers get null
      // for "signed out on the site" and a plain error for "try again later".
      // Only a refused token ends the session: a rate limit (429) or an outage must not
      // disconnect Claude and every watch at once.
      if (e instanceof SupabaseAuthError && (e.status === 400 || e.status === 401 || e.status === 403)) {
        const now = await this.ctx.storage.get<Stored>('s');
        if (now && now.refresh !== s.refresh) return now;
        await this.ctx.storage.deleteAll();
        return null;
      }
      throw new Error('Kakas is unavailable');
    }
  }
}

export const account = (env: AccountEnv, userId: string) => env.ACCOUNT.get(env.ACCOUNT.idFromName(userId));

// ---------- the browser cookie ----------

const COOKIE = '__Host-kk';
const NEXT = '__Host-kk-next';
const YEAR = 365 * 24 * 3600;

function b64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
export const randomToken = (n = 32) => b64url(crypto.getRandomValues(new Uint8Array(n)));

export async function sha256hex(s: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
  return [...d].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function readCookie(req: Request, name: string): string | null {
  for (const part of (req.headers.get('Cookie') ?? '').split(';')) {
    const [k, ...v] = part.trim().split('=');
    if (k === name) return decodeURIComponent(v.join('='));
  }
  return null;
}

const setCookie = (name: string, value: string, maxAge: number) =>
  `${name}=${encodeURIComponent(value)}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${maxAge}`;

export interface Browser {
  userId: string;
  name: string | null;
}

/** The person this browser signed in as, while their session lasts. */
export async function signedIn(req: Request, env: AccountEnv): Promise<Browser | null> {
  const secret = readCookie(req, COOKIE);
  if (!secret) return null;
  const rec = await env.OAUTH_KV.get<{ userId: string }>(`web:${await sha256hex(secret)}`, 'json');
  if (!rec) return null;
  const info = await account(env, rec.userId).info();
  return info ? { userId: rec.userId, name: info.name } : null;
}

/** Remembers this browser as `userId`: the Set-Cookie value. */
export async function rememberBrowser(env: AccountEnv, userId: string): Promise<string> {
  const secret = randomToken();
  await env.OAUTH_KV.put(`web:${await sha256hex(secret)}`, JSON.stringify({ userId }), { expirationTtl: YEAR });
  return setCookie(COOKIE, secret, YEAR);
}

export async function forgetBrowser(req: Request, env: AccountEnv): Promise<string> {
  const secret = readCookie(req, COOKIE);
  if (secret) await env.OAUTH_KV.delete(`web:${await sha256hex(secret)}`);
  return setCookie(COOKIE, '', 0);
}

/** Where to go once signed in: a path on this server, kept for half an hour. */
export const keepNext = (path: string) => setCookie(NEXT, path, 1800);
export const clearNext = () => setCookie(NEXT, '', 0);
export function nextPath(req: Request): string {
  const p = readCookie(req, NEXT) ?? '';
  return p.startsWith('/') && !p.startsWith('//') && !p.startsWith('/\\') ? p : '/';
}
