import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { deobfAll } from '../src/comcigan.js';
import { createCloudAuthHandler } from '../src/cloud_auth.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

test('BDK-R35-06a: comcigan deobfAll handles malformed JSON array cleanly without corrupting output', () => {
  const malformed = 'prefix(function(a,k){var s="";(0,eval)(s);})([not-valid-json],1)suffix';
  const res = deobfAll(malformed);
  assert.equal(typeof res, 'string');
  assert.ok(res.includes('prefix'));
});

test('BDK-R35-06b: cloud_auth rejects malformed non-numeric Content-Length with 400', async () => {
  const req = new Request('https://bodock.753210.xyz/api/cloud/auth/token', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'content-length': '12abc',
    },
    body: JSON.stringify({ code: 'abc' }),
  });
  const handler = createCloudAuthHandler();
  const res = await handler.fetch(req, { GOOGLE_CLIENT_ID: "test-id", GOOGLE_CLIENT_SECRET: "test-secret" });
  assert.equal(res.status, 400);
});

test('BDK-R35-06c: bdm_cloud uses portable TextEncoder instead of Node Buffer.byteLength', () => {
  const src = fs.readFileSync(path.join(__dirname, '../src/bdm_cloud.js'), 'utf8');
  assert.ok(!src.includes('Buffer.byteLength('), 'bdm_cloud.js should not rely on Node Buffer.byteLength');
  assert.ok(src.includes('new TextEncoder().encode(rawContent).byteLength'), 'bdm_cloud.js should use TextEncoder');
});
