import assert from 'node:assert/strict';
import worker, {
  API_VERSION,
  MAX_UPLOAD_BYTES,
  isAllowedOrigin,
  buildCorsHeaders,
  extractBearerToken,
  isValidTbpUrl,
  parseTbpDescriptor,
  classifyAndEnrichFile,
  decodeBase64ToBytes,
  createBdmCloudHandler,
  buildContentDisposition,
  deduplicateFilesByLatest,
  parseRetryAfterSeconds,
  sanitizeFileName,
  sanitizeMimeType,
} from '../src/bdm_cloud.js';

let passed = 0;
async function runTest(name, fn) {
  await fn();
  passed++;
  console.log(`  [PASS] ${name}`);
}

console.log('Running BDM Cloud Worker unit tests...');

// 1. CORS & Origin policy tests
await runTest('isAllowedOrigin permits official domains and local dev origins, rejects untrusted origins', () => {
  assert.equal(isAllowedOrigin('https://bodock.web.app'), true);
  assert.equal(isAllowedOrigin('https://bodock-by-jiwho.web.app'), true);
  assert.equal(isAllowedOrigin('https://clouddock.753210.xyz'), true);
  assert.equal(isAllowedOrigin('https://bodock-class-753210.web.app'), true);
  assert.equal(isAllowedOrigin('https://edit.codock.753210.xyz'), true);
  assert.equal(isAllowedOrigin('http://localhost:3000'), true);
  assert.equal(isAllowedOrigin('http://127.0.0.1:8080'), true);
  assert.equal(isAllowedOrigin('http://127.0.0.2:4173'), true);
  assert.equal(isAllowedOrigin('https://evil.example.com'), false);
  assert.equal(isAllowedOrigin('https://bodock.web.app.evil.com'), false);
  assert.equal(isAllowedOrigin(''), false);

  // Env override support
  assert.equal(
    isAllowedOrigin('https://custom.school.kr', { ALLOWED_ORIGINS: 'https://custom.school.kr' }),
    true
  );
  assert.equal(
    isAllowedOrigin('https://bodock.web.app', { ALLOWED_ORIGINS: 'https://custom.school.kr' }),
    false
  );
});

await runTest('OPTIONS preflight returns 204 with exact CORS headers for allowed origin and omits ACAO for disallowed', async () => {
  const allowedReq = new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
    method: 'OPTIONS',
    headers: {
      Origin: 'https://bodock.web.app',
      'Access-Control-Request-Method': 'POST',
      'Access-Control-Request-Headers': 'Authorization, Content-Type',
    },
  });
  const allowedResp = await worker.fetch(allowedReq);
  assert.equal(allowedResp.status, 204);
  assert.equal(allowedResp.headers.get('Access-Control-Allow-Origin'), 'https://bodock.web.app');
  assert.equal(allowedResp.headers.get('Access-Control-Allow-Methods'), 'GET, POST, OPTIONS');
  assert.ok(allowedResp.headers.get('Access-Control-Allow-Headers').includes('Authorization'));
  assert.equal(allowedResp.headers.get('Vary'), 'Origin');

  const blockedReq = new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
    method: 'OPTIONS',
    headers: { Origin: 'https://untrusted.example.org' },
  });
  const blockedResp = await worker.fetch(blockedReq);
  assert.equal(blockedResp.status, 204);
  assert.equal(blockedResp.headers.get('Access-Control-Allow-Origin'), null);
  assert.equal(blockedResp.headers.get('Vary'), 'Origin');
});

// 2. Health & Auth checks
await runTest('GET /health and /api/bdm-cloud/health return service metadata without auth', async () => {
  const r1 = await worker.fetch(new Request('https://cloud.bodock.753210.xyz/health'));
  assert.equal(r1.status, 200);
  const b1 = await r1.json();
  assert.equal(b1.ok, true);
  assert.equal(b1.service, 'bodock-bdm-cloud-api');
  assert.equal(b1.version, API_VERSION);

  const r2 = await worker.fetch(new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/health'));
  assert.equal(r2.status, 200);
});

await runTest('Missing or malformed Authorization header returns standard 401 UNAUTHORIZED JSON', async () => {
  const noAuth = await worker.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      headers: { Origin: 'http://127.0.0.2:8080' },
    })
  );
  assert.equal(noAuth.status, 401);
  assert.equal(noAuth.headers.get('Access-Control-Allow-Origin'), 'http://127.0.0.2:8080');
  const body = await noAuth.json();
  assert.equal(body.ok, false);
  assert.equal(body.error.code, 'UNAUTHORIZED');
  assert.equal(body.error.status, 401);

  const badAuth = await worker.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      headers: { Authorization: 'Basic dXNlcjpwYXNz' },
    })
  );
  assert.equal(badAuth.status, 401);
  assert.equal(extractBearerToken(new Request('https://x.test', { headers: { Authorization: 'Bearer tok_123' } })), 'tok_123');
});

