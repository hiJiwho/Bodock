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
const ALLOWED_STATIC_ORIGINS = new Set([
  'https://bodock.753210.xyz',
  'https://fast.bodock.753210.xyz',
  'https://login.bodock.753210.xyz',
  'https://teach.753210.xyz',
  'https://bdo.753210.xyz',
  'https://bdm.753210.xyz',
  'https://clouddock.753210.xyz',
  'https://codock.753210.xyz',
  'https://edit.codock.753210.xyz',
  'https://bodock-login.web.app',
  'https://bodock-teacher.web.app',
  'https://bodock.web.app',
]);
const LOCAL_ORIGIN_RE = /^http:\/\/(localhost|127\.0\.0\.1)(?::(\d{1,5}))?$/i;

const DEFAULT_RATE_LIMIT_WINDOW_MS = 60 * 1000;
const DEFAULT_RATE_LIMIT_MAX = 60;
const MAX_RATE_LIMIT_CLIENTS = 1000;
const rateLimitBuckets = new Map();

export function clearCloudAuthRateLimit() {
  rateLimitBuckets.clear();
}

function resolveClientKey(request) {
  const socketIp = (request.headers?.get?.('x-bodock-socket-ip') || '').trim();
  if (socketIp) return socketIp.slice(0, 128);
  const xff = (request.headers?.get?.('x-forwarded-for') || '').trim();
  if (xff) {
    const parts = xff.split(',').map((s) => s.trim()).filter(Boolean);
    if (parts.length > 0) return parts[parts.length - 1].slice(0, 128);
  }
  return 'unknown';
}

function checkCloudAuthRateLimit(clientKey, nowMs, { windowMs = DEFAULT_RATE_LIMIT_WINDOW_MS, maxRequests = DEFAULT_RATE_LIMIT_MAX } = {}) {
  if (maxRequests <= 0) return { allowed: true, retryAfterSec: 0 };
  const key = String(clientKey || 'unknown').slice(0, 128);
  let bucket = rateLimitBuckets.get(key);
  if (bucket && nowMs < bucket.resetAt) {
    // Refresh insertion order for active clients (LRU) without triggering eviction.
    rateLimitBuckets.delete(key);
    rateLimitBuckets.set(key, bucket);
  } else {
    if (bucket) rateLimitBuckets.delete(key);
    if (rateLimitBuckets.size >= MAX_RATE_LIMIT_CLIENTS) {
      for (const [k, b] of rateLimitBuckets.entries()) {
        if (nowMs >= b.resetAt) rateLimitBuckets.delete(k);
      }
      if (rateLimitBuckets.size >= MAX_RATE_LIMIT_CLIENTS) {
        const oldestKey = rateLimitBuckets.keys().next().value;
        if (oldestKey !== undefined) rateLimitBuckets.delete(oldestKey);
      }
    }
    bucket = { count: 0, resetAt: nowMs + windowMs };
    rateLimitBuckets.set(key, bucket);
  }
  bucket.count += 1;
  if (bucket.count > maxRequests) {
    const retryAfterSec = Math.max(1, Math.ceil((bucket.resetAt - nowMs) / 1000));
    return { allowed: false, retryAfterSec };
  }
  return { allowed: true, retryAfterSec: 0 };
}

function isValidLocalOrigin(normalized) {
  const m = LOCAL_ORIGIN_RE.exec(normalized);
  if (!m) return false;
  if (!m[2]) return true;
  const port = Number(m[2]);
  return Number.isInteger(port) && port >= 1 && port <= 65535;
}

const SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
};

const NO_STORE_HEADERS = {
  'Cache-Control': 'no-store',
  'Pragma': 'no-cache',
  ...SECURITY_HEADERS,
};

const SAFE_OAUTH_ERROR_RE = /^[a-z0-9_.-]{1,64}$/i;

export function isAllowedOrigin(origin, env = {}) {
  if (!origin || typeof origin !== 'string') return false;
  const normalized = origin.trim().toLowerCase();
  if (ALLOWED_STATIC_ORIGINS.has(normalized) || isValidLocalOrigin(normalized)) return true;
  const extra = (env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  return extra.includes(normalized);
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
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...SECURITY_HEADERS,
      ...headers,
    },
  });
}

