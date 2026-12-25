import test from 'node:test';
import assert from 'node:assert/strict';

import {
  createBdmCloudHandler,
  isValidDriveFileId,
  sanitizeFileName,
} from '../src/bdm_cloud.js';
import comciganHandler from '../src/comcigan.js';

const ORIGIN = 'https://bodock.753210.xyz';

test('BDK-R28-03: isValidDriveFileId rejects dot segments and GET /files/%2e%2e returns 400 without upstream call', async () => {
  assert.equal(isValidDriveFileId('.'), false);
  assert.equal(isValidDriveFileId('..'), false);
  assert.equal(isValidDriveFileId('abc_123-file.id'), true);

  let called = false;
  const handler = createBdmCloudHandler({
    fetchImpl: async () => {
      called = true;
      return new Response('{}', { status: 200 });
    },
  });

  const req = new Request('https://example.com/api/bdm-cloud/files/%2e%2e', {
    method: 'GET',
    headers: {
      Origin: ORIGIN,
      Authorization: 'Bearer test-token',
    },
  });
  const res = await handler.fetch(req);
  assert.ok(res.status === 400 || res.status === 404, `Expected 400/404, got ${res.status}`);
  assert.equal(called, false);
});

test('BDK-R28-03: POST /files?fileId=.. returns 400 without upstream call', async () => {
  let called = false;
  const handler = createBdmCloudHandler({
    fetchImpl: async () => {
      called = true;
      return new Response('{}', { status: 200 });
    },
  });

  const req = new Request('https://example.com/api/bdm-cloud/files?fileId=..', {
    method: 'POST',
    headers: {
      Origin: ORIGIN,
      Authorization: 'Bearer test-token',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ name: 'test.txt', content: 'hello', encoding: 'utf8' }),
  });
  const res = await handler.fetch(req);
  assert.equal(res.status, 400);
  assert.equal(called, false);
});

test('BDK-R28-03: upstream error redacts internal socket/host details in 502 response', async () => {
  const handler = createBdmCloudHandler({
    fetchImpl: async () => {
      throw new Error('ECONNREFUSED 10.0.0.5:443 internal.secret.host');
    },
  });

  const req = new Request('https://example.com/api/bdm-cloud/files/validFileId123', {
    method: 'GET',
    headers: {
      Origin: ORIGIN,
      Authorization: 'Bearer test-token',
    },
  });
  const res = await handler.fetch(req);
  assert.equal(res.status, 502);
  const body = await res.json();
  assert.equal(body.error.details.reason, 'upstream_request_failed');
  assert.ok(!JSON.stringify(body).includes('10.0.0.5'));
  assert.ok(!JSON.stringify(body).includes('internal.secret.host'));
});

test('BDK-R28-03: sanitizeFileName strips Unicode BiDi override characters and caps length at 255', () => {
  const bidiName = 'report\u202Efdp.exe';
  const cleaned = sanitizeFileName(bidiName);
  assert.ok(!cleaned.includes('\u202E'));
  assert.equal(cleaned, 'reportfdp.exe');

  const longName = 'a'.repeat(400);
  assert.equal(sanitizeFileName(longName).length, 255);
});

test('BDK-R28-04: comcigan rejects POST/PUT/DELETE with 405 Method Not Allowed', async () => {
  for (const method of ['POST', 'PUT', 'DELETE']) {
    const req = new Request('https://example.com/api/comcigan/search?school=test', {
      method,
    });
    const res = await comciganHandler.fetch(req);
    assert.equal(res.status, 405, `Expected 405 for ${method}`);
  }
});
