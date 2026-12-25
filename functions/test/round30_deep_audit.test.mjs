import test from 'node:test';
import assert from 'node:assert/strict';

import bdmCloud from '../src/bdm_cloud.js';
import cloudAuth from '../src/cloud_auth.js';
import comcigan from '../src/comcigan.js';
import { adaptFetchHandler } from '../src/http_adapter.js';

function mockEnv() {
  return {
    GOOGLE_CLIENT_ID: 'test-client-id',
    GOOGLE_CLIENT_SECRET: 'test-client-secret',
    BOARDEST_API_KEY: 'test-api-key',
    GOOGLE_DRIVE_FOLDER_ID: 'folder-123',
    GOOGLE_SERVICE_ACCOUNT_EMAIL: 'sa@example.com',
    GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY: 'invalid-key',
  };
}

test('http_adapter strips spoofed x-bodock-socket-ip and injects socket IP', async () => {
  let seenSocketIp = null;
  const handler = adaptFetchHandler({
    async fetch(request) {
      seenSocketIp = request.headers.get('x-bodock-socket-ip');
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    },
  });

  const req = {
    method: 'GET',
    originalUrl: '/health',
    headers: {
      host: 'bodock.753210.xyz',
      'x-bodock-socket-ip': '1.2.3.4',
    },
    ip: '10.20.30.40',
    socket: { remoteAddress: '10.20.30.40' },
  };
  let statusCode = 0;
  const res = {
    status(code) { statusCode = code; return this; },
    setHeader() { return this; },
    set() { return this; },
    send() { return this; },
    end() { return this; },
  };

  await handler(req, res);
  assert.equal(statusCode, 200);
  assert.equal(seenSocketIp, '10.20.30.40');
});

test('bdm_cloud enforces per-IP rate limiting while exempting /health and OPTIONS', async () => {
  const env = mockEnv();
  const ip = '198.51.100.77';

  const healthRes = await bdmCloud.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/health', {
      headers: { 'x-bodock-socket-ip': ip },
    }),
    env,
  );
  assert.equal(healthRes.status, 200);

  let got429 = false;
  for (let i = 0; i < 125; i++) {
    const r = await bdmCloud.fetch(
      new Request('https://bodock.753210.xyz/api/bdm-cloud/nonexistent', {
        headers: { 'x-bodock-socket-ip': ip },
      }),
      env,
    );
    if (r.status === 429) {
      got429 = true;
      assert.equal(r.headers.get('Cache-Control'), 'no-store');
      assert.ok(Number(r.headers.get('Retry-After')) >= 1);
      const body = await r.json();
      assert.equal(body.error?.code, 'RATE_LIMITED');
      break;
    }
  }
  assert.equal(got429, true, 'bdm_cloud must return 429 after exceeding per-IP limit');
});

test('comcigan validates office/neisCode strictly and sets Cache-Control: no-store on fallback/error', async () => {
  const env = mockEnv();
  const res = await comcigan.fetch(
    new Request('https://bodock.753210.xyz/api/comcigan/by-neis?office=INVALID!!&neisCode=abc', {
      headers: { 'x-bodock-socket-ip': '203.0.113.10' },
    }),
    env,
  );
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
  const body = await res.json();
  assert.equal(body.fallback, true);
});

test('cloud_auth ignores spoofed cf-connecting-ip when x-bodock-socket-ip is present', async () => {
  const env = mockEnv();
  const res = await cloudAuth.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: {
        Origin: 'https://bodock.753210.xyz',
        'Content-Type': 'application/json',
        'cf-connecting-ip': '192.0.2.1',
        'x-bodock-socket-ip': '203.0.113.55',
      },
      body: JSON.stringify({}),
    }),
    env,
  );
  assert.equal(res.status, 400);
  assert.equal(res.headers.get('Cache-Control'), 'no-store');
});
