/**
 * Bo-dock Stateless OAuth PKCE Exchange & Refresh Proxy (Firebase Functions v2)
 *
 * Endpoints:
 *   POST /api/auth/token/exchange (and /token/exchange)  { code, code_verifier, redirect_uri }
 *   POST /api/auth/token/refresh  (and /token/refresh)   { refresh_token }
 *   GET  /api/auth/health         (and /health)
 */

const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
const DEFAULT_UPSTREAM_TIMEOUT_MS = 10000;
const XYZ_ORIGIN_RE = /^https:\/\/([a-z0-9-]+\.)*753210\.xyz$/i;
const LOCAL_ORIGIN_RE = /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/i;

const NO_STORE_HEADERS = {
  'Cache-Control': 'no-store',
  'Pragma': 'no-cache',
};

export function isAllowedOrigin(origin, env = {}) {
  if (!origin) return false;
  if (XYZ_ORIGIN_RE.test(origin) || LOCAL_ORIGIN_RE.test(origin)) return true;
  const extra = (env.ALLOWED_ORIGINS || 'https://bodock-login.web.app,https://bodock-teacher.web.app,https://bodock.web.app')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  return extra.includes(origin);
}

function corsHeaders(origin, env) {
  const headers = {
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization',
    'Vary': 'Origin',
  };
  if (isAllowedOrigin(origin, env)) {
    headers['Access-Control-Allow-Origin'] = origin;
  }
  return headers;
}

function json(data, status = 200, headers = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', ...headers },
  });
}

function nonEmptyString(value) {
  if (typeof value !== 'string') return '';
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : '';
}

async function postGoogleToken(fetchImpl, params, timeoutMs, headers) {
  const controller = typeof AbortController === 'function' ? new AbortController() : null;
  const timer = controller
    ? setTimeout(() => controller.abort(), timeoutMs)
    : null;
  try {
    const resp = await fetchImpl(GOOGLE_TOKEN_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: params.toString(),
      ...(controller ? { signal: controller.signal } : {}),
    });
    const data = await resp.json().catch(() => ({}));
    return json(resp.ok ? { ok: true, ...data } : { ok: false, ...data }, resp.status, headers);
  } catch (err) {
    const isTimeout = err && (err.name === 'AbortError' || err.code === 'ABORT_ERR');
    return json(
      {
        ok: false,
        error: isTimeout ? 'UPSTREAM_TIMEOUT' : 'UPSTREAM_ERROR',
        message: isTimeout ? 'OAuth token server timed out' : 'Failed to reach OAuth token server',
      },
      isTimeout ? 504 : 502,
      headers
    );
  } finally {
    if (timer !== null) clearTimeout(timer);
  }
}

export function createCloudAuthHandler(fetchImpl = fetch, options = {}) {
  const timeoutMs =
    typeof options.upstreamTimeoutMs === 'number' && options.upstreamTimeoutMs > 0
      ? options.upstreamTimeoutMs
      : DEFAULT_UPSTREAM_TIMEOUT_MS;

  return {
    async fetch(request, env = {}) {
      const url = new URL(request.url);
      const origin = request.headers.get('Origin') || '';
      const cors = corsHeaders(origin, env);
      const tokenHeaders = { ...cors, ...NO_STORE_HEADERS };

      if (request.method === 'OPTIONS') {
        return new Response(null, { status: 204, headers: cors });
      }

      const path = url.pathname.replace(/\/+$/, '') || '/';

      if (path === '/health' || path === '/api/auth/health') {
        return json(
          {
            ok: true,
            service: 'bodock-cloud-auth',
            runtime: 'firebase-functions',
            configured: Boolean(env.GOOGLE_CLIENT_ID),
          },
          200,
          cors
        );
      }

      if (request.method !== 'POST') {
        return json({ ok: false, error: 'Method not allowed' }, 405, cors);
      }

      if (!env.GOOGLE_CLIENT_ID) {
        return json({ ok: false, error: 'Function missing GOOGLE_CLIENT_ID secret' }, 500, tokenHeaders);
      }

      let body;
      try {
        body = await request.json();
      } catch {
        return json({ ok: false, error: 'Invalid JSON body' }, 400, tokenHeaders);
      }

      if (!body || typeof body !== 'object' || Array.isArray(body)) {
        return json({ ok: false, error: 'JSON body must be an object' }, 400, tokenHeaders);
      }

      if (path === '/token/exchange' || path === '/api/auth/token/exchange') {
        const code = nonEmptyString(body.code);
        const redirect_uri = nonEmptyString(body.redirect_uri);
        const code_verifier = nonEmptyString(body.code_verifier);
        if (!code || !redirect_uri) {
          return json({ ok: false, error: 'code and redirect_uri are required' }, 400, tokenHeaders);
        }
        let redirectOrigin = '';
        try {
          redirectOrigin = new URL(redirect_uri).origin;
        } catch {
          return json({ ok: false, error: 'redirect_uri must be a valid URL' }, 400, tokenHeaders);
        }
        if (!isAllowedOrigin(redirectOrigin, env)) {
          return json({ ok: false, error: 'redirect_uri origin is not allowed' }, 400, tokenHeaders);
        }
        const params = new URLSearchParams({
          client_id: env.GOOGLE_CLIENT_ID,
          code,
          redirect_uri,
          grant_type: 'authorization_code',
        });
        if (env.GOOGLE_CLIENT_SECRET) params.set('client_secret', env.GOOGLE_CLIENT_SECRET);
        if (code_verifier) params.set('code_verifier', code_verifier);

        return postGoogleToken(fetchImpl, params, timeoutMs, tokenHeaders);
      }

      if (path === '/token/refresh' || path === '/api/auth/token/refresh') {
        const refresh_token = nonEmptyString(body.refresh_token) || nonEmptyString(body.refreshToken);
        if (!refresh_token) {
          return json({ ok: false, error: 'refresh_token is required' }, 400, tokenHeaders);
        }
        const params = new URLSearchParams({
          client_id: env.GOOGLE_CLIENT_ID,
          refresh_token,
          grant_type: 'refresh_token',
        });
        if (env.GOOGLE_CLIENT_SECRET) params.set('client_secret', env.GOOGLE_CLIENT_SECRET);

        return postGoogleToken(fetchImpl, params, timeoutMs, tokenHeaders);
      }

      return json({ ok: false, error: 'Not found' }, 404, cors);
    },
  };
}

export default createCloudAuthHandler();