// 3. Metadata classification (.web.BDM, .flutter.BDM, .tbp, documents)
await runTest('classifyAndEnrichFile parses .web.BDM, .flutter.BDM, .tbp, and document metadata', () => {
  const webBdm = classifyAndEnrichFile({
    id: 'f_web_1',
    name: 'quiz-timer.web.BDM',
    mimeType: 'application/octet-stream',
    size: '4096',
    appProperties: { version: '1.2.0', tier: 'third' },
  });
  assert.equal(webBdm.kind, 'bdm-web');
  assert.equal(webBdm.size, 4096);
  assert.deepEqual(webBdm.bdmMeta, {
    packageKind: 'web',
    extension: '.web.BDM',
    tier: 'third',
    moduleId: 'quiz-timer',
    version: '1.2.0',
  });

  const flutterBdm = classifyAndEnrichFile({
    id: 'f_flt_1',
    name: 'seat-picker.flutter.BDM',
    mimeType: 'application/octet-stream',
    appProperties: { version: '0.9.7', tier: 'first' },
  });
  assert.equal(flutterBdm.kind, 'bdm-flutter');
  assert.equal(flutterBdm.bdmMeta.packageKind, 'flutter');
  assert.equal(flutterBdm.bdmMeta.tier, 'first');

  const tbpFile = classifyAndEnrichFile({
    id: 'f_tbp_1',
    name: '중학_수학_1.tbp',
    mimeType: 'application/vnd.bodock.tbp',
    description: JSON.stringify({
      schema: 'bodock.tbp.v1',
      title: '중학 수학 1',
      url: 'https://textbook.example.edu/math1',
      pageTurnMode: 'double',
    }),
  });
  assert.equal(tbpFile.kind, 'tbp');
  assert.equal(tbpFile.tbpUrl, 'https://textbook.example.edu/math1');
  assert.equal(tbpFile.tbp.pageTurnMode, 'double');

  assert.equal(isValidTbpUrl('https://textbook.example.edu/math1'), true);
  assert.equal(isValidTbpUrl('javascript:alert(1)'), false);
  assert.equal(parseTbpDescriptor('not-a-url')?.url ?? null, null);
});

// 4. GET /api/bdm-cloud/files with mock Drive fetch
await runTest('GET /api/bdm-cloud/files lists appDataFolder files, filters by kind, and passes Bearer token', async () => {
  const calls = [];
  const handler = createBdmCloudHandler({
    fetchImpl: async (url, init) => {
      calls.push({ url: String(url), init });
      return new Response(
        JSON.stringify({
          nextPageToken: 'next_page_2',
          files: [
            {
              id: 'drive_tbp_1',
              name: '과학_실험.tbp',
              mimeType: 'application/vnd.bodock.tbp',
              size: '128',
              modifiedTime: '2026-12-20T08:00:00Z',
              description: 'https://ebook.example.edu/sci',
            },
            {
              id: 'drive_bdm_1',
              name: 'flashcard.web.BDM',
              mimeType: 'application/octet-stream',
              size: '20480',
              modifiedTime: '2026-12-20T07:00:00Z',
              appProperties: { version: '2.0.0' },
            },
            {
              id: 'drive_pdf_1',
              name: '수업자료.pdf',
              mimeType: 'application/pdf',
              size: '102400',
              modifiedTime: '2026-12-20T06:00:00Z',
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } }
      );
    },
  });

  const resp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files?pageSize=20&q=자료', {
      headers: { Authorization: 'Bearer teacher_oauth_tok', Origin: 'https://bodock-teacher.web.app' },
    })
  );
  assert.equal(resp.status, 200);
  assert.equal(resp.headers.get('Access-Control-Allow-Origin'), 'https://bodock-teacher.web.app');
  const body = await resp.json();
  assert.equal(body.ok, true);
  assert.equal(body.space, 'appDataFolder');
  assert.equal(body.count, 3);
  assert.equal(body.nextPageToken, 'next_page_2');
  assert.equal(body.files[0].tbpUrl, 'https://ebook.example.edu/sci');
  assert.equal(body.files[1].bdmMeta.moduleId, 'flashcard');
  assert.equal(body.files[2].kind, 'document');
  assert.ok(calls[0].url.includes('spaces=appDataFolder'));
  assert.equal(calls[0].init.headers.Authorization, 'Bearer teacher_oauth_tok');

  // Kind filter test
  const bdmOnly = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files?kind=bdm', {
      headers: { Authorization: 'Bearer teacher_oauth_tok' },
    })
  );
  const bdmBody = await bdmOnly.json();
  assert.equal(bdmBody.count, 1);
  assert.equal(bdmBody.files[0].id, 'drive_bdm_1');
});

