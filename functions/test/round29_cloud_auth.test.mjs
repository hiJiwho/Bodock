import test from 'node:test';
import assert from 'node:assert/strict';
import {
  createCloudAuthHandler,
  isAllowedOrigin,
  clearCloudAuthRateLimit,
} from '../src/cloud_auth.js';

const env = { GOOGLE_CLIENT_ID: 'cid-123', GOOGLE_CLIENT_SECRET: 'csec-456' };

test('isAllowedOrigin rejects invalid localhost ports and accepts valid ports', () => {
  assert.equal(isAllowedOrigin('http://localhost:0'), false);
  assert.equal(isAllowedOrigin('http://localhost:70000'), false);
  assert.equal(isAllowedOrigin('http://127.0.0.1:65536'), false);
  assert.equal(isAllowedOrigin('http://localhost:8080'), true);
  assert.equal(isAllowedOrigin('http://127.0.0.1:5173'), true);
  assert.equal(isAllowedOrigin('https://login.bodock.753210.xyz'), true);
});

test('cloudAuthHandler rejects Origin / redirect_uri origin mismatch with 403', async () => {
  clearCloudAuthRateLimit();
  const handler = createCloudAuthHandler(async () => {
    throw new Error('fetch should not be called on origin mismatch');
  });

  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Origin: 'https://bodock.753210.xyz',
        'CF-Connecting-IP': '198.51.100.10',
      },
      body: JSON.stringify({
        code: 'abc',
        code_verifier: 'verifier-1',
        redirect_uri: 'https://login.bodock.753210.xyz/',
      }),
    }),
    env
  );

  assert.equal(res.status, 403);
  const body = await res.json();
  assert.equal(body.error, 'ORIGIN_REDIRECT_MISMATCH');
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
});

test('cloudAuthHandler enforces per-IP rate limit with 429 and Retry-After', async () => {
  clearCloudAuthRateLimit();
  const handler = createCloudAuthHandler(async () =>
    new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    })
  );

  let lastRes;
  for (let i = 0; i < 61; i += 1) {
    lastRes = await handler.fetch(
      new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Origin: 'https://login.bodock.753210.xyz',
          'CF-Connecting-IP': '203.0.113.42',
        },
        body: JSON.stringify({ refresh_token: 'ref-1' }),
      }),
      env
    );
    if (i < 60) {
      assert.equal(lastRes.status, 200);
    }
  }
  assert.equal(lastRes.status, 429);
  const body = await lastRes.json();
  assert.equal(body.error, 'RATE_LIMITED');
  assert.ok(Number(lastRes.headers.get('Retry-After')) >= 1);
  assert.equal(lastRes.headers.get('Cache-Control'), 'no-store');
  clearCloudAuthRateLimit();
});
