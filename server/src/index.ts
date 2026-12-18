// Kakas MCP server: one Cloudflare Worker that is both the OAuth server Claude signs in
// with and the MCP endpoint (/mcp). Claude acts as the user and sees only what they see.
//
// Two ways to sign in (SIGN_IN):
// - "paste" (default): the user copies a connection code (their Supabase refresh token)
//   from kakas.org with a bookmarklet and pastes it on the consent page. Needs no change
//   on the site.
// - "google": the consent page hands the user to the site's own Google sign-in (Supabase,
//   PKCE). Needs this Worker's URL on the Supabase project's Redirect URLs list.
import OAuthProvider, {
  AuthorizationError,
  CimdFetchError,
  OAuthError,
  authorizationErrorRedirect,
  type ConsentDescription,
  type OAuthHelpers,
} from '@cloudflare/workers-oauth-provider';
import { WebStandardStreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js';
import { buildServer } from './tools';
import { pairLink, pairPoll, pairStart, summary as watchSummary, unpair } from './watch';
import {
  Rest,
  SupabaseAuthError,
  exchangeCode,
  googleAuthorizeUrl,
  refreshSession,
  s256,
  type SupabaseConfig,
  type SupabaseSession,
} from './supabase';

export interface Env {
  OAUTH_KV: KVNamespace;
  OAUTH_PROVIDER: OAuthHelpers;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
  SIGN_IN?: 'paste' | 'google';
  CONSENT_SECRET?: string; // optional Worker secret (32+ chars): remember consent per browser (google mode)
}

interface Props {
  userId: string;
  email?: string;
  accessToken: string; // Supabase session, encrypted at rest by the provider
  refreshToken: string;
}

const SCOPES = ['kakas:read'];

const cfg = (env: Env): SupabaseConfig => ({ url: env.SUPABASE_URL, anonKey: env.SUPABASE_ANON_KEY });
const pasteMode = (env: Env) => env.SIGN_IN !== 'google';

// Supabase access tokens live an hour; end ours a little earlier so Claude refreshes first.
const ttlFor = (expiresIn: number) => Math.max(60, (expiresIn || 3600) - 300);

const escape = (v: string) => v.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

function page(title: string, body: string, status = 200, headers = new Headers()): Response {
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set('Cache-Control', 'no-store');
  headers.set('Content-Security-Policy', "frame-ancestors 'none'");
  headers.set('X-Frame-Options', 'DENY');
  return new Response(
    `<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escape(title)}</title><style>
body{font:16px/1.5 system-ui,-apple-system,sans-serif;max-width:30rem;margin:2.5rem auto;padding:0 1.25rem;color:#1b1f27;background:#f7f9fb}
h1{font-size:1.35rem;color:#173964}h2{font-size:1.05rem;color:#173964;margin-top:1.4rem}.card{background:#fff;border:1px solid #dde3ea;border-radius:14px;padding:1.25rem 1.5rem}
ul,ol{padding-inline-start:1.3rem}button{font:inherit;padding:.65rem 1.2rem;border-radius:10px;border:1px solid #173964;cursor:pointer}
.go{background:#173964;color:#fff}.no{background:#fff;color:#173964}.muted{color:#5b6573;font-size:.9rem}.warn{color:#9a3412}.err{color:#b91c1c;font-weight:600}
textarea{width:100%;box-sizing:border-box;font:14px/1.4 ui-monospace,monospace;padding:.6rem;border:1px solid #c7d0db;border-radius:10px;direction:ltr}
code{background:#eef2f6;padding:.1rem .3rem;border-radius:5px}
</style></head><body><div class="card">${body}</div></body></html>`,
    { status, headers }
  );
}

/** The bookmarklet: shows the connection code, then makes this browser forget its session. */
function bookmarklet(): string {
  const js = `(async()=>{try{if(!/(^|\\.)kakas\\.org$/.test(location.hostname)){alert('יש להפעיל את הסימנייה בתוך האתר kakas.org');return}
const k=Object.keys(localStorage).find(x=>/^sb-.+-auth-token$/.test(x));
if(!k){alert('לא נמצאה התחברות. התחבר לקקסיה ונסה שוב.');return}
const s=JSON.parse(localStorage.getItem(k));const t=(s.currentSession||s).refresh_token;
try{await navigator.clipboard.writeText(t)}catch(e){}
if(prompt('זה קוד החיבור ל-Claude (הוא גם הועתק, אם הדפדפן אפשר). העתק אותו ולחץ OK. אחרי זה הדפדפן הזה יתנתק מהאתר, ואפשר פשוט להתחבר מחדש.',t)!==null){localStorage.removeItem(k);location.reload()}}catch(e){alert('שגיאה: '+e.message)}})()`;
  return 'javascript:' + js.replace(/\n/g, '');
}

function helpPage(origin: string): string {
  return `<h1>איך משיגים קוד חיבור</h1>
<p>עושים את זה פעם אחת, ב-Safari (לא באפליקציה של הקקסיה שעל מסך הבית).</p>
<h2>1. שמירת הסימנייה (פעם אחת)</h2>
<ol><li>בדף הזה: כפתור השיתוף ← <strong>הוסף סימנייה</strong> ← שמירה בשם <code>קוד לקלוד</code>.</li>
<li>ללחוץ על <strong>העתקת הטקסט</strong> למטה.</li>
<li>הסימניות ← <strong>עריכה</strong> ← לבחור את <code>קוד לקלוד</code> ← למחוק את הכתובת ולהדביק במקומה את הטקסט שהעתקת.</li></ol>
<textarea id="bm" rows="4" readonly onclick="this.select()">${escape(bookmarklet())}</textarea>
<p><button class="go" type="button" onclick="navigator.clipboard.writeText(document.getElementById('bm').value).then(()=>this.textContent='הועתק ✓')">העתקת הטקסט</button></p>
<h2>2. קבלת הקוד</h2>
<ol><li>לפתוח את <strong>kakas.org</strong> ב-Safari ולהתחבר.</li>
<li>לפתוח את הסימניות וללחוץ על <code>קוד לקלוד</code>.</li>
<li>להעתיק את הקוד שמופיע וללחוץ OK. הדפדפן יתנתק מהאתר, וזה בכוונה: ההתחברות הזו עוברת ל-Claude. אפשר להתחבר מחדש לאתר מיד, וזו תהיה התחברות נפרדת.</li></ol>
<h2>3. חיבור</h2>
<p>ב-Claude, בהוספת ה-connector, להדביק את הקוד בתיבה במסך האישור.</p>
<p class="warn">הקוד שווה ערך להתחברות לחשבון שלך באתר. מדביקים אותו רק במסך האישור של השרת (${escape(new URL(origin).host)}), לא בצ'אט ולא לאף אחד אחר.</p>`;
}

function consentPage(d: ConsentDescription | null, handle: string, paste: boolean, origin: string, error?: string): string {
  const who = !d
    ? 'Claude'
    : d.clientDomain
      ? `<strong>${escape(d.clientName)}</strong> (${escape(d.clientDomain)})`
      : `<strong>${escape(d.clientName)}</strong> <span class="muted">(שם שהאפליקציה מסרה בעצמה)</span>`;
  const codeField = paste
    ? `<p><label for="code"><strong>קוד חיבור מהקקסיה</strong></label></p>
<textarea id="code" name="code" rows="2" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="הדבק כאן את הקוד"></textarea>
<p class="muted">אין לך קוד? <a href="${escape(origin)}/help" target="_blank">ככה משיגים אותו</a> (פותחים ב-Safari).</p>`
    : '<p class="muted">אחרי האישור תתבקש להתחבר עם חשבון ה-Google שלך בקקסיה.</p>';
  return `<h1>חיבור הקקסיה ל-Claude</h1>
${error ? `<p class="err">${escape(error)}</p>` : ''}
<p>${who} מבקש גישת <strong>קריאה בלבד</strong> לקקסיה בשמך:</p>
<ul><li>לו"ז</li><li>משימות לוגיסטיקה</li><li>פניות</li><li>טפסים וסקרים</li><li>קישורים והודעות</li></ul>
${d ? `<p class="muted">הגישה תישלח אל <strong>${escape(d.redirectHost)}</strong>.</p>` : ''}
${d?.redirectIsLoopback ? '<p class="warn">הגישה נשלחת לאפליקציה על המחשב הזה. המשך רק אם התחלת את החיבור עכשיו.</p>' : ''}
<form method="post"><input type="hidden" name="handle" value="${escape(handle)}">
${codeField}
<p><button class="go" name="decision" value="approve">אישור וחיבור</button> <button class="no" name="decision" value="deny">ביטול</button></p></form>`;
}

function watchPairPage(origin: string, error?: string, done = false): string {
  if (done) {
    return `<h1>השעון חובר ✓</h1><p>תוך כמה שניות השעון יציג את הנתונים מהקקסיה.</p><p class="muted">כדי לנתק: בשעון, בתפריט של האפליקציה (לחיצה ארוכה על UP), "ניתוק".</p>`;
  }
  return `<h1>חיבור שעון Garmin לקקסיה</h1>
${error ? `<p class="err">${escape(error)}</p>` : ''}
<form method="post">
<p><label for="pair"><strong>הקוד שמוצג בשעון</strong></label></p>
<p><input id="pair" name="pair" inputmode="numeric" autocomplete="one-time-code" placeholder="1234-5678" style="font:inherit;font-size:1.4rem;width:100%;box-sizing:border-box;padding:.5rem;border:1px solid #c7d0db;border-radius:10px;direction:ltr;text-align:center"></p>
<p><label for="code"><strong>קוד חיבור מהקקסיה</strong></label></p>
<textarea id="code" name="code" rows="2" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="הדבק כאן את הקוד מהסימנייה"></textarea>
<p class="muted">אין לך קוד? <a href="${escape(origin)}/help" target="_blank">ככה משיגים אותו</a>. כל חיבור צריך קוד חדש: גם אם Claude כבר מחובר, מוציאים קוד חדש לשעון.</p>
<p><button class="go">חיבור השעון</button></p></form>`;
}

/** The refresh token, whether the user pasted it alone or the whole stored session JSON. */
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

async function startGoogleSignIn(oauth: OAuthHelpers, env: Env, origin: string, request: any, headers?: Headers): Promise<Response> {
  const verifier = crypto.randomUUID() + crypto.randomUUID();
  const upstream = await oauth.beginUpstream(request, { data: { verifier }, headers });
  // Supabase sends the user back to redirect_to with ?code= added; our state rides along in it.
  const callback = `${origin}/callback?state=${encodeURIComponent(upstream.state)}`;
  upstream.headers.set('Location', googleAuthorizeUrl(cfg(env), callback, await s256(verifier)));
  return new Response(null, { status: 302, headers: upstream.headers });
}

async function finish(oauth: OAuthHelpers, request: any, session: SupabaseSession, headers: Headers): Promise<Response> {
  const props: Props = {
    userId: session.user.id,
    email: session.user.email,
    accessToken: session.access_token,
    refreshToken: session.refresh_token,
  };
  const { redirectTo } = await oauth.completeAuthorization({
    request,
    userId: session.user.id,
    metadata: { email: session.user.email },
    scope: request.scope,
    props,
  });
  headers.set('Location', redirectTo);
  return new Response(null, { status: 302, headers });
}

const authHandler: ExportedHandler<Env> = {
  async fetch(req, env) {
    const url = new URL(req.url);
    const oauth = env.OAUTH_PROVIDER;
    const paste = pasteMode(env);
    const remember = !paste && env.CONSENT_SECRET ? { secret: env.CONSENT_SECRET } : undefined;
    try {
      if (url.pathname === '/authorize' && req.method === 'GET') {
        const request = await oauth.parseAuthRequest(req);
        if (remember && (await oauth.isConsentRemembered(req, request, remember))) {
          return startGoogleSignIn(oauth, env, url.origin, request);
        }
        const details = await oauth.describeConsent(request);
        const consent = await oauth.beginConsent(request);
        return page('חיבור הקקסיה ל-Claude', consentPage(details, consent.handle, paste, url.origin), 200, consent.headers);
      }

      if (url.pathname === '/authorize' && req.method === 'POST') {
        const form = await req.formData();
        const handle = String(form.get('handle'));
        if (form.get('decision') !== 'approve') {
          const denied = await oauth.denyConsent(req, handle);
          return new Response(null, { status: 302, headers: denied.headers });
        }
        if (!paste) {
          const approved = await oauth.approveConsent(req, handle, { remember });
          return startGoogleSignIn(oauth, env, url.origin, approved.request, approved.headers);
        }
        // Check the code before approving: until then the handle stays usable, so a wrong
        // code shows the form again instead of ending the attempt.
        const again = (msg: string) => page('חיבור הקקסיה ל-Claude', consentPage(null, handle, true, url.origin, msg), 400);
        const code = parseConnectionCode(String(form.get('code') ?? ''));
        if (!code) return again('לא הודבק קוד חיבור תקין.');
        let session: SupabaseSession;
        try {
          // Trade the pasted token for a fresh session: from now on only this server holds it.
          session = await refreshSession(cfg(env), code);
        } catch (e) {
          if (e instanceof SupabaseAuthError && e.status < 500) {
            return again('הקוד לא תקף, או שכבר נעשה בו שימוש. צריך להוציא קוד חדש עם הסימנייה ולנסות שוב.');
          }
          throw e;
        }
        const approved = await oauth.approveConsent(req, handle);
        return finish(oauth, approved.request, session, approved.headers);
      }

      if (url.pathname === '/callback' && !paste) {
        const { request, data, headers } = await oauth.finishUpstream<{ verifier: string }>(req);
        const code = url.searchParams.get('code');
        if (!code) {
          // Declined at Google, or Supabase refused (e.g. this callback is not on its allow list).
          headers.set('Location', authorizationErrorRedirect(request, 'access_denied'));
          return new Response(null, { status: 302, headers });
        }
        return finish(oauth, request, await exchangeCode(cfg(env), code, data.verifier), headers);
      }

      if (url.pathname === '/watch/pair/start' && req.method === 'POST') return pairStart(env, url.origin);
      if (url.pathname === '/watch/pair/poll' && req.method === 'POST') return pairPoll(env, req);
      if (url.pathname === '/watch/summary' && req.method === 'GET') return watchSummary(env, req);
      if (url.pathname === '/watch/unpair' && req.method === 'POST') return unpair(env, req);
      if (url.pathname === '/w') {
        if (req.method !== 'POST') return page('חיבור שעון', watchPairPage(url.origin));
        const form = await req.formData();
        const code = parseConnectionCode(String(form.get('code') ?? ''));
        if (!code) return page('חיבור שעון', watchPairPage(url.origin, 'לא הודבק קוד חיבור תקין.'), 400);
        const result = await pairLink(env, String(form.get('pair') ?? ''), code);
        if (result === 'bad_pair_code') return page('חיבור שעון', watchPairPage(url.origin, 'הקוד מהשעון לא נמצא או שפג תוקפו. פותחים שוב את האפליקציה בשעון ומקבלים קוד חדש.'), 400);
        if (result === 'bad_connection_code') return page('חיבור שעון', watchPairPage(url.origin, 'קוד החיבור לא תקף, או שכבר נעשה בו שימוש. מוציאים קוד חדש עם הסימנייה.'), 400);
        return page('חיבור שעון', watchPairPage(url.origin, undefined, true));
      }

      if (url.pathname === '/help') return page('קוד חיבור לקקסיה', helpPage(url.origin));

      if (url.pathname === '/') {
        return page(
          'Kakas MCP',
          `<h1>Kakas MCP</h1><p>שרת MCP לקריאה בלבד של הקקסיה.</p><p class="muted">כתובת ה-connector: <code>${escape(url.origin)}/mcp</code></p>${paste ? `<p><a href="/help">איך משיגים קוד חיבור</a></p>` : ''}`
        );
      }
      return new Response('Not found', { status: 404 });
    } catch (error) {
      if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
      if (error instanceof AuthorizationError || error instanceof CimdFetchError || error instanceof SupabaseAuthError) {
        const msg =
          error instanceof AuthorizationError
            ? error.description
            : error instanceof SupabaseAuthError
              ? `ההתחברות לקקסיה נכשלה: ${error.message}`
              : 'לא ניתן היה לאמת את האפליקציה.';
        return page('שגיאה', `<h1>משהו השתבש</h1><p>${escape(msg ?? '')}</p><p class="muted">אפשר לנסות שוב מ-Claude.</p>`, 400);
      }
      throw error;
    }
  },
};

const mcpHandler = {
  async fetch(req: Request, env: Env, ctx: ExecutionContext & { props: Props }): Promise<Response> {
    const props = ctx.props;
    const server = buildServer(new Rest(cfg(env), props.accessToken), props.userId);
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
    const p = props as Props;
    if (grantType === 'authorization_code') {
      return { accessTokenTTL: ttlFor(3600) };
    }
    if (grantType !== 'refresh_token') return;
    try {
      const s = await refreshSession(cfg(env as Env), p.refreshToken);
      const next: Props = { ...p, accessToken: s.access_token, refreshToken: s.refresh_token };
      return { accessTokenProps: next, newProps: next, accessTokenTTL: ttlFor(s.expires_in) };
    } catch (e) {
      if (e instanceof SupabaseAuthError && e.status >= 400 && e.status < 500) {
        // Signed out on the site, or the refresh token is gone: Claude must sign in again.
        throw new OAuthError('invalid_grant', { description: 'Kakas session ended; sign in again' });
      }
      throw new OAuthError('temporarily_unavailable', { description: 'Kakas is unavailable', statusCode: 503 });
    }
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