// 5. GET /api/bdm-cloud/files/:id (meta & media download)
await runTest('GET /api/bdm-cloud/files/:id supports meta JSON and alt=media binary download', async () => {
  const handler = createBdmCloudHandler({
    fetchImpl: async (url) => {
      const u = String(url);
      if (u.includes('alt=media')) {
        return new Response('PDF_BINARY_BYTES', {
          status: 200,
          headers: { 'Content-Type': 'application/pdf' },
        });
      }
      return new Response(
        JSON.stringify({
          id: 'file_abc_123',
          name: '단원평가.pdf',
          mimeType: 'application/pdf',
          size: '16',
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } }
      );
    },
  });

  const metaResp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files/file_abc_123', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(metaResp.status, 200);
  const metaBody = await metaResp.json();
  assert.equal(metaBody.ok, true);
  assert.equal(metaBody.file.id, 'file_abc_123');
  assert.equal(metaBody.file.kind, 'document');

  const dlResp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files/file_abc_123?alt=media&download=1&filename=exam.pdf', {
      headers: { Authorization: 'Bearer tok', Origin: 'https://bodock.web.app' },
    })
  );
  assert.equal(dlResp.status, 200);
  assert.equal(dlResp.headers.get('Content-Type'), 'application/pdf');
  assert.equal(dlResp.headers.get('Content-Disposition'), 'attachment; filename="exam.pdf"');
  assert.equal(dlResp.headers.get('Access-Control-Allow-Origin'), 'https://bodock.web.app');
  assert.equal(await dlResp.text(), 'PDF_BINARY_BYTES');

  const badIdResp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files/bad%20id!!', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(badIdResp.status, 400);
});

// 6. POST /api/bdm-cloud/files (JSON utf8, base64, multipart/form-data, size limit)
await runTest('POST /api/bdm-cloud/files uploads UTF-8 JSON, Base64 binary, and multipart/form-data to appDataFolder', async () => {
  const capturedBodies = [];
  const handler = createBdmCloudHandler({
    fetchImpl: async (url, init) => {
      assert.ok(String(url).includes('/upload/drive/v3/files?uploadType=multipart'));
      assert.equal(init.method, 'POST');
      assert.ok(init.headers['Content-Type'].startsWith('multipart/related; boundary='));
      const text = new TextDecoder().decode(init.body);
      capturedBodies.push(text);
      return new Response(
        JSON.stringify({
          id: `created_${capturedBodies.length}`,
          name: capturedBodies.length === 1 ? '수학1.tbp' : 'demo.web.BDM',
          mimeType: capturedBodies.length === 1 ? 'application/vnd.bodock.tbp' : 'application/octet-stream',
          size: '64',
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } }
      );
    },
  });

  // JSON UTF-8 upload
  const r1 = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: {
        Authorization: 'Bearer tok',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        name: '수학1.tbp',
        mimeType: 'application/vnd.bodock.tbp',
        content: JSON.stringify({ schema: 'bodock.tbp.v1', title: '수학1', url: 'https://edu.example.kr/1' }),
        appProperties: { bodockSchool: 'yangdong_ms', bodockClassId: '2-3' },
      }),
    })
  );
  assert.equal(r1.status, 201);
  const b1 = await r1.json();
  assert.equal(b1.ok, true);
  assert.equal(b1.file.id, 'created_1');
  assert.ok(capturedBodies[0].includes('"parents":["appDataFolder"]'));
  assert.ok(capturedBodies[0].includes('"bodockClassId":"2-3"'));

  // JSON Base64 upload
  const r2 = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: {
        Authorization: 'Bearer tok',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        name: 'demo.web.BDM',
        mimeType: 'application/octet-stream',
        encoding: 'base64',
        content: btoa('BDM_ZIP_BYTES'),
      }),
    })
  );
  assert.equal(r2.status, 201);
  assert.ok(capturedBodies[1].includes('BDM_ZIP_BYTES'));
  assert.deepEqual(Array.from(decodeBase64ToBytes(btoa('ABC'))), [65, 66, 67]);

  // Multipart form-data upload
  const form = new FormData();
  form.append('file', new Blob(['HELLO_MULTIPART'], { type: 'text/plain' }), 'memo.txt');
  form.append('description', 'Class memo');
  const r3 = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok' },
      body: form,
    })
  );
  assert.equal(r3.status, 201);
  assert.ok(capturedBodies[2].includes('HELLO_MULTIPART'));

  // Oversize guard (413)
  const huge = 'A'.repeat(MAX_UPLOAD_BYTES + 16);
  const rHuge = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'too_big.txt', content: huge }),
    })
  );
  assert.equal(rHuge.status, 413);
  assert.equal((await rHuge.json()).error.code, 'PAYLOAD_TOO_LARGE');
});

