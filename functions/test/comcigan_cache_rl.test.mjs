import assert from 'node:assert/strict';
import worker, {
  clearComciSessionCache,
  clearComciDataCache,
  clearComciRateLimit,
  checkComciRateLimit,
  resolveClientKey,
} from '../src/comcigan.js';

const originalFetch = globalThis.fetch;

let passed = 0;
async function runTest(name, fn) {
  await fn();
  passed += 1;
  console.log(`  [PASS] ${name}`);
}

console.log('Running Comcigan cache & rate-limit tests...');

await runTest('TTL data cache avoids repeat upstream POSTs on identical school search', async () => {
  clearComciSessionCache();
  clearComciDataCache();
  clearComciRateLimit();

  let postCalls = 0;
  const bootstrapHtml = [
    "<html><script>window.__HourRequestToken='tok_cache';",
    "url:'./121855';var s7='19767l'+encodeURIComponent(sc);btoa(s7+'_2514');",
    'String.fromCharCode(62,105,43,71,112,96,101,108,93,105,57,118);',
    'var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));',
    '</script></html>',
  ].join('');
  const searchPayload = {
    학교검색: [
      [15816, 'gsSUqA==', 'gI6e+LG/orzs2g==', 'BlgfdEY=', 'Cl0adEQ=', 'ClkedUQ='],
    ],
  };
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      return new Response(bootstrapHtml, { status: 200 });
    }
    postCalls += 1;
    return new Response(JSON.stringify(searchPayload), { status: 200 });
  };
  try {
    const r1 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=캐시테스트중'));
    const r2 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=캐시테스트중'));
    assert.equal(r1.status, 200);
    assert.equal(r2.status, 200);
    assert.equal(postCalls, 1, 'second identical search should hit TTL cache');
  } finally {
    globalThis.fetch = originalFetch;
    clearComciDataCache();
  }
});

await runTest('per-client fixed-window rate limiter enforces 60 req/min and returns HTTP 429', async () => {
  clearComciRateLimit();
  const baseMs = 1_700_000_000_000;
  for (let i = 0; i < 60; i += 1) {
    assert.equal(checkComciRateLimit('client-a', baseMs).allowed, true);
  }
  const blocked = checkComciRateLimit('client-a', baseMs);
  assert.equal(blocked.allowed, false);
  assert.ok(blocked.retryAfter >= 1);
  assert.equal(checkComciRateLimit('client-a', baseMs + 60_001).allowed, true);
  assert.equal(checkComciRateLimit('client-b', baseMs).allowed, true);

  clearComciRateLimit();
  for (let i = 0; i < 60; i += 1) {
    checkComciRateLimit('client-http-test');
  }
  const resp429 = await worker.fetch(
    new Request('https://comcigan.753210.xyz/api/comcigan/search?school=양동중', {
      headers: { 'x-forwarded-for': 'client-http-test' },
    })
  );
  assert.equal(resp429.status, 429);
  assert.ok(Number(resp429.headers.get('Retry-After')) >= 1);
  const body429 = await resp429.json();
  assert.equal(body429.error, 'RATE_LIMITED');
  clearComciRateLimit();
});

await runTest('resolveClientKey ignores cf-connecting-ip, uses last x-forwarded-for entry, and health skips rate limit', async () => {
  const reqSpoofed = new Request('https://comcigan.753210.xyz/api/comcigan/search?school=a', {
    headers: {
      'cf-connecting-ip': 'spoofed-header',
      'x-forwarded-for': 'spoofed-first, proxy-middle, real-edge-client',
    },
  });
  assert.equal(resolveClientKey(reqSpoofed), 'real-edge-client');

  const reqOnlyCf = new Request('https://comcigan.753210.xyz/api/comcigan/search?school=a', {
    headers: { 'cf-connecting-ip': 'spoofed-only' },
  });
  assert.equal(resolveClientKey(reqOnlyCf), 'unknown');

  // Exhaust rate limit for client-health-check, /api/comcigan/health must still return 200
  clearComciRateLimit();
  for (let i = 0; i < 65; i += 1) {
    checkComciRateLimit('client-health-check');
  }
  const healthResp = await worker.fetch(
    new Request('https://comcigan.753210.xyz/api/comcigan/health', {
      headers: { 'x-forwarded-for': 'client-health-check' },
    })
  );
  assert.equal(healthResp.status, 200);
  clearComciRateLimit();
});

console.log(`\nAll ${passed} Comcigan cache & rate-limit tests passed!`);
