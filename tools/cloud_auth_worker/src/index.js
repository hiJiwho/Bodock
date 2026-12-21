/**
 * Bo-dock Stateless OAuth PKCE Exchange & Refresh Proxy (Cloudflare Workers Free)
 * Replaces legacy external black-box `boardest-cloud-token.jiwho.workers.dev`.
 *
 * Endpoints:
 *   POST /token/exchange  { code, code_verifier, redirect_uri }
 *   POST /token/refresh   { refresh_token }
 *   GET  /health
 */

const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';

function corsHeaders(origin, env) {
  const allowed = (env.ALLOWED_ORIGINS || 'https://bodock-login.web.app,https://login.bodock.753210.xyz,https://bodock-teacher.web.app,https://teach.753210.xyz,http://localhost')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  const matched = origin && allowed.some((a) => origin === a || origin.startsWith('http://localhost:') || origin.startsWith('http://127.0.0.1:'));
  const headers = {
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization',
    'Vary': 'Origin',
  };
  if (matched) {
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

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const origin = request.headers.get('Origin') || '';
    const cors = corsHeaders(origin, env);

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: cors });
    }

    if (url.pathname === '/health') {
      return json({ ok: true, service: 'bodock-cloud-auth', configured: Boolean(env.GOOGLE_CLIENT_ID) }, 200, cors);
    }

    if (request.method !== 'POST') {
      return json({ ok: false, error: 'Method not allowed' }, 405, cors);
    }

    if (!env.GOOGLE_CLIENT_ID) {
      return json({ ok: false, error: 'Worker missing GOOGLE_CLIENT_ID secret' }, 500, cors);
    }

    let body;
    try {
      body = await request.json();
    } catch {
      return json({ ok: false, error: 'Invalid JSON body' }, 400, cors);
    }

    if (url.pathname === '/token/exchange') {
      const { code, code_verifier, redirect_uri } = body || {};
      if (!code || !redirect_uri) {
        return json({ ok: false, error: 'code and redirect_uri are required' }, 400, cors);
      }
      const params = new URLSearchParams({
        client_id: env.GOOGLE_CLIENT_ID,
        code: String(code),
        redirect_uri: String(redirect_uri),
        grant_type: 'authorization_code',
      });
      if (env.GOOGLE_CLIENT_SECRET) params.set('client_secret', env.GOOGLE_CLIENT_SECRET);
      if (code_verifier) params.set('code_verifier', String(code_verifier));

      const resp = await fetch(GOOGLE_TOKEN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: params.toString(),
      });
      const data = await resp.json().catch(() => ({}));
      return json(resp.ok ? { ok: true, ...data } : { ok: false, ...data }, resp.status, cors);
    }

    if (url.pathname === '/token/refresh') {
      const { refresh_token } = body || {};
      if (!refresh_token) {
        return json({ ok: false, error: 'refresh_token is required' }, 400, cors);
      }
      const params = new URLSearchParams({
        client_id: env.GOOGLE_CLIENT_ID,
        refresh_token: String(refresh_token),
        grant_type: 'refresh_token',
      });
      if (env.GOOGLE_CLIENT_SECRET) params.set('client_secret', env.GOOGLE_CLIENT_SECRET);

      const resp = await fetch(GOOGLE_TOKEN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: params.toString(),
      });
      const data = await resp.json().catch(() => ({}));
      return json(resp.ok ? { ok: true, ...data } : { ok: false, ...data }, resp.status, cors);
    }

    return json({ ok: false, error: 'Not found' }, 404, cors);
  },
};