// 7. GET /api/bdm-cloud/tbp-links (description + alt=media fallback)
await runTest('GET /api/bdm-cloud/tbp-links resolves TBP URLs from description and alt=media JSON', async () => {
  const handler = createBdmCloudHandler({
    fetchImpl: async (url) => {
      const u = String(url);
      if (u.includes('/files/tbp_2?alt=media')) {
        return new Response(
          JSON.stringify({
            schema: 'bodock.tbp.v1',
            title: '통합과학 실험서',
            url: 'https://science.example.edu/lab',
            pageTurnMode: 'single',
          }),
          { status: 200 }
        );
      }
      return new Response(
        JSON.stringify({
          files: [
            {
              id: 'tbp_1',
              name: '수학_교과서.tbp',
              mimeType: 'application/vnd.bodock.tbp',
              description: 'https://math.example.edu/ch1',
              modifiedTime: '2026-12-20T09:00:00Z',
            },
            {
              id: 'tbp_2',
              name: '과학_실험서.tbp',
              mimeType: 'application/vnd.bodock.tbp',
              modifiedTime: '2026-12-20T08:00:00Z',
            },
          ],
        }),
        { status: 200 }
      );
    },
  });

  const resp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/tbp-links', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(resp.status, 200);
  const body = await resp.json();
  assert.equal(body.ok, true);
  assert.equal(body.count, 2);
  assert.equal(body.links[0].url, 'https://math.example.edu/ch1');
  assert.equal(body.links[1].title, '통합과학 실험서');
  assert.equal(body.links[1].url, 'https://science.example.edu/lab');
  assert.equal(body.links[1].pageTurnMode, 'single');
});

// 8. GET /api/bdm-cloud/classes/:school/:classId/shared
await runTest('GET /api/bdm-cloud/classes/:school/:classId/shared queries appProperties and optionally merges RTDB cloud_notes', async () => {
  const seenUrls = [];
  const handler = createBdmCloudHandler({
    fetchImpl: async (url) => {
      const u = String(url);
      seenUrls.push(u);
      if (u.includes('cloud_notes/yangdong_ms_2-3.json')) {
        return new Response(
          JSON.stringify({
            n1: { title: '2단원 요약', updatedAt: 1766113200000 },
          }),
          { status: 200 }
        );
      }
      return new Response(
        JSON.stringify({
          files: [
            {
              id: 'shared_1',
              name: '2단원_활동지.pdf',
              mimeType: 'application/pdf',
              appProperties: { bodockSchool: 'yangdong_ms', bodockClassId: '2-3' },
            },
          ],
        }),
        { status: 200 }
      );
    },
  });

  const resp = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/classes/YangDong_MS/2-3/shared?includeNotes=1', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(resp.status, 200);
  const body = await resp.json();
  assert.equal(body.ok, true);
  assert.equal(body.school, 'yangdong_ms');
  assert.equal(body.classId, '2-3');
  assert.equal(body.count, 1);
  assert.equal(body.files[0].id, 'shared_1');
  assert.equal(body.notes.length, 1);
  assert.equal(body.notes[0].title, '2단원 요약');
  assert.ok((new URL(seenUrls[0]).searchParams.get('q') || '').includes("key='bodockSchool' and value='yangdong_ms'"));
});

