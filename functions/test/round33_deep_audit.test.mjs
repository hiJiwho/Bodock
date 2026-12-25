import test from 'node:test';
import assert from 'node:assert/strict';

import cloudAuthWorker from '../src/cloud_auth.js';
import { deobfAll } from '../src/comcigan.js';
import bdmCloudWorker from '../src/bdm_cloud.js';

test('BDK-R33-06a: cloud_auth rejects chunked body exceeding 16 KiB with 413 and cancels stream', async () => {
  let cancelled = false;
  let chunksPulled = 0;
  const stream = new ReadableStream({
    pull(controller) {
      chunksPulled++;
      if (chunksPulled > 100) {
        controller.close();
        return;
      }
      controller.enqueue(new Uint8Array(4096).fill(0x61));
    },
    cancel() {
      cancelled = true;
    },
  });
  const req = new Request('https://bodock.753210.xyz/token/exchange', {
    method: 'POST',
    headers: {
      Origin: 'https://login.bodock.753210.xyz',
      'Content-Type': 'application/json',
      'x-bodock-socket-ip': '203.0.113.55',
    },
    body: stream,
    duplex: 'half',
  });
  const res = await cloudAuthWorker.fetch(req, {
    GOOGLE_CLIENT_ID: 'client-id.apps.googleusercontent.com',
  });
  assert.equal(res.status, 413);
  const body = await res.json();
  assert.equal(body.error, 'PAYLOAD_TOO_LARGE');
  assert.equal(cancelled, true, 'oversized chunked stream must be cancelled early');
  assert.ok(chunksPulled <= 6, `expected early abort, pulled ${chunksPulled} chunks`);
});

test('BDK-R33-06b: comcigan deobfAll runs in linear time on pathological repeated prefixes', () => {
  const payload =
    '(function(a,k){'.repeat(6000) +
    '(0,eval)(s);})([[' +
    'x'.repeat(6000);
  const t0 = performance.now();
  const out = deobfAll(payload);
  const elapsedMs = performance.now() - t0;
  assert.equal(typeof out, 'string');
  assert.ok(elapsedMs < 50, `deobfAll took ${elapsedMs.toFixed(2)}ms (expected < 50ms)`);
});

test('BDK-R33-06c: bdm_cloud enforces UTF-8 byte length on multi-byte uploads before encoding', async () => {
  // 4,000,000 Korean chars = 4M UTF-16 code units (< 10 MiB), but 12,000,000 UTF-8 bytes (> 10 MiB).
  const korean = '가'.repeat(4_000_000);
  const req = new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
    method: 'POST',
    headers: {
      Origin: 'https://bodock.753210.xyz',
      Authorization: 'Bearer test-token-123456',
      'Content-Type': 'application/json',
      'x-bodock-socket-ip': '203.0.113.56',
    },
    body: JSON.stringify({
      name: 'korean_big.txt',
      mimeType: 'text/plain',
      encoding: 'utf8',
      content: korean,
    }),
  });
  const res = await bdmCloudWorker.fetch(req, {});
  assert.equal(res.status, 413);
  const data = await res.json();
  assert.equal(data.error?.code || data.error, 'PAYLOAD_TOO_LARGE');
});
