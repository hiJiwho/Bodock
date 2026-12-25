import test from 'node:test';
import assert from 'node:assert/strict';

import { deobfAll } from '../src/comcigan.js';
import { createBdmCloudHandler } from '../src/bdm_cloud.js';
import { createCloudAuthHandler } from '../src/cloud_auth.js';

test('BDK-R34-01: deobfAll does not duplicate trailing text after decoded block', () => {
  const input = 'BEFORE (function(a,k){var s="";(0,eval)(s);})([[1,"DECODED"]], 1); AFTER';
  assert.equal(deobfAll(input), 'BEFORE DECODED AFTER');
});

test('BDK-R34-01: deobfAll handles ]] inside JSON string literals and optional semicolon', () => {
  const withBrackets = 'X (function(a,k){var s="";(0,eval)(s);})([[1,"var a = arr[0][0]];"],[1,"ok"]], 5); Y';
  assert.equal(deobfAll(withBrackets), 'X var a = arr[0][0]];ok Y');

  const withoutSemi = 'A (function(a,k){var s="";(0,eval)(s);})([[1,"NOSEMI"]], 2) B';
  assert.equal(deobfAll(withoutSemi), 'A NOSEMI B');
});

test('BDK-R34-07: bdm_cloud rejects negative/malformed Content-Length and oversized chunked upload streams', async () => {
  const handler = createBdmCloudHandler({
    fetchImpl: async () => new Response('{}', { status: 200 }),
  });

  // 1. Negative & non-integer Content-Length headers
  for (const badLen of ['-5', '12.5', '0x10', '1e5', 'NaN']) {
    const badReq = new Request('https://example.com/api/bdm-cloud/files', {
      method: 'POST',
      headers: {
        Authorization: 'Bearer test-token',
        'Content-Type': 'application/json',
        'Content-Length': badLen,
      },
      body: '{}',
    });
    const badRes = await handler.fetch(badReq, {});
    assert.equal(badRes.status, 400, `Expected 400 for Content-Length: ${badLen}`);
  }

  // 2. Oversized chunked stream (no Content-Length) aborts and cancels reader
  let cancelled = false;
  let emitted = 0;
  const bigStream = new ReadableStream({
    pull(controller) {
      if (emitted > 25) {
        controller.close();
        return;
      }
      emitted++;
      controller.enqueue(new Uint8Array(1024 * 1024));
    },
    cancel() {
      cancelled = true;
    },
  });
  const chunkedReq = new Request('https://example.com/api/bdm-cloud/files', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer test-token',
      'Content-Type': 'application/json',
    },
    body: bigStream,
    duplex: 'half',
  });
  const chunkedRes = await handler.fetch(chunkedReq, {});
  assert.equal(chunkedRes.status, 413);
  assert.equal(cancelled, true);
});

test('BDK-R34-07: cloud_auth rejects redirect_uri containing credentials, backslashes, or control chars', async () => {
  const handler = createCloudAuthHandler({
    fetchImpl: async () => new Response('{}', { status: 200 }),
  });
  for (const badUri of [
    'https://user:pass@bodock-login.web.app/callback',
    'https://bodock-login.web.app\\@evil.com/callback',
    'https://bodock-login.web.app/callback\r\nX-Test: 1',
  ]) {
    const req = new Request('https://example.com/api/auth/token/exchange', {
      method: 'POST',
      headers: {
        Origin: 'https://bodock-login.web.app',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        code: 'abc',
        redirect_uri: badUri,
      }),
    });
    const res = await handler.fetch(req, {
      GOOGLE_CLIENT_ID: 'cid',
      GOOGLE_CLIENT_SECRET: 'csec',
      ALLOWED_ORIGINS: 'https://bodock-login.web.app',
    });
    assert.equal(res.status, 400, `Expected 400 for redirect_uri: ${badUri}`);
  }
});