// 9. Error mapping (Drive 401, 403, 404, network 502, method 405, unknown 404)
await runTest('Upstream Drive 401/403/404, network errors, 405, and 404 map to standard error JSON', async () => {
  for (const [upstreamStatus, expectedStatus, expectedCode] of [
    [401, 401, 'UNAUTHORIZED'],
    [403, 403, 'FORBIDDEN'],
    [404, 404, 'NOT_FOUND'],
    [500, 502, 'UPSTREAM_ERROR'],
  ]) {
    const h = createBdmCloudHandler({
      fetchImpl: async () =>
        new Response(JSON.stringify({ error: { message: `drive ${upstreamStatus}` } }), { status: upstreamStatus }),
    });
    const r = await h.fetch(
      new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
        headers: { Authorization: 'Bearer tok' },
      })
    );
    assert.equal(r.status, expectedStatus);
    const b = await r.json();
    assert.equal(b.ok, false);
    assert.equal(b.error.code, expectedCode);
  }

  const netErrHandler = createBdmCloudHandler({
    fetchImpl: async () => {
      throw new Error('ECONNRESET');
    },
  });
  const r502 = await netErrHandler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(r502.status, 502);
  assert.equal((await r502.json()).error.code, 'UPSTREAM_ERROR');

  const r405 = await worker.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/tbp-links', {
      method: 'DELETE',
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(r405.status, 405);
  assert.equal((await r405.json()).error.code, 'METHOD_NOT_ALLOWED');

  const r404 = await worker.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/unknown', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.equal(r404.status, 404);
  assert.equal((await r404.json()).error.code, 'NOT_FOUND');

  // Verify buildCorsHeaders helper directly
  const cors = buildCorsHeaders('https://bodock.web.app');
  assert.equal(cors['Access-Control-Allow-Origin'], 'https://bodock.web.app');
});


// 12. Track AD-1: Drive 429 Retry-After, 403 quota vs rate-limit, 503/504, and CORS preservation
await runTest('Drive 429/403-quota/403-rate/503/504 map cleanly with Retry-After, Cache-Control, and CORS', async () => {
  const cases = [
    {
      name: '429 numeric Retry-After',
      status: 429,
      headers: { 'Retry-After': '17' },
      body: { error: { message: 'Too many requests' } },
      expectStatus: 429,
      expectCode: 'RATE_LIMITED',
      expectRetryAfter: '17',
    },
    {
      name: '403 storageQuotaExceeded',
      status: 403,
      headers: {},
      body: { error: { message: 'Quota full', errors: [{ reason: 'storageQuotaExceeded' }] } },
      expectStatus: 403,
      expectCode: 'QUOTA_EXCEEDED',
      expectRetryAfter: null,
    },
    {
      name: '403 userRateLimitExceeded',
      status: 403,
      headers: { 'Retry-After': '9' },
      body: { error: { message: 'User rate limit', errors: [{ reason: 'userRateLimitExceeded' }] } },
      expectStatus: 429,
      expectCode: 'RATE_LIMITED',
      expectRetryAfter: '9',
    },
    {
      name: '503 Service Unavailable',
      status: 503,
      headers: { 'Retry-After': '12' },
      body: { error: { message: 'Backend down' } },
      expectStatus: 503,
      expectCode: 'SERVICE_UNAVAILABLE',
      expectRetryAfter: '12',
    },
    {
      name: '504 Gateway Timeout',
      status: 504,
      headers: {},
      body: { error: { message: 'Upstream timed out' } },
      expectStatus: 504,
      expectCode: 'GATEWAY_TIMEOUT',
      expectRetryAfter: '5',
    },
  ];

  for (const tc of cases) {
    const handler = createBdmCloudHandler({
      fetchImpl: async () =>
        new Response(JSON.stringify(tc.body), {
          status: tc.status,
          headers: { 'Content-Type': 'application/json', ...tc.headers },
        }),
    });
    const res = await handler.fetch(
      new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
        headers: {
          Authorization: 'Bearer tok',
          Origin: 'https://bodock-teacher.web.app',
        },
      })
    );
    assert.strictEqual(res.status, tc.expectStatus, tc.name);
    assert.strictEqual(res.headers.get('Access-Control-Allow-Origin'), 'https://bodock-teacher.web.app');
    assert.strictEqual(res.headers.get('Cache-Control'), 'no-store');
    assert.ok(res.headers.get('Access-Control-Expose-Headers').includes('Retry-After'));
    if (tc.expectRetryAfter) {
      assert.strictEqual(res.headers.get('Retry-After'), tc.expectRetryAfter, tc.name);
    }
    const json = await res.json();
    assert.strictEqual(json.ok, false, tc.name);
    assert.strictEqual(json.error.code, tc.expectCode, tc.name);
  }
});

