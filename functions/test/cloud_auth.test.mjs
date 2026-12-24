import assert from 'node:assert/strict';
import { createCloudAuthHandler, isAllowedOrigin } from '../src/cloud_auth.js';

assert.equal(isAllowedOrigin('https://login.bodock.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://teach.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://bodock.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://evil.example.com'), false);
assert.equal(isAllowedOrigin('https://evil.753210.xyz'), false);

const calls = [];
const mockFetch = async (url, init) => {
  calls.push({ url, body: init.body });
  return new Response(JSON.stringify({ access_token: 'ya29.test', expires_in: 3600 }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
};

const handler = createCloudAuthHandler(mockFetch);
const env = { GOOGLE_CLIENT_ID: 'cid-123', GOOGLE_CLIENT_SECRET: 'csec-456' };

// Health
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/health', {
      headers: { Origin: 'https://login.bodock.753210.xyz' },
    }),
    env
  );
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), 'https://login.bodock.753210.xyz');
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.configured, true);
}

// OPTIONS preflight
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'OPTIONS',
      headers: { Origin: 'https://teach.753210.xyz' },
    }),
    env
  );
  assert.equal(res.status, 204);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), 'https://teach.753210.xyz');
}

// Exchange
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({
        code: 'auth-code-1',
        code_verifier: 'verifier-1',
        redirect_uri: 'https://login.bodock.753210.xyz/',
      }),
    }),
    env
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.access_token, 'ya29.test');
}

// Refresh
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//refresh-xyz' }),
    }),
    env
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.access_token, 'ya29.test');
  assert.equal(calls.length, 2);
}

// Refresh (camelCase refreshToken from DriveWriteService)
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://bodock.753210.xyz' },
      body: JSON.stringify({ refreshToken: '1//refresh-camel' }),
    }),
    env
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.access_token, 'ya29.test');
}

// Missing Origin on sensitive token endpoints -> 403 ORIGIN_REQUIRED (BDK-R4-06)
for (const path of ['/api/auth/token/exchange', '/api/auth/token/refresh', '/token/exchange', '/token/refresh']) {
  const res = await handler.fetch(
    new Request(`https://bodock.753210.xyz${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({}),
    }),
    env
  );
  assert.equal(res.status, 403, `Expected 403 for missing Origin on ${path}`);
  const body = await res.json();
  assert.equal(body.error, 'ORIGIN_REQUIRED');
}

// Missing refresh_token -> 400
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({}),
    }),
    env
  );
  assert.equal(res.status, 400);
}


// Cache-Control: no-store & Pragma: no-cache on token responses (RFC 6749 §5.1)
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//refresh-headers' }),
    }),
    env
  );
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  assert.equal(res.headers.get('Pragma'), 'no-cache');
}

// Non-object JSON body and whitespace-only fields -> 400
for (const payload of ['[]', 'null', '"str"', '{"code":"   ","redirect_uri":"https://login.bodock.753210.xyz/"}']) {
  const path = payload.includes('redirect_uri') ? '/api/auth/token/exchange' : '/api/auth/token/refresh';
  const res = await handler.fetch(
    new Request(`https://bodock.753210.xyz${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: payload,
    }),
    env
  );
  assert.equal(res.status, 400);
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
}

// Upstream network failure -> 502 with CORS & no-store
{
  const failHandler = createCloudAuthHandler(async () => {
    throw new Error('ECONNRESET');
  });
  const res = await failHandler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//r' }),
    }),
    env
  );
  assert.equal(res.status, 502);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), 'https://login.bodock.753210.xyz');
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  const body = await res.json();
  assert.equal(body.ok, false);
  assert.equal(body.error, 'UPSTREAM_ERROR');
}

// Upstream timeout -> 504 with CORS & no-store
{
  const slowHandler = createCloudAuthHandler(
    (_url, init) =>
      new Promise((_resolve, reject) => {
        init.signal.addEventListener('abort', () => {
          const e = new Error('aborted');
          e.name = 'AbortError';
          reject(e);
        });
      }),
    { upstreamTimeoutMs: 25 }
  );
  const res = await slowHandler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://teach.753210.xyz' },
      body: JSON.stringify({ code: 'abc', redirect_uri: 'https://teach.753210.xyz/' }),
    }),
    env
  );
  assert.equal(res.status, 504);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), 'https://teach.753210.xyz');
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  const body = await res.json();
  assert.equal(body.error, 'UPSTREAM_TIMEOUT');
}

// http_adapter: 204 calls res.end() without body, thrown error hides internal message
{
  const { adaptFetchHandler } = await import('../src/http_adapter.js');
  const mockRes204 = {
    statusCode: 0,
    headers: {},
    ended: false,
    sent: null,
    status(c) { this.statusCode = c; return this; },
    setHeader(k, v) { this.headers[k] = v; },
    end() { this.ended = true; },
    send(b) { this.sent = b; },
    json(b) { this.sent = b; },
  };
  const fn204 = adaptFetchHandler({
    async fetch() { return new Response(null, { status: 204 }); },
  });
  await fn204({ method: 'OPTIONS', headers: { host: 'bodock.753210.xyz' }, url: '/api/auth/token/refresh' }, mockRes204);
  assert.equal(mockRes204.statusCode, 204);
  assert.equal(mockRes204.ended, true);
  assert.equal(mockRes204.sent, null);

  const origConsoleError = console.error;
  console.error = () => {};
  try {
    const mockRes500 = {
      statusCode: 0,
      sent: null,
      status(c) { this.statusCode = c; return this; },
      setHeader() {},
      end() {},
      send(b) { this.sent = b; },
      json(b) { this.sent = b; },
    };
    const fn500 = adaptFetchHandler({
      async fetch() { throw new Error('secret-internal-stack'); },
    });
    await fn500({ method: 'GET', headers: { host: 'bodock.753210.xyz' }, url: '/api/auth/health' }, mockRes500);
    assert.equal(mockRes500.statusCode, 500);
    assert.equal(mockRes500.sent.message, 'Internal server error');
  } finally {
    console.error = origConsoleError;
  }
}

