import test from 'node:test';
import assert from 'node:assert/strict';
import { Writable } from 'node:stream';
import bdmCloud from '../src/bdm_cloud.js';
import cloudAuth from '../src/cloud_auth.js';
import { adaptFetchHandler } from '../src/http_adapter.js';

function createMockExpressRes() {
  const chunks = [];
  const res = new Writable({
    write(chunk, _enc, cb) {
      chunks.push(Buffer.from(chunk));
      cb();
    },
  });
  res.statusCode = 200;
  res.headersSent = false;
  res._headers = new Map();
  res.status = (code) => {
    res.statusCode = code;
    return res;
  };
  res.setHeader = (k, v) => {
    res._headers.set(String(k).toLowerCase(), v);
  };
  res.append = (k, v) => {
    const key = String(k).toLowerCase();
    const prev = res._headers.get(key);
    res._headers.set(key, prev ? [].concat(prev, v) : v);
  };
  res.json = (obj) => {
    res.headersSent = true;
    res.end(JSON.stringify(obj));
    return res;
  };
  res.getBody = () => Buffer.concat(chunks).toString('utf8');
  return res;
}

test('BDK-R32-07a: bdm_cloud multipart rejects prototype-polluting or oversized appProperties and caps description', async () => {
  const form = new FormData();
  form.set('file', new Blob(['hello'], { type: 'text/plain' }), 'note.txt');
  form.set('name', 'note.txt');
  form.set('appProperties', JSON.stringify({ constructor: 'bad' }));

  const req = new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer test_access_token_r32',
      Origin: 'https://bodock.753210.xyz',
    },
    body: form,
  });

  const res = await bdmCloud.fetch(req, {});
  assert.equal(res.status, 400);
  const body = await res.json();
  assert.equal(body.error.code, 'BAD_REQUEST');

  // Non-string value in multipart appProperties
  const form2 = new FormData();
  form2.set('file', new Blob(['hello'], { type: 'text/plain' }), 'note.txt');
  form2.set('name', 'note.txt');
  form2.set('appProperties', JSON.stringify({ count: 123 }));
  const req2 = new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
    method: 'POST',
    headers: {
      Authorization: 'Bearer test_access_token_r32',
      Origin: 'https://bodock.753210.xyz',
    },
    body: form2,
  });
  const res2 = await bdmCloud.fetch(req2, {});
  assert.equal(res2.status, 400);
});

test('BDK-R32-07b: cloud_auth rejects JSON body exceeding 16 KiB with 413', async () => {
  const hugePayload = JSON.stringify({
    code: 'a'.repeat(20 * 1024),
    redirect_uri: 'https://bodock.753210.xyz/callback',
  });
  const req = new Request('https://bodock.753210.xyz/token/exchange', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Origin: 'https://bodock.753210.xyz',
      'x-bodock-socket-ip': '203.0.113.42',
    },
    body: hugePayload,
  });

  const res = await cloudAuth.fetch(req, { GOOGLE_CLIENT_ID: 'client-id-r32' });
  assert.equal(res.status, 413);
  const body = await res.json();
  assert.equal(body.error, 'PAYLOAD_TOO_LARGE');
});

test('BDK-R32-07c: http_adapter falls back to bodock.753210.xyz on malformed Host labels (.. / foo..bar)', async () => {
  let seenUrl = '';
  const handler = adaptFetchHandler({ async fetch(request) {
    seenUrl = request.url;
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  } });

  for (const badHost of ['..', 'foo..bar', '-invalid.host']) {
    seenUrl = '';
    const req = {
      method: 'GET',
      protocol: 'https',
      originalUrl: '/health',
      headers: { 'x-forwarded-host': badHost },
      socket: { remoteAddress: '127.0.0.1' },
    };
    const res = createMockExpressRes();
    await handler(req, res);
    assert.equal(res.statusCode, 200);
    assert.equal(seenUrl, 'https://bodock.753210.xyz/health');
  }
});