// 13. Track AD-1: Upstream timeout maps to 504 GATEWAY_TIMEOUT and malformed URI maps to 400
await runTest('Upstream timeout returns 504 GATEWAY_TIMEOUT and malformed URI returns 400 BAD_REQUEST', async () => {
  const slowHandler = createBdmCloudHandler({
    timeoutMs: 25,
    fetchImpl: (_url, init) =>
      new Promise((_resolve, reject) => {
        init?.signal?.addEventListener('abort', () => {
          const e = new Error('aborted');
          e.name = 'AbortError';
          reject(e);
        });
      }),
  });
  const timeoutRes = await slowHandler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      headers: { Authorization: 'Bearer tok', Origin: 'https://bodock.web.app' },
    })
  );
  assert.strictEqual(timeoutRes.status, 504);
  assert.strictEqual(timeoutRes.headers.get('Access-Control-Allow-Origin'), 'https://bodock.web.app');
  const timeoutJson = await timeoutRes.json();
  assert.strictEqual(timeoutJson.error.code, 'GATEWAY_TIMEOUT');
  assert.strictEqual(timeoutJson.error.retryAfter, 5);

  const badUriRes = await slowHandler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files/%E0%A4%A', {
      headers: { Authorization: 'Bearer tok', Origin: 'https://evil.example.com' },
    })
  );
  assert.strictEqual(badUriRes.status, 400);
  assert.strictEqual(badUriRes.headers.get('Access-Control-Allow-Origin'), null);
});

// 14. Track AD-1: Defensive input validation (bad JSON, invalid/oversize base64, filename sanitization, Korean/Unicode, CRLF MIME)
await runTest('Defensive upload/download validation guards bad JSON, base64, filenames, Korean RFC5987, and MIME CRLF', async () => {
  let capturedBodyText = '';
  const handler = createBdmCloudHandler({
    fetchImpl: async (url, init) => {
      if (String(url).includes('alt=media')) {
        return new Response('pdf-bytes', {
          status: 200,
          headers: { 'Content-Type': 'application/pdf' },
        });
      }
      if (init?.body instanceof Uint8Array) {
        capturedBodyText = new TextDecoder().decode(init.body);
      }
      return new Response(
        JSON.stringify({
          id: 'file_kr_1',
          name: '국어_1단원_학습지.pdf',
          mimeType: 'application/pdf',
          size: '12',
          modifiedTime: '2026-12-21T00:00:00Z',
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } }
      );
    },
  });

  // Non-object JSON body
  const arrRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify(['not', 'object']),
    })
  );
  assert.strictEqual(arrRes.status, 400);

  // Invalid base64
  const badB64Res = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'a.bin', encoding: 'base64', content: '@@@not-base64!!!' }),
    })
  );
  assert.strictEqual(badB64Res.status, 400);

  // Oversize base64 caught pre-decode
  const hugeB64 = 'AAAA'.repeat(Math.ceil((MAX_UPLOAD_BYTES + 1024) / 3));
  const bigRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'big.bin', encoding: 'base64', content: hugeB64 }),
    })
  );
  assert.strictEqual(bigRes.status, 413);
  const bigJson = await bigRes.json();
  assert.strictEqual(bigJson.error.code, 'PAYLOAD_TOO_LARGE');

  // Control chars / traversal sanitization & CRLF MIME guard
  const sanitized = sanitizeFileName('../a/b\\c\u0000.txt');
  assert.ok(!sanitized.includes('/'));
  assert.ok(!sanitized.includes('\\'));
  assert.ok(!sanitized.includes('..'));
  assert.strictEqual(sanitizeMimeType('application/pdf\r\nX-Injected: 1'), 'application/octet-stream');

  // Korean filename upload with CRLF-tainted MIME falls back safely
  const krRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: '국어_1단원_학습지.pdf',
        mimeType: 'application/pdf\r\nEvil: header',
        encoding: 'utf8',
        content: 'hello korean',
      }),
    })
  );
  assert.strictEqual(krRes.status, 201);
  assert.ok(!capturedBodyText.includes('Evil: header'));

  // Korean filename download emits RFC 5987 filename*
  const dlRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files/file_kr_1?download=1&filename=%EA%B5%AD%EC%96%B4_%ED%95%99%EC%8A%B5%EC%A7%80.pdf', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.strictEqual(dlRes.status, 200);
  const disp = dlRes.headers.get('Content-Disposition');
  assert.ok(disp.includes("filename*=UTF-8''%EA%B5%AD%EC%96%B4_%ED%95%99%EC%8A%B5%EC%A7%80.pdf"));
  assert.strictEqual(buildContentDisposition('plain.pdf'), 'attachment; filename="plain.pdf"');
  assert.strictEqual(parseRetryAfterSeconds('30'), 30);
  assert.strictEqual(parseRetryAfterSeconds('999'), 120);
});

