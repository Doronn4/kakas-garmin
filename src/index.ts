// Kakas MCP server: one Cloudflare Worker that is both the OAuth server Claude signs in
// with and the MCP endpoint (/mcp). Signing in hands the user to the site's own Google
// sign-in (Supabase), so Claude acts as that user and sees only what they see on the site.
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
import {
  Rest,
  SupabaseAuthError,
  exchangeCode,
  googleAuthorizeUrl,
  refreshSession,
  s256,
  type SupabaseConfig,
} from './supabase';

export interface Env {
  OAUTH_KV: KVNamespace;
  OAUTH_PROVIDER: OAuthHelpers;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
  CONSENT_SECRET?: string; // optional Worker secret (32+ chars): remember consent per browser
}

interface Props {
  userId: string;
  email?: string;
  accessToken: string; // Supabase session, encrypted at rest by the provider
  refreshToken: string;
}

const SCOPES = ['kakas:read'];

const cfg = (env: Env): SupabaseConfig => ({ url: env.SUPABASE_URL, anonKey: env.SUPABASE_ANON_KEY });

// Supabase access tokens live an hour; end ours a little earlier so Claude refreshes first.
const ttlFor = (expiresIn: number) => Math.max(60, (expiresIn || 3600) - 300);

const escape = (v: string) => v.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

function page(title: string, body: string, status = 200, headers = new Headers()): Response {
  headers.set('Content-Type', 'text/html; charset=utf-8');
  return new Response(
    `<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escape(title)}</title><style>
body{font:16px/1.5 system-ui,-apple-system,sans-serif;max-width:28rem;margin:3rem auto;padding:0 1.25rem;color:#1b1f27;background:#f7f9fb}
h1{font-size:1.35rem;color:#173964}.card{background:#fff;border:1px solid #dde3ea;border-radius:14px;padding:1.25rem 1.5rem}
ul{padding-inline-start:1.2rem}button{font:inherit;padding:.65rem 1.2rem;border-radius:10px;border:1px solid #173964;cursor:pointer}
.go{background:#173964;color:#fff}.no{background:#fff;color:#173964}.muted{color:#5b6573;font-size:.9rem}.warn{color:#9a3412}
</style></head><body><div class="card">${body}</div></body></html>`,
    { status, headers }
  );
}

function consentPage(d: ConsentDescription, handle: string): string {
  const who = d.clientDomain
    ? `<strong>${escape(d.clientName)}</strong> (${escape(d.clientDomain)})`
    : `<strong>${escape(d.clientName)}</strong> <span class="muted">(שם שהאפליקציה מסרה בעצמה)</span>`;
  return `<h1>חיבור הקקסיה ל-Claude</h1>
<p>${who} מבקש גישת <strong>קריאה בלבד</strong> לקקסיה בשמך:</p>
<ul><li>לו"ז</li><li>משימות לוגיסטיקה</li><li>פניות</li><li>טפסים וסקרים</li><li>קישורים והודעות</li></ul>
<p class="muted">הגישה תישלח אל <strong>${escape(d.redirectHost)}</strong>. אחרי האישור תתבקש להתחבר עם חשבון ה-Google שלך בקקסיה.</p>
${d.redirectIsLoopback ? '<p class="warn">הגישה נשלחת לאפליקציה על המחשב הזה. המשך רק אם התחלת את החיבור עכשיו.</p>' : ''}
<form method="post"><input type="hidden" name="handle" value="${escape(handle)}">
<p><button class="go" name="decision" value="approve">אישור והתחברות</button> <button class="no" name="decision" value="deny">ביטול</button></p></form>`;
}

async function startGoogleSignIn(oauth: OAuthHelpers, env: Env, origin: string, request: any, headers?: Headers): Promise<Response> {
  const verifier = crypto.randomUUID() + crypto.randomUUID();
  const upstream = await oauth.beginUpstream(request, { data: { verifier }, headers });
  // Supabase sends the user back to redirect_to with ?code= added; our state rides along in it.
  const callback = `${origin}/callback?state=${encodeURIComponent(upstream.state)}`;
  upstream.headers.set('Location', googleAuthorizeUrl(cfg(env), callback, await s256(verifier)));
  return new Response(null, { status: 302, headers: upstream.headers });
}

const authHandler: ExportedHandler<Env> = {
  async fetch(req, env) {
    const url = new URL(req.url);
    const oauth = env.OAUTH_PROVIDER;
    const remember = env.CONSENT_SECRET ? { secret: env.CONSENT_SECRET } : undefined;
    try {
      if (url.pathname === '/authorize' && req.method === 'GET') {
        const request = await oauth.parseAuthRequest(req);
        if (remember && (await oauth.isConsentRemembered(req, request, remember))) {
          return startGoogleSignIn(oauth, env, url.origin, request);
        }
        const details = await oauth.describeConsent(request);
        const consent = await oauth.beginConsent(request);
        return page('חיבור הקקסיה ל-Claude', consentPage(details, consent.handle), 200, consent.headers);
      }

      if (url.pathname === '/authorize' && req.method === 'POST') {
        const form = await req.formData();
        const handle = String(form.get('handle'));
        if (form.get('decision') !== 'approve') {
          const denied = await oauth.denyConsent(req, handle);
          return new Response(null, { status: 302, headers: denied.headers });
        }
        const approved = await oauth.approveConsent(req, handle, { remember });
        return startGoogleSignIn(oauth, env, url.origin, approved.request, approved.headers);
      }

      if (url.pathname === '/callback') {
        const { request, data, headers } = await oauth.finishUpstream<{ verifier: string }>(req);
        const code = url.searchParams.get('code');
        if (!code) {
          // Declined at Google, or Supabase refused (e.g. this callback is not on its allow list).
          headers.set('Location', authorizationErrorRedirect(request, 'access_denied'));
          return new Response(null, { status: 302, headers });
        }
        const session = await exchangeCode(cfg(env), code, data.verifier);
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

      if (url.pathname === '/') {
        return page(
          'Kakas MCP',
          `<h1>Kakas MCP</h1><p>שרת MCP לקריאה בלבד של הקקסיה.</p><p class="muted">כתובת ה-connector: <code>${escape(url.origin)}/mcp</code></p>`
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
