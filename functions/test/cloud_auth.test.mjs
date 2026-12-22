import assert from 'node:assert/strict';
import { createCloudAuthHandler, isAllowedOrigin } from '../src/cloud_auth.js';

assert.equal(isAllowedOrigin('https://login.bodock.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://teach.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://bodock.753210.xyz'), true);
assert.equal(isAllowedOrigin('https://evil.example.com'), false);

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

// Missing refresh_token -> 400
{
  const res = await handler.fetch(
    new Request('https://bodock.753210.xyz/api/auth/token/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({}),
    }),
    env
  );
  assert.equal(res.status, 400);
}

console.log('ALL CLOUD AUTH FUNCTION TESTS PASSED');