// 15. Track AD-1: Pagination (pageToken/nextPageToken), q escaping, dedupe=latest, onConflict=replace, and RTDB/TBP partial failure
await runTest('Pagination, Drive q escaping, dedupe=latest, onConflict=replace, and RTDB/TBP partial failure work deterministically', async () => {
  const seenUrls = [];
  let uploadMethod = '';
  const handler = createBdmCloudHandler({
    fetchImpl: async (url, init) => {
      const urlStr = String(url);
      seenUrls.push(urlStr);
      if (urlStr.includes('/cloud_notes/')) {
        return new Response('RTDB error', { status: 503 });
      }
      if (urlStr.includes('alt=media')) {
        return new Response('broken', { status: 500 });
      }
      if (init?.method === 'PATCH') {
        uploadMethod = 'PATCH';
        return new Response(
          JSON.stringify({ id: 'newer_id', name: 'note.txt', mimeType: 'text/plain', modifiedTime: '2026-12-21T02:00:00Z' }),
          { status: 200, headers: { 'Content-Type': 'application/json' } }
        );
      }
      return new Response(
        JSON.stringify({
          nextPageToken: 'next_tok_2',
          files: [
            { id: 'older_id', name: 'note.txt', mimeType: 'text/plain', modifiedTime: '2026-12-20T01:00:00Z' },
            { id: 'newer_id', name: 'note.txt', mimeType: 'text/plain', modifiedTime: '2026-12-21T01:00:00Z' },
            { id: 'tbp_1', name: 'math.tbp', mimeType: 'application/vnd.bodock.tbp', modifiedTime: '2026-12-21T00:00:00Z' },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } }
      );
    },
  });

  // Files list with q escaping, pageToken, dedupe=latest
  const listRes = await handler.fetch(
    new Request("https://cloud.bodock.753210.xyz/api/bdm-cloud/files?pageToken=tok_1&dedupe=latest&q=O'Reilly\\book", {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.strictEqual(listRes.status, 200);
  const listJson = await listRes.json();
  assert.strictEqual(listJson.nextPageToken, 'next_tok_2');
  assert.strictEqual(listJson.files.length, 2);
  assert.strictEqual(listJson.files.find((f) => f.name === 'note.txt').id, 'newer_id');
  assert.ok((new URL(seenUrls[0]).searchParams.get('q') || '').includes("O\\'Reilly\\\\book"));

  // Upload with onConflict=replace -> PATCH latest existing file
  const replaceRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/files?onConflict=replace', {
      method: 'POST',
      headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'note.txt', content: 'updated body' }),
    })
  );
  assert.strictEqual(replaceRes.status, 200);
  assert.strictEqual(uploadMethod, 'PATCH');
  const replaceJson = await replaceRes.json();
  assert.strictEqual(replaceJson.replaced, true);
  assert.strictEqual(replaceJson.file.id, 'newer_id');

  // TBP links pagination + partialFailure warning when alt=media fails
  const tbpRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/tbp-links?pageToken=tbp_p1', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.strictEqual(tbpRes.status, 200);
  const tbpJson = await tbpRes.json();
  assert.strictEqual(tbpJson.nextPageToken, 'next_tok_2');
  assert.strictEqual(tbpJson.partialFailure, true);
  assert.ok(Array.isArray(tbpJson.warnings) && tbpJson.warnings.length > 0);

  // Class shared files with RTDB failure fallback
  const sharedRes = await handler.fetch(
    new Request('https://cloud.bodock.753210.xyz/api/bdm-cloud/classes/demo_school/3-2/shared?includeNotes=1&pageToken=sh_p1', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.strictEqual(sharedRes.status, 200);
  const sharedJson = await sharedRes.json();
  assert.strictEqual(sharedJson.nextPageToken, 'next_tok_2');
  assert.strictEqual(sharedJson.notesStatus, 'error');
  assert.strictEqual(sharedJson.partialFailure, true);
  assert.deepStrictEqual(sharedJson.notes, []);

  // Deterministic tie-breaking helper
  const deduped = deduplicateFilesByLatest([
    { id: 'b', name: 'same.pdf', modifiedTime: '2026-12-21T00:00:00Z' },
    { id: 'a', name: 'same.pdf', modifiedTime: '2026-12-21T00:00:00Z' },
  ]);
  assert.strictEqual(deduped.length, 1);
  assert.strictEqual(deduped[0].id, 'a');
});

await runTest('Security headers: nosniff on JSON/OPTIONS and active MIME neutralization + sandbox CSP on alt=media', async () => {
  const healthRes = await worker.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/health', {
      headers: { Origin: 'https://bodock.753210.xyz' },
    })
  );
  assert.strictEqual(healthRes.headers.get('X-Content-Type-Options'), 'nosniff');

  const optRes = await worker.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/files', {
      method: 'OPTIONS',
      headers: { Origin: 'https://bodock.753210.xyz' },
    })
  );
  assert.strictEqual(optRes.status, 204);
  assert.strictEqual(optRes.headers.get('X-Content-Type-Options'), 'nosniff');

  const mediaWorker = createBdmCloudHandler({
    fetchImpl: async () =>
      new Response('<script>alert(1)</script>', {
        status: 200,
        headers: { 'Content-Type': 'text/html; charset=utf-8' },
      }),
  });
  const mediaRes = await mediaWorker.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/files/file_html_1?alt=media', {
      headers: { Authorization: 'Bearer ya29.test_token_12345', Origin: 'https://bodock.753210.xyz' },
    })
  );
  assert.strictEqual(mediaRes.status, 200);
  assert.strictEqual(mediaRes.headers.get('Content-Type'), 'application/octet-stream');
  assert.strictEqual(mediaRes.headers.get('X-Content-Type-Options'), 'nosniff');
  assert.strictEqual(mediaRes.headers.get('Content-Security-Policy'), "default-src 'none'; sandbox");
  assert.strictEqual(mediaRes.headers.get('Cache-Control'), 'no-store');
});

