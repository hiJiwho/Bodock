import assert from 'node:assert/strict';
import {
  checkComciganProxy,
  evaluateProxyResponse,
} from '../../scripts/check_comcigan_proxy.mjs';

let passed = 0;
async function runTest(name, fn) {
  await fn();
  passed += 1;
  console.log(`  [PASS] ${name}`);
}

console.log('Running Comcigan proxy 404/HTML diagnostic & fallback tests...');

await runTest('evaluateProxyResponse flags HTTP 404 HTML Page not found as degraded', async () => {
  const res = evaluateProxyResponse({
    status: 404,
    contentType: 'text/html; charset=utf-8',
    body: '<!DOCTYPE html><html><head><title>Page not found</title></head><body>Page not found</body></html>',
  });
  assert.equal(res.ok, false);
  assert.equal(res.looksHtml, true);
  assert.equal(res.parsedJson, false);
  assert.match(res.reason, /404/);
});

await runTest('evaluateProxyResponse accepts HTTP 200 valid JSON', async () => {
  const res = evaluateProxyResponse({
    status: 200,
    contentType: 'application/json; charset=utf-8',
    body: JSON.stringify({ ok: true, status: 'healthy' }),
  });
  assert.equal(res.ok, true);
  assert.equal(res.parsedJson, true);
  assert.equal(res.looksHtml, false);
});

await runTest('checkComciganProxy fails cleanly when all endpoints return 404 HTML', async () => {
  const fakeFetch = async () =>
    new Response('<html><body>Page not found</body></html>', {
      status: 404,
      headers: { 'content-type': 'text/html; charset=utf-8' },
    });

  const summary = await checkComciganProxy({
    baseUrl: 'https://bodock.753210.xyz',
    fetchImpl: fakeFetch,
  });
  assert.equal(summary.allOk, false);
  assert.equal(summary.results.length, 4);
  for (const r of summary.results) {
    assert.equal(r.ok, false);
    assert.equal(r.status, 404);
    assert.equal(r.looksHtml, true);
  }
});

await runTest('checkComciganProxy passes when all endpoints return 200 JSON', async () => {
  const fakeFetch = async () =>
    new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });

  const summary = await checkComciganProxy({
    baseUrl: 'https://bodock.753210.xyz',
    fetchImpl: fakeFetch,
  });
  assert.equal(summary.allOk, true);
  assert.equal(summary.results.length, 4);
});

console.log(`All ${passed} Comcigan proxy 404/HTML tests passed!`);