// Disallowed or malformed redirect_uri must be rejected with 400 before calling upstream.
{
  let called = false;
  const h = createCloudAuthHandler(async () => {
    called = true;
    return new Response(JSON.stringify({ access_token: 'nope' }), { status: 200 });
  });
  for (const badUri of ['not-a-url', 'https://evil.example/cb', 'http://teach.753210.xyz/']) {
    const res = await h.fetch(
      new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
        body: JSON.stringify({ code: 'abc', redirect_uri: badUri }),
      }),
      { GOOGLE_CLIENT_ID: 'cid' }
    );
    assert.equal(res.status, 400, `Expected 400 for redirect_uri=${badUri}`);
    assert.equal(res.headers.get('Cache-Control'), 'no-store');
    assert.equal(called, false, `Upstream fetch must not run for redirect_uri=${badUri}`);
  }
}

// Upstream !resp.ok must not spread raw upstream JSON or leak internal fields
{
  const upstreamErrorHandler = createCloudAuthHandler(async () =>
    new Response(
      JSON.stringify({
        ok: true,
        error: 'invalid_grant',
        error_description: 'Sensitive upstream internal detail',
        debug_secret: 'should-not-leak',
      }),
      { status: 400, headers: { 'Content-Type': 'application/json' } }
    )
  );
  const res = await upstreamErrorHandler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//bad' }),
    }),
    env
  );
  assert.equal(res.status, 400);
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
  const body = await res.json();
  assert.equal(body.ok, false);
  assert.equal(body.error, 'invalid_grant');
  assert.equal(body.message, 'OAuth token request failed');
  assert.equal('error_description' in body, false);
  assert.equal('debug_secret' in body, false);

  // Non-standard or malformed upstream error strings fall back to UPSTREAM_OAUTH_ERROR
  const weirdErrorHandler = createCloudAuthHandler(async () =>
    new Response(JSON.stringify({ error: 'SQL syntax error at /srv/app' }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    })
  );
  const res2 = await weirdErrorHandler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//bad2' }),
    }),
    env
  );
  assert.equal(res2.status, 500);
  const body2 = await res2.json();
  assert.equal(body2.ok, false);
  assert.equal(body2.error, 'UPSTREAM_OAUTH_ERROR');
}

// Missing GOOGLE_CLIENT_ID must not expose internal environment variable name
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({ refresh_token: '1//r' }),
    }),
    {}
  );
  assert.equal(res.status, 500);
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
  const rawText = await res.text();
  assert.equal(rawText.includes('GOOGLE_CLIENT_ID'), false);
  const body = JSON.parse(rawText);
  assert.equal(body.ok, false);
  assert.equal(body.error, 'SERVER_MISCONFIGURED');
}

// 404 and 405 responses must include Cache-Control: no-store and X-Content-Type-Options: nosniff
{
  const res405 = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'GET',
      headers: { Origin: 'https://login.bodock.753210.xyz' },
    }),
    env
  );
  assert.equal(res405.status, 405);
  assert.equal(res405.headers.get('Cache-Control'), 'no-store');
  assert.equal(res405.headers.get('Pragma'), 'no-cache');
  assert.equal(res405.headers.get('X-Content-Type-Options'), 'nosniff');

  const res404 = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/unknown', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://login.bodock.753210.xyz' },
      body: JSON.stringify({}),
    }),
    env
  );
  assert.equal(res404.status, 404);
  assert.equal(res404.headers.get('Cache-Control'), 'no-store');
  assert.equal(res404.headers.get('Pragma'), 'no-cache');
  assert.equal(res404.headers.get('X-Content-Type-Options'), 'nosniff');
}

// Disallowed Origin must be rejected upfront with 403 before route handling or upstream calls
{
  let called = false;
  const guardedHandler = createCloudAuthHandler(async () => {
    called = true;
    return new Response(JSON.stringify({ access_token: 'nope' }), { status: 200 });
  });
  for (const req of [
    new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://evil.example.com' },
      body: JSON.stringify({ code: 'abc', redirect_uri: 'https://login.bodock.753210.xyz/' }),
    }),
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://evil.example.com' },
      body: JSON.stringify({ refresh_token: '1//r' }),
    }),
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'OPTIONS',
      headers: { Origin: 'https://evil.example.com' },
    }),
    new Request('https://bodock.753210.xyz/api/auth/health', {
      method: 'GET',
      headers: { Origin: 'https://evil.example.com' },
    }),
  ]) {
    const res = await guardedHandler.fetch(req, env);
    assert.equal(res.status, 403, `Expected 403 for disallowed Origin on ${req.method} ${req.url}`);
    assert.equal(res.headers.get('Access-Control-Allow-Origin'), null);
    assert.equal(res.headers.get('Cache-Control'), 'no-store');
    assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
    const body = await res.json();
    assert.equal(body.ok, false);
    assert.equal(body.error, 'ORIGIN_NOT_ALLOWED');
  }
  assert.equal(called, false);
}

console.log('ALL CLOUD AUTH FUNCTION TESTS PASSED');