function safeUpstreamErrorCode(rawError) {
  const code = nonEmptyString(rawError);
  if (code && SAFE_OAUTH_ERROR_RE.test(code)) {
    return code;
  }
  return 'UPSTREAM_OAUTH_ERROR';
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
    if (resp.ok) {
      const payload = data && typeof data === 'object' && !Array.isArray(data) ? data : {};
      return json({ ...payload, ok: true }, resp.status, headers);
    }
    return json(
      {
        ok: false,
        error: safeUpstreamErrorCode(data && typeof data === 'object' ? data.error : ''),
        message: 'OAuth token request failed',
      },
      resp.status,
      headers
    );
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
  const rateLimitCfg = options.rateLimit || {};
  const nowFn = typeof options.now === 'function' ? options.now : Date.now;

  return {
    async fetch(request, env = {}) {
      const url = new URL(request.url);
      const origin = (request.headers.get('Origin') || '').trim();
      const cors = corsHeaders(origin, env);
      const tokenHeaders = { ...cors, ...NO_STORE_HEADERS };

      if (origin && !isAllowedOrigin(origin, env)) {
        return json(
          { ok: false, error: 'ORIGIN_NOT_ALLOWED', message: 'Origin is not allowed' },
          403,
          tokenHeaders
        );
      }

      if (request.method === 'OPTIONS') {
        return new Response(null, { status: 204, headers: { ...cors, ...SECURITY_HEADERS } });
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
        return json({ ok: false, error: 'Method not allowed' }, 405, tokenHeaders);
      }

      const isTokenEndpoint =
        path === '/token/exchange' ||
        path === '/api/auth/token/exchange' ||
        path === '/token/refresh' ||
        path === '/api/auth/token/refresh';
      if (isTokenEndpoint && !origin) {
        return json(
          { ok: false, error: 'ORIGIN_REQUIRED', message: 'Origin header is required' },
          403,
          tokenHeaders
        );
      }
      if (isTokenEndpoint) {
        const rl = checkCloudAuthRateLimit(resolveClientKey(request), nowFn(), rateLimitCfg);
        if (!rl.allowed) {
          return json(
            { ok: false, error: 'RATE_LIMITED', message: 'Too many authentication requests' },
            429,
            { ...tokenHeaders, 'Retry-After': String(rl.retryAfterSec) }
          );
        }
      }

      if (!env.GOOGLE_CLIENT_ID) {
        return json(
          { ok: false, error: 'SERVER_MISCONFIGURED', message: 'OAuth service is not configured' },
          500,
          tokenHeaders
        );
      }

      const MAX_AUTH_BODY_BYTES = 16 * 1024;
      const rawContentLen = (request.headers.get('content-length') || '').trim();
      if (rawContentLen && !/^\d+$/.test(rawContentLen)) {
        return json({ ok: false, error: 'BAD_REQUEST' }, 400, tokenHeaders);
      }
      const declaredLen = rawContentLen ? Number(rawContentLen) : 0;
      if (Number.isFinite(declaredLen) && declaredLen > MAX_AUTH_BODY_BYTES) {
        return json({ ok: false, error: 'PAYLOAD_TOO_LARGE' }, 413, tokenHeaders);
      }
      let rawText;
      try {
        if (request.body && typeof request.body.getReader === 'function') {
          const reader = request.body.getReader();
          const chunks = [];
          let totalBytes = 0;
          try {
            while (true) {
              const { done, value } = await reader.read();
              if (done) break;
              if (!value) continue;
              const u8 = value instanceof Uint8Array ? value : new Uint8Array(value);
              totalBytes += u8.byteLength;
              if (totalBytes > MAX_AUTH_BODY_BYTES) {
                await reader.cancel().catch(() => {});
                return json({ ok: false, error: 'PAYLOAD_TOO_LARGE' }, 413, tokenHeaders);
              }
              chunks.push(u8);
            }
          } finally {
            try { reader.releaseLock(); } catch {}
          }
          const combined = new Uint8Array(totalBytes);
          let offset = 0;
          for (const chunk of chunks) {
            combined.set(chunk, offset);
            offset += chunk.byteLength;
          }
          rawText = new TextDecoder('utf-8').decode(combined);
        } else {
          rawText = await request.text();
          if (new TextEncoder().encode(rawText).byteLength > MAX_AUTH_BODY_BYTES) {
            return json({ ok: false, error: 'PAYLOAD_TOO_LARGE' }, 413, tokenHeaders);
          }
        }
      } catch {
        return json({ ok: false, error: 'Invalid JSON body' }, 400, tokenHeaders);
      }
      let body;
      try {
        body = JSON.parse(rawText);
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
        if (/[\x00-\x1F\x7F\\]/.test(redirect_uri)) {
          return json({ ok: false, error: 'redirect_uri must be a valid URL' }, 400, tokenHeaders);
        }
        let redirectOrigin = '';
        try {
          const parsedRedirect = new URL(redirect_uri);
          if (parsedRedirect.username || parsedRedirect.password) {
            return json({ ok: false, error: 'redirect_uri must not contain credentials' }, 400, tokenHeaders);
          }
          redirectOrigin = parsedRedirect.origin;
        } catch {
          return json({ ok: false, error: 'redirect_uri must be a valid URL' }, 400, tokenHeaders);
        }
        if (!isAllowedOrigin(redirectOrigin, env)) {
          return json({ ok: false, error: 'redirect_uri origin is not allowed' }, 400, tokenHeaders);
        }
        if (origin.trim().toLowerCase() !== redirectOrigin.trim().toLowerCase()) {
          return json(
            { ok: false, error: 'ORIGIN_REDIRECT_MISMATCH', message: 'Origin must match redirect_uri origin' },
            403,
            tokenHeaders
          );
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

      return json({ ok: false, error: 'Not found' }, 404, tokenHeaders);
    },
  };
}

export default createCloudAuthHandler();
