import assert from 'node:assert/strict';
import { Writable } from 'node:stream';
import { adaptFetchHandler } from '../src/http_adapter.js';

let passed = 0;
async function runTest(name, fn) {
  await fn();
  passed += 1;
  console.log(`  [PASS] ${name}`);
}

function createMockRes() {
  const chunks = [];
  const headers = new Map();
  const res = new Writable({
    write(chunk, _enc, cb) {
      chunks.push(Buffer.from(chunk));
      cb();
    },
  });
  res.statusCode = 200;
  res.headersSent = false;
  res.status = (code) => {
    res.statusCode = code;
    return res;
  };
  res.setHeader = (k, v) => headers.set(String(k).toLowerCase(), v);
  res.getHeader = (k) => headers.get(String(k).toLowerCase());
  res.json = (obj) => {
    chunks.push(Buffer.from(JSON.stringify(obj)));
    res.end();
  };
  res.send = (buf) => {
    chunks.push(Buffer.from(buf));
    res.end();
  };
  res.getBodyText = () => Buffer.concat(chunks).toString('utf8');
  return res;
}

console.log('Running http_adapter.js tests...');

await runTest('streams ReadableStream responses without buffering entire payload via arrayBuffer', async () => {
  const stream = new ReadableStream({
    start(controller) {
      controller.enqueue(new TextEncoder().encode('chunk-1-'));
      controller.enqueue(new TextEncoder().encode('chunk-2'));
      controller.close();
    },
  });
  const handler = {
    async fetch() {
      return new Response(stream, {
        status: 200,
        headers: { 'Content-Type': 'application/octet-stream' },
      });
    },
  };
  const req = { method: 'GET', url: '/test', headers: { host: 'bodock.753210.xyz' } };
  const res = createMockRes();
  await adaptFetchHandler(handler)(req, res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.getHeader('content-type'), 'application/octet-stream');
  assert.equal(res.getBodyText(), 'chunk-1-chunk-2');
});

await runTest('handles 204 No Content and 500 internal errors safely', async () => {
  const handler204 = { async fetch() { return new Response(null, { status: 204 }); } };
  const res204 = createMockRes();
  await adaptFetchHandler(handler204)({ method: 'OPTIONS', url: '/x', headers: {} }, res204);
  assert.equal(res204.statusCode, 204);
  assert.equal(res204.getBodyText(), '');

  const handlerErr = { async fetch() { throw new Error('boom'); } };
  const res500 = createMockRes();
  await adaptFetchHandler(handlerErr)({ method: 'GET', url: '/x', headers: {} }, res500);
  assert.equal(res500.statusCode, 500);
  assert.equal(res500.getHeader('x-content-type-options'), 'nosniff');
  assert.equal(JSON.parse(res500.getBodyText()).error, 'INTERNAL_ERROR');
});

console.log(`\nAll ${passed} http_adapter.js tests passed!`);
