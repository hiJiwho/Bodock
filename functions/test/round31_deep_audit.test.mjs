import test from 'node:test';
import assert from 'node:assert/strict';

import { adaptFetchHandler } from '../src/http_adapter.js';
import {
  isAllowedOrigin as isBdmAllowedOrigin,
  createBdmCloudHandler,
  clearBdmCloudRateLimit,
} from '../src/bdm_cloud.js';
import {
  createCloudAuthHandler,
  clearCloudAuthRateLimit,
} from '../src/cloud_auth.js';
import {
  resolveClientKey as resolveComciClientKey,
  deobfAll,
} from '../src/comcigan.js';

test('BDK-R31-04a: http_adapter falls back cleanly on out-of-range Host port (99999)', async () => {
  let seenUrl = '';
  const handler = adaptFetchHandler({ fetch: async (request) => {
    seenUrl = request.url;
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  } });

  let statusCode = 0;
  let body = null;
  const req = {
    method: 'GET',
    originalUrl: '/health',
    headers: { host: 'bodock.753210.xyz:99999' },
    ip: '198.51.100.7',
  };
  const res = {
    headersSent: false,
    setHeader() {},
    status(c) { statusCode = c; return this; },
    json(j) { body = j; return this; },
    send(b) { body = b; return this; },
    end() {},
  };

  await handler(req, res);
  assert.equal(statusCode, 200);
  assert.ok(seenUrl.startsWith('https://bodock.753210.xyz/health'), `unexpected url: ${seenUrl}`);
  assert.ok(body);
});

test('BDK-R31-04b: x-bodock-socket-ip takes precedence over spoofable x-forwarded-for in rate limiters', async () => {
  clearCloudAuthRateLimit();
  clearBdmCloudRateLimit();

  // Comcigan resolveClientKey
  const comciReq = new Request('https://bodock.753210.xyz/api/comcigan/health', {
    headers: {
      'x-bodock-socket-ip': '203.0.113.42',
      'x-forwarded-for': '1.1.1.1, 2.2.2.2',
    },
  });
  assert.equal(resolveComciClientKey(comciReq), '203.0.113.42');

  // cloud_auth rate limit cannot be bypassed by rotating x-forwarded-for
  const authHandler = createCloudAuthHandler(
    async () => new Response(JSON.stringify({ access_token: 'ok' }), { status: 200 }),
    { rateLimit: { maxRequests: 2, windowMs: 60_000 } },
  );
  for (let i = 0; i < 2; i++) {
    const r = await authHandler.fetch(
      new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
        method: 'POST',
        headers: {
          'Origin': 'https://bodock.753210.xyz',
          'Content-Type': 'application/json',
          'x-bodock-socket-ip': '203.0.113.88',
          'x-forwarded-for': `198.51.100.${i + 1}`,
        },
        body: '{}',
      }),
      {},
    );
    assert.notEqual(r.status, 429);
  }
  const blocked = await authHandler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/exchange', {
      method: 'POST',
      headers: {
        'Origin': 'https://bodock.753210.xyz',
        'Content-Type': 'application/json',
        'x-bodock-socket-ip': '203.0.113.88',
        'x-forwarded-for': '198.51.100.99',
      },
      body: '{}',
    }),
    {},
  );
  assert.equal(blocked.status, 429);
});

test('BDK-R31-04c: bdm_cloud validates localhost ports, caps Content-Length, sanitizes appProperties & hides upstreamMessage', async () => {
  assert.equal(isBdmAllowedOrigin('http://localhost:0'), false);
  assert.equal(isBdmAllowedOrigin('http://localhost:70000'), false);
  assert.equal(isBdmAllowedOrigin('http://localhost:8080'), true);

  clearBdmCloudRateLimit();
  const handler = createBdmCloudHandler({
    fetchImpl: async () => new Response(
      JSON.stringify({ error: { message: 'INTERNAL_SECRET_PROJECT_12345', errors: [{ reason: 'forbidden' }] } }),
      { status: 403, headers: { 'Content-Type': 'application/json' } },
    ),
  });

  // Oversized Content-Length rejected with 413 before parsing
  const bigResp = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: {
        Authorization: 'Bearer test-token',
        'Content-Type': 'application/json',
        'Content-Length': '25000000',
      },
      body: '{}',
    }),
    {},
  );
  assert.equal(bigResp.status, 413);

  // __proto__ / constructor key in appProperties rejected
  const protoResp = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: {
        Authorization: 'Bearer test-token',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        name: 'demo.json',
        content: '{}',
        appProperties: { constructor: 'bad' },
      }),
    }),
    {},
  );
  assert.equal(protoResp.status, 400);

  // Upstream 403 does not leak raw upstreamMessage
  const errResp = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'GET',
      headers: { Authorization: 'Bearer test-token' },
    }),
    {},
  );
  assert.equal(errResp.status, 403);
  const errText = await errResp.text();
  assert.ok(!errText.includes('INTERNAL_SECRET_PROJECT_12345'), 'raw upstreamMessage must not leak');
});

test('BDK-R31-04d: comcigan deobfAll short-circuits pathological input without backtracking hang', () => {
  const pathological = '(function(a,k){'.repeat(20_000);
  const start = Date.now();
  const out = deobfAll(pathological);
  const elapsed = Date.now() - start;
  assert.equal(out, pathological);
  assert.ok(elapsed < 500, `deobfAll took too long: ${elapsed}ms`);
});