await runTest('BDK-R3-04: tbp-links caps descriptor size, streams safely, and sanitizes warning reasons', async () => {
  let mediaFetches = 0;
  const oversizedHandler = createBdmCloudHandler({
    fetchImpl: async (url) => {
      const u = String(url);
      if (u.includes('/files?')) {
        return new Response(
          JSON.stringify({
            files: [
              { id: 'big_zip', name: 'heavy.tbp', size: String(2 * 1024 * 1024), modifiedTime: '2026-12-24T00:00:00Z' },
              { id: 'stream_big', name: 'stream_big.tbp', modifiedTime: '2026-12-24T00:00:00Z' },
              { id: 'boom_tbp', name: 'boom.tbp', modifiedTime: '2026-12-24T00:00:00Z' },
              { id: 'ok_tbp', name: 'ok.tbp', modifiedTime: '2026-12-24T00:00:00Z' },
            ],
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } }
        );
      }
      mediaFetches++;
      if (u.includes('/files/stream_big?alt=media')) {
        return new Response('x'.repeat(70 * 1024), { status: 200 });
      }
      if (u.includes('/files/boom_tbp?alt=media')) {
        throw new Error('SECRET_INTERNAL_STACK_TRACE_12345');
      }
      if (u.includes('/files/ok_tbp?alt=media')) {
        return new Response(JSON.stringify({ url: 'https://textbook.example.kr/view/1', title: '수학1' }), { status: 200 });
      }
      return new Response('', { status: 404 });
    },
  });

  const res = await oversizedHandler.fetch(
    new Request('https://bodock.753210.xyz/api/bdm-cloud/tbp-links', {
      headers: { Authorization: 'Bearer tok' },
    })
  );
  assert.strictEqual(res.status, 200);
  const body = await res.json();
  assert.strictEqual(body.count, 4);
  assert.strictEqual(mediaFetches, 3, 'declared oversized file should skip alt=media fetch');
  assert.strictEqual(body.links[3].url, 'https://textbook.example.kr/view/1');
  const byId = Object.fromEntries(body.warnings.map((w) => [w.fileId, w.reason]));
  assert.strictEqual(byId.big_zip, 'descriptor_too_large');
  assert.strictEqual(byId.stream_big, 'descriptor_too_large');
  assert.strictEqual(byId.boom_tbp, 'fetch_failed');
  assert.ok(!JSON.stringify(body).includes('SECRET_INTERNAL_STACK_TRACE_12345'));
});

console.log(`\nAll ${passed} BDM Cloud Worker tests passed!`);
