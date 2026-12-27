// Kakas MCP server: one Cloudflare Worker that is the OAuth server Claude signs in with, the
// MCP endpoint (/mcp), and the Garmin watch's backend (/watch/*). Claude and the watch act as
// the user and see only what they see on kakas.org.
//
// Signing in: kakas.org allows only Google sign-in, on its own domain, so a person brings
// their session over once per browser with a bookmark (`kk`) run on kakas.org (/help). The
// server keeps one session per person (account.ts) for Claude and all their watches, and
// remembers the browser, so connecting Claude or another watch from it is one tap.
// On Android the bookmark is hard to run, so there a person signs in with Google in another tab,
// which ends on a kakas.org address with a one-time code, and pastes that address here (/paste).
// With GOOGLE_SIGN_IN = "on", a Google button signs in directly instead; that needs this
// Worker's address on the site's Supabase Redirect URLs list.
import OAuthProvider, { AuthorizationError, CimdFetchError, OAuthError, type OAuthHelpers } from '@cloudflare/workers-oauth-provider';
import { WebStandardStreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js';
import {
  account,
  clearNext,
  forgetBrowser,
  held,
  keepNext,
  nextPath,
  randomToken,
  readCookie,
  rememberBrowser,
  signedIn,
  type Account,
} from './account';
import { accountPage, consentPage, deviceOf, errorPage, helpPage, homePage, linkPage, page, pcPage, privacyPage, signInPage, watchDone, watchPage } from './pages';
import { Rest, SupabaseAuthError, exchangeCode, googleAuthorizeUrl, refreshSession, s256, type SupabaseConfig, type SupabaseSession } from './supabase';
import { buildServer } from './tools';
import { pairLink, pairPoll, pairStart, rollCall, summary as watchSummary, unpair } from './watch';

export { Account } from './account';

export interface Env {
  OAUTH_KV: KVNamespace;
  OAUTH_PROVIDER: OAuthHelpers;
  ACCOUNT: DurableObjectNamespace<Account>;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
  GOOGLE_SIGN_IN?: string; // "on" shows a Google sign-in button (see above)
  CONTACT_EMAIL?: string; // shown publicly on /privacy
}

/** A Claude grant's props. Grants from before accounts carried the session itself. */
interface Props {
  userId: string;
  email?: string;
  accessToken?: string;
  refreshToken?: string;
}

const SCOPES = ['kakas:read'];
const cfg = (env: Env): SupabaseConfig => ({ url: env.SUPABASE_URL, anonKey: env.SUPABASE_ANON_KEY });
const GOOGLE_STATE = '__Host-kk-g';

// Signing in by pasting an address (/paste): the site's sign-in may only return to kakas.org, so
// it returns to a plain image there, where no script uses the code or clears the address.
// The code is of use only with the verifier, which stays in this browser's cookie (PKCE): an
// address copied from another browser, or by someone else, signs nobody in.
const PASTE_RETURN = 'https://kakas.org/kks-logo.png';
const PASTE_COOKIE = '__Host-kk-v';
const pasteCookie = (v: string, maxAge: number) => `${PASTE_COOKIE}=${v}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${maxAge}`;

/** The one-time code in a pasted kakas.org address, or null. */
export function pastedCode(raw: string): string | null {
  const text = raw.match(/https?:\/\/\S+/)?.[0] ?? `https://${raw.trim()}`; // Chrome may hide the https://
  if (!URL.canParse(text)) return null;
  const u = new URL(text);
  const code = u.searchParams.get('code') ?? '';
  return /(^|\.)kakas\.org$/.test(u.hostname) && /^[A-Za-z0-9_-]{8,200}$/.test(code) ? code : null;
}

/** The refresh token, whether pasted alone or as the whole stored session JSON. */
export function parseConnectionCode(raw: string): string | null {
  const text = raw.trim().replace(/^["']|["']$/g, '');
  if (!text) return null;
  if (text.startsWith('{')) {
    try {
      const s = JSON.parse(text);
      return (s.currentSession ?? s).refresh_token ?? null;
    } catch {
      return null;
    }
  }
  return /^[A-Za-z0-9_\-.]{6,200}$/.test(text) ? text : null;
}

function redirect(location: string, headers = new Headers(), status = 303): Response {
  headers.set('Location', location);
  headers.set('Cache-Control', 'no-store');
  return new Response(null, { status, headers });
}

/** A form posted from another site is refused (the cookie is SameSite=Lax too). */
const fromHere = (req: Request, url: URL) => {
  const o = req.headers.get('Origin');
  return !o || o === url.origin;
};

/** Signed in on the site: keep the session, remember this browser, and go on. */
async function signInDone(req: Request, env: Env, session: SupabaseSession): Promise<Response> {
  await account(env, session.user.id).adopt(held(session));
  const headers = new Headers();
  headers.append('Set-Cookie', await rememberBrowser(env, session.user.id));
  headers.append('Set-Cookie', clearNext());
  return redirect(nextPath(req), headers);
}

const authHandler: ExportedHandler<Env> = {
  async fetch(req, env) {
    const url = new URL(req.url);
    const oauth = env.OAUTH_PROVIDER;
    const google = env.GOOGLE_SIGN_IN === 'on';
    const here = url.pathname + url.search;
    const device = deviceOf(req.headers.get('User-Agent'));
    const signInBody = (purpose: string, error?: string, d = device) => signInPage(purpose, { device: d, origin: url.origin, error, google });
    const switchTo = (path: string) => `/signin?next=${encodeURIComponent(path)}`;
    /** The sign-in page, coming back to `back` afterwards. */
    const signIn = (purpose: string, back: string, error?: string, status = 200) =>
      page('התחברות לקקסיה', signInBody(purpose, error), status, new Headers({ 'Set-Cookie': keepNext(back) }));

    try {
      // Browser forms only: the watch's /watch/* calls come through the phone, not a page.
      if (req.method === 'POST' && !url.pathname.startsWith('/watch/') && !fromHere(req, url)) return page('שגיאה', errorPage('הבקשה הגיעה מאתר אחר.'), 403);

      // ---------- Claude ----------
      if (url.pathname === '/authorize' && req.method === 'GET') {
        const request = await oauth.parseAuthRequest(req);
        const who = await signedIn(req, env);
        if (!who) return signIn('כדי לחבר את Claude,', here);
        const details = await oauth.describeConsent(request);
        const consent = await oauth.beginConsent(request);
        return page('חיבור הקקסיה ל-Claude', consentPage(details, consent.handle, who, switchTo(here)), 200, consent.headers);
      }

      if (url.pathname === '/authorize' && req.method === 'POST') {
        const form = await req.formData();
        const handle = String(form.get('handle'));
        if (form.get('decision') !== 'approve') {
          const denied = await oauth.denyConsent(req, handle);
          return new Response(null, { status: 302, headers: denied.headers });
        }
        const who = await signedIn(req, env);
        if (!who) return page('שגיאה', errorPage('ההתחברות בדפדפן הזה הסתיימה. מתחילים שוב מ-Claude.'), 400);
        const approved = await oauth.approveConsent(req, handle);
        const props: Props = { userId: who.userId };
        const { redirectTo } = await oauth.completeAuthorization({
          request: approved.request,
          userId: who.userId,
          metadata: { name: who.name },
          scope: approved.request.scope,
          props,
        });
        approved.headers.set('Location', redirectTo);
        return new Response(null, { status: 302, headers: approved.headers });
      }

      // ---------- signing in ----------
      if (url.pathname === '/signin') {
        const next = url.searchParams.get('next') ?? '/';
        return signIn('', next.startsWith('/') && !next.startsWith('//') ? next : '/');
      }

      if (url.pathname === '/link' && req.method === 'GET') {
        return page('התחברות לקקסיה', linkPage(signInBody('')));
      }

      if (url.pathname === '/link' && req.method === 'POST') {
        const form = await req.formData();
        const code = parseConnectionCode(String(form.get('t') ?? ''));
        const again = (msg: string) => page('התחברות לקקסיה', signInBody('', msg), 400);
        if (!code) return again('ההתחברות לא הגיעה. מפעילים את הסימנייה שוב בתוך kakas.org.');
        let session: SupabaseSession;
        try {
          // Trade the site's token for a fresh session: from now on only this server holds it.
          session = await refreshSession(cfg(env), code);
        } catch (e) {
          if (e instanceof SupabaseAuthError && e.status < 500) {
            return again('ההתחברות מהאתר כבר לא תקפה. מתחברים שוב ל-kakas.org ומפעילים את הסימנייה.');
          }
          throw e;
        }
        return signInDone(req, env, session);
      }

      if (url.pathname === '/paste/go' && req.method === 'GET') {
        const verifier = randomToken();
        const headers = new Headers({ 'Set-Cookie': pasteCookie(verifier, 600) });
        return redirect(googleAuthorizeUrl(cfg(env), PASTE_RETURN, await s256(verifier)), headers, 302);
      }

      if (url.pathname === '/paste') {
        if (req.method !== 'POST') return redirect('/help?d=android');
        const again = (msg: string) => page('התחברות לקקסיה', signInBody('', msg, 'android'), 400);
        const verifier = readCookie(req, PASTE_COOKIE);
        const code = pastedCode(String((await req.formData()).get('u') ?? ''));
        if (!code) return again('זו לא הכתובת הנכונה. מעתיקים את כל הכתובת מהלשונית שבה מופיע הסמל של הקקסיה.');
        if (!verifier) return again('עברו יותר מ-10 דקות, או שההתחברות התחילה בדפדפן אחר. מתחילים שוב משלב 1.');
        let session: SupabaseSession;
        try {
          session = await exchangeCode(cfg(env), code, verifier);
        } catch (e) {
          if (e instanceof SupabaseAuthError && e.status < 500) return again('הכתובת כבר לא תקפה. מתחילים שוב משלב 1, ומדביקים תוך 5 דקות.');
          throw e;
        }
        const done = await signInDone(req, env, session);
        done.headers.append('Set-Cookie', pasteCookie('', 0));
        return done;
      }

      if (url.pathname === '/signin/google' && google) {
        const verifier = randomToken();
        const state = randomToken(16);
        await env.OAUTH_KV.put(`gsi:${state}`, verifier, { expirationTtl: 600 });
        const headers = new Headers({ 'Set-Cookie': `${GOOGLE_STATE}=${state}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=600` });
        return redirect(googleAuthorizeUrl(cfg(env), `${url.origin}/callback?state=${state}`, await s256(verifier)), headers, 302);
      }

      if (url.pathname === '/callback' && google) {
        const state = url.searchParams.get('state') ?? '';
        const code = url.searchParams.get('code');
        const verifier = state && readCookie(req, GOOGLE_STATE) === state ? await env.OAUTH_KV.get(`gsi:${state}`) : null;
        if (!code || !verifier) return page('התחברות לקקסיה', signInBody('', 'ההתחברות עם Google לא הושלמה. אפשר לנסות שוב, או להשתמש בסימנייה.'), 400);
        await env.OAUTH_KV.delete(`gsi:${state}`);
        return signInDone(req, env, await exchangeCode(cfg(env), code, verifier));
      }

      if (url.pathname === '/help') {
        const d = url.searchParams.get('d');
        const picked = d === 'iphone' || d === 'android' || d === 'pc';
        return page('איך מתחברים', helpPage(url.origin, picked ? d : device, picked));
      }
      if (url.pathname === '/pc') {
        const who = await signedIn(req, env);
        // The bookmark then lands on the page that asks for the watch's code, unless the person
        // came here in the middle of something else (connecting Claude, or a watch's link).
        const headers = new Headers();
        if (!who && nextPath(req) === '/') headers.set('Set-Cookie', keepNext('/w'));
        return page('חיבור השעון מהמחשב', pcPage(url.origin, who), 200, headers);
      }
      if (url.pathname === '/privacy') return page('פרטיות', privacyPage(env.CONTACT_EMAIL));

      // ---------- the watch ----------
      if (url.pathname === '/watch/pair/start' && req.method === 'POST') return pairStart(env, url.origin);
      if (url.pathname === '/watch/pair/poll' && req.method === 'POST') return pairPoll(env, req);
      if (url.pathname === '/watch/summary' && req.method === 'GET') return watchSummary(env, req);
      if (url.pathname === '/watch/rollcall' && req.method === 'POST') return rollCall(env, req);
      if (url.pathname === '/watch/unpair' && req.method === 'POST') return unpair(env, req);

      if (url.pathname === '/w') {
        const form = req.method === 'POST' ? await req.formData() : null;
        const pair = String(form?.get('pair') ?? url.searchParams.get('pair') ?? '');
        const back = `/w?pair=${encodeURIComponent(pair)}`;
        const who = await signedIn(req, env);
        if (!who) return signIn('כדי לחבר את השעון,', back);
        const show = (error?: string, status = 200) => page('חיבור שעון', watchPage(who, pair, switchTo(back), error), status);
        if (!form) return show();
        const result = await pairLink(env, pair, who.userId, who.name);
        if (result === 'bad_pair_code') return show('הקוד מהשעון לא נמצא, או שעברו יותר מ-10 דקות. פותחים שוב את האפליקציה בשעון ומקבלים קוד חדש.', 400);
        return page('חיבור שעון', watchDone);
      }

      // ---------- the account ----------
      if (url.pathname === '/') {
        const who = await signedIn(req, env);
        if (req.method === 'POST') {
          const form = await req.formData();
          const headers = new Headers({ 'Set-Cookie': await forgetBrowser(req, env) });
          if (form.get('do') === 'all' && who) {
            await account(env, who.userId).signOut();
            return page('הקקסיה', `<p class="ok">השעונים ו-Claude נותקו.</p>${homePage(url.origin)}`, 200, headers);
          }
          return page('הקקסיה', `<p class="ok">הדפדפן הזה התנתק.</p>${homePage(url.origin)}`, 200, headers);
        }
        return page('הקקסיה', who ? accountPage(url.origin, who) : homePage(url.origin));
      }

      return new Response('Not found', { status: 404 });
    } catch (error) {
      if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
      if (error instanceof AuthorizationError || error instanceof CimdFetchError || error instanceof SupabaseAuthError) {
        const msg =
          error instanceof AuthorizationError
            ? (error.description ?? 'הבקשה לא תקינה.')
            : error instanceof SupabaseAuthError
              ? `ההתחברות לקקסיה נכשלה: ${error.message}`
              : 'לא ניתן היה לאמת את האפליקציה.';
        return page('שגיאה', errorPage(msg), 400);
      }
      throw error;
    }
  },
};

const ended = () =>
  new Response(JSON.stringify({ error: 'invalid_token', error_description: 'The Kakas session ended; connect again' }), {
    status: 401,
    headers: { 'Content-Type': 'application/json', 'WWW-Authenticate': 'Bearer error="invalid_token"' },
  });

const mcpHandler = {
  async fetch(req: Request, env: Env, ctx: ExecutionContext & { props: Props }): Promise<Response> {
    const props = ctx.props;
    // An older grant carries its own session until Claude next refreshes (see below).
    let access = props.accessToken;
    if (!access) {
      const t = await account(env, props.userId).token();
      if (!t) return ended();
      access = t.access;
    }
    const server = buildServer(new Rest(cfg(env), access), props.userId);
    // Stateless: a new server per request, plain JSON responses, no sessions to keep.
    const transport = new WebStandardStreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    await server.connect(transport);
    return transport.handleRequest(req);
  },
};

const makeProvider = (origin: string) =>
  new OAuthProvider<Env>({
    apiRoute: '/mcp',
    apiHandler: mcpHandler as any,
    defaultHandler: authHandler,
    authorizeEndpoint: '/authorize',
    tokenEndpoint: '/oauth/token',
    clientRegistrationEndpoint: '/oauth/register',
    clientIdMetadataDocumentEnabled: true,
    scopesSupported: [...SCOPES, 'offline_access'],
    requiredScopes: SCOPES,
    resourceMetadata: { resource: `${origin}/mcp`, authorization_servers: [origin] },
    refreshTokenTTL: undefined, // no fixed end; a grant unused for 60 days lapses
    refreshTokenIdleTTL: 60 * 24 * 3600,
    tokenExchangeCallback: async ({ grantType, props, env }: any) => {
      if (grantType === 'authorization_code') return { accessTokenTTL: 3600 };
      if (grantType !== 'refresh_token') return;
      const p = props as Props;
      const acct = account(env as Env, p.userId);
      let ok: boolean;
      try {
        // An older grant's session moves to the account (unless it has one already).
        if (p.refreshToken && p.accessToken) {
          await acct.adopt({ userId: p.userId, email: p.email, access: p.accessToken, refresh: p.refreshToken, exp: 0 }, true);
        }
        ok = (await acct.token()) !== null;
      } catch {
        throw new OAuthError('temporarily_unavailable', { description: 'Kakas is unavailable', statusCode: 503 });
      }
      // Signed out on the site, or everything was disconnected: Claude must connect again.
      if (!ok) throw new OAuthError('invalid_grant', { description: 'Kakas session ended; connect again' });
      const next: Props = { userId: p.userId, email: p.email };
      return { accessTokenProps: next, newProps: next, accessTokenTTL: 3600 };
    },
  } as any);

// The resource URL must be absolute, so build the provider for the origin the Worker is
// reached on (workers.dev or a custom domain), once per origin.
const providers = new Map<string, ReturnType<typeof makeProvider>>();

export default {
  fetch(req: Request, env: Env, ctx: ExecutionContext) {
    const origin = new URL(req.url).origin;
    let p = providers.get(origin);
    if (!p) providers.set(origin, (p = makeProvider(origin)));
    return p.fetch(req, env, ctx);
  },
} satisfies ExportedHandler<Env>;
