import assert from 'node:assert/strict';
import worker, {
  toAnonymousTeacherKey,
  matchesTeacherName,
  decodeCellIndices,
  parseCellValue,
  resolveComciganStructure,
  parseTimetableGrid,
  extractTeacherPeriodsFromRaw,
  extractSchoolCodeDecoder,
  parseSchoolSearchRows,
  buildFallbackPayload,
  clearComciSessionCache,
} from '../src/comcigan.js';

let passed = 0;
async function runTest(name, fn) {
  await fn();
  passed++;
  console.log(`  [PASS] ${name}`);
}

console.log('Running Comcigan Worker unit tests...');

// 1. (글자수-1)자 anonymous teacher key tests
await runTest('toAnonymousTeacherKey handles 3-char, 4-char, 2-char, and wildcard names', () => {
  assert.equal(toAnonymousTeacherKey('김철수'), '김철');
  assert.equal(toAnonymousTeacherKey('홍길동'), '홍길');
  assert.equal(toAnonymousTeacherKey('남궁민수'), '남궁민');
  assert.equal(toAnonymousTeacherKey('이산'), '이');
  assert.equal(toAnonymousTeacherKey('김*'), '김');
  assert.equal(toAnonymousTeacherKey('김철*'), '김철');
  assert.equal(toAnonymousTeacherKey('남궁민*'), '남궁민');
  assert.equal(toAnonymousTeacherKey('김철수 선생님'), '김철');
  assert.equal(toAnonymousTeacherKey(''), '');
});

await runTest('matchesTeacherName enforces (length - 1) anonymous matching and wildcards cleanly', () => {
  // Exact (length - 1) matches
  assert.equal(matchesTeacherName('김철', '김철수'), true);
  assert.equal(matchesTeacherName('김철*', '김철수'), true);
  assert.equal(matchesTeacherName('홍길', '홍길동'), true);
  assert.equal(matchesTeacherName('홍길*', '홍길동'), true);
  assert.equal(matchesTeacherName('남궁민', '남궁민수'), true);
  assert.equal(matchesTeacherName('남궁민*', '남궁민수'), true);
  assert.equal(matchesTeacherName('이', '이산'), true);
  assert.equal(matchesTeacherName('이*', '이산'), true);

  // Wildcard forms in query or candidate
  assert.equal(matchesTeacherName('김철수', '김*'), true);
  assert.equal(matchesTeacherName('김철*', '김*'), true);
  assert.equal(matchesTeacherName('김철수', '김철*'), true);
  assert.equal(matchesTeacherName('김*', '김철수'), true);

  // Negative cases: no false positives
  assert.equal(matchesTeacherName('김철호', '김철수'), false);
  assert.equal(matchesTeacherName('남궁영수', '남궁민수'), false);
  assert.equal(matchesTeacherName('김영*', '김철수'), false);
  assert.equal(matchesTeacherName('이', '이철수'), false);
  assert.equal(matchesTeacherName('박영희', '김철수'), false);
});

// 2. Timetable parsing & teacher extraction tests
const sampleRawTimetable = {
  분리: 1000,
  자료492: ['', '국어', '수학', '영어', '과학'],
  자료446: ['', '김철*', '남궁민*', '이*', '박영*'],
  자료244: '2026-12-16 09:00',
  // [grade][class][day][period] -> val = subjIdx * 1000 + teacherIdx
  자료147: [
    null,
    [
      null,
      [
        null,
        // Mon: 1교시 김철*(1) 국어(1)=1001, 2교시 남궁민*(2) 수학(2)=2002
        [0, 1001, 2002],
        // Tue: 1교시 이*(3) 영어(3)=3003
        [0, 3003],
        [0],
        [0],
        [0],
      ],
      [
        null,
        // Mon: 3교시 김철*(1) 국어(1)=1001
        [0, 0, 0, 1001],
        [0],
        [0],
        [0],
        [0],
      ],
    ],
  ],
};

await runTest('parseTimetableGrid preserves teacherKey as (length - 1) key', () => {
  const parsed = parseTimetableGrid(sampleRawTimetable, 1, 1);
  assert.ok(parsed);
  assert.equal(parsed.timetable['월'][0].subject, '국어');
  assert.equal(parsed.timetable['월'][0].teacher, '김철*');
  assert.equal(parsed.timetable['월'][0].teacherKey, '김철');
  assert.equal(parsed.timetable['월'][1].teacherKey, '남궁민');
  assert.equal(parsed.timetable['화'][0].teacherKey, '이');
});

await runTest('extractTeacherPeriodsFromRaw matches 3-char, 4-char, 2-char, and wildcard queries', () => {
  const res3 = extractTeacherPeriodsFromRaw(sampleRawTimetable, '김철수');
  assert.equal(res3.anonymousMatchKey, '김철');
  assert.equal(res3.periods.length, 2);
  assert.equal(res3.periods[0].classLabel, '1-1');
  assert.equal(res3.periods[1].classLabel, '1-2');

  const res4 = extractTeacherPeriodsFromRaw(sampleRawTimetable, '남궁민수');
  assert.equal(res4.anonymousMatchKey, '남궁민');
  assert.equal(res4.periods.length, 1);
  assert.equal(res4.periods[0].subject, '수학');

  const res2 = extractTeacherPeriodsFromRaw(sampleRawTimetable, '이산');
  assert.equal(res2.anonymousMatchKey, '이');
  assert.equal(res2.periods.length, 1);
  assert.equal(res2.periods[0].subject, '영어');

  const resWild = extractTeacherPeriodsFromRaw(sampleRawTimetable, '김*');
  assert.equal(resWild.anonymousMatchKey, '김');
  assert.equal(resWild.periods.length, 2);
});

await runTest('decodeCellIndices decodes sep=1000 (subj*1000+teacher), simultaneous groups, and sep=100 accurately', () => {
  // sep=1000: subjIdx=2, teacherIdx=39 (previously inverted -> subjIdx=39, teacherIdx=2)
  assert.deepEqual(decodeCellIndices(2039, 1000), { subjIdx: 2, teacherIdx: 39, groupPrefix: '' });
  // sep=1000 with simultaneous group A (1): ((1 * 1000) + 3) * 1000 + 39 = 1003039
  assert.deepEqual(decodeCellIndices(1003039, 1000), { subjIdx: 3, teacherIdx: 39, groupPrefix: 'A_' });
  // sep=100 (< 10000): teacherIdx=5, subjIdx=2
  assert.deepEqual(decodeCellIndices(502, 100), { teacherIdx: 5, subjIdx: 2, groupPrefix: '' });
  // sep=100 (>= 10000): subjIdx=12, teacherIdx=5
  assert.deepEqual(decodeCellIndices(12005, 100), { subjIdx: 12, teacherIdx: 5, groupPrefix: '' });
});

await runTest('parseTimetableGrid & extractTeacherPeriodsFromRaw avoid numeric subject codes (e.g. "39") and empty teachers on asymmetric sep=1000 payloads', () => {
  const teachers = Array.from({ length: 42 }, (_, idx) => (idx === 0 ? '' : `교사${idx}*`));
  teachers[39] = '홍길*';
  teachers[41] = '최민*';

  const asymmetricRaw = {
    분리: 1000,
    자료492: ['', '국어', '수학', '영어', '과학'],
    자료446: teachers,
    자료244: '2026-12-20 08:30',
    // Put 자료481 before 자료147 to verify 자료147 takes precedence and 자료481 is used as cell fallback
    자료481: [
      null,
      [
        null,
        [
          null,
          // Mon: 1교시 국어(1) 최민*(41)=1041, 2교시 수학(2) 홍길*(39)=2039, 3교시 과학(4) 최민*(41)=4041
          [0, 1041, 2039, 4041],
          [0],
          [0],
          [0],
          [0],
        ],
      ],
    ],
    자료147: [
      null,
      [
        null,
        [
          null,
          // Mon: 1교시 changed to 수학(2) 홍길*(39)=2039, 2교시 simultaneous group A 영어(3) 홍길*(39)=1003039, 3교시 0 -> falls back to 자료481 (4041)
          [0, 2039, 1003039, 0],
          [0],
          [0],
          [0],
          [0],
        ],
      ],
    ],
  };

  const parsed = parseTimetableGrid(asymmetricRaw, 1, 1);
  assert.ok(parsed);
  assert.equal(parsed.timetable['월'][0].subject, '수학');
  assert.equal(parsed.timetable['월'][0].teacher, '홍길*');
  assert.equal(parsed.timetable['월'][0].teacherKey, '홍길');
  assert.equal(parsed.timetable['월'][1].subject, 'A_영어');
  assert.equal(parsed.timetable['월'][1].teacher, '홍길*');
  assert.equal(parsed.timetable['월'][2].subject, '과학');
  assert.equal(parsed.timetable['월'][2].teacher, '최민*');

  const teacherRes = extractTeacherPeriodsFromRaw(asymmetricRaw, '홍길동');
  assert.equal(teacherRes.anonymousMatchKey, '홍길');
  assert.equal(teacherRes.periods.length, 2);
  assert.equal(teacherRes.periods[0].subject, '수학');
  assert.equal(teacherRes.periods[0].teacher, '홍길*');
  assert.equal(teacherRes.periods[1].subject, 'A_영어');
  assert.equal(teacherRes.periods[1].teacher, '홍길*');
});

// 3. End-to-end /api/comcigan/by-teacher with mocked upstream
const originalFetch = globalThis.fetch;

await runTest('/api/comcigan/by-teacher returns matched periods with (length - 1) key', async () => {
  let callIndex = 0;
  globalThis.fetch = async (url) => {
    callIndex++;
    if (String(url).endsWith('/st')) {
      return new Response("<html><script>window.__HourRequestToken='tok';</script></html>", { status: 200 });
    }
    return new Response(JSON.stringify(sampleRawTimetable), { status: 200 });
  };
  try {
    const req = new Request('https://comcigan.753210.xyz/api/comcigan/by-teacher?code=36179&school=양동중학교&teacher=남궁민수');
    const resp = await worker.fetch(req);
    assert.equal(resp.status, 200);
    const body = await resp.json();
    assert.equal(body.ok, true);
    assert.equal(body.fallback, false);
    assert.equal(body.anonymousMatchKey, '남궁민');
    assert.equal(body.periods.length, 1);
    assert.equal(body.periods[0].subject, '수학');
    assert.ok(callIndex >= 2);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

// 4. Zero-crash fallback tests across upstream failure modes & all routes
function assertFallbackContract(resp, body, label) {
  assert.equal(resp.status, 200, `${label}: expected HTTP 200`);
  assert.equal(body.ok, true, `${label}: expected ok=true`);
  assert.equal(body.fallback, true, `${label}: expected fallback=true`);
  assert.equal(body.degraded, true, `${label}: expected degraded=true`);
  assert.equal(body.source, 'comcigan-fallback', `${label}: expected source=comcigan-fallback`);
  assert.ok(Array.isArray(body.periods) && body.periods.length === 0, `${label}: expected periods=[]`);
  assert.ok(Array.isArray(body.timetable) && body.timetable.length === 0, `${label}: expected timetable=[]`);
  assert.equal(typeof body.warning, 'string', `${label}: expected warning string`);
  assert.ok(body.warning.length > 0, `${label}: expected non-empty warning`);
}

const routes = [
  '/api/comcigan/timetable?code=36179&grade=2&class=1',
  '/api/comcigan/lookup?code=36179&offset=0',
  '/api/comcigan/by-teacher?region=서울&school=양동중학교&teacher=김철수',
  '/api/comcigan/by-school?region=서울&school=양동중학교&grade=2&class=1',
  '/api/comcigan/by-neis?office=B10&neisCode=7081508&grade=2&class=1',
  '/api/comcigan/search?school=양동중학교',
];

await runTest('Zero-crash fallback when upstream throws network error (ECONNREFUSED)', async () => {
  clearComciSessionCache();
  globalThis.fetch = async () => {
    throw new Error('connect ECONNREFUSED comci.net:4082');
  };
  try {
    for (const path of routes) {
      const resp = await worker.fetch(new Request(`https://comcigan.753210.xyz${path}`));
      const body = await resp.json();
      assertFallbackContract(resp, body, `network-error ${path}`);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

await runTest('Zero-crash fallback when upstream returns HTTP 500 HTML error page', async () => {
  clearComciSessionCache();
  globalThis.fetch = async () => new Response('<html><body>500 Internal Server Error</body></html>', { status: 500 });
  try {
    for (const path of routes) {
      const resp = await worker.fetch(new Request(`https://comcigan.753210.xyz${path}`));
      const body = await resp.json();
      assertFallbackContract(resp, body, `http-500 ${path}`);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

await runTest('Zero-crash fallback when upstream returns corrupt non-JSON / garbage payload', async () => {
  clearComciSessionCache();
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      return new Response("<html><script>window.__HourRequestToken='tok';</script></html>", { status: 200 });
    }
    return new Response('<<<CORRUPT_HTML_NOT_JSON>>>\u0000\u0000', { status: 200 });
  };
  try {
    for (const path of routes) {
      const resp = await worker.fetch(new Request(`https://comcigan.753210.xyz${path}`));
      const body = await resp.json();
      assertFallbackContract(resp, body, `corrupt-json ${path}`);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

await runTest('Zero-crash fallback when upstream times out (AbortError)', async () => {
  globalThis.fetch = async () => {
    const err = new Error('The operation was aborted');
    err.name = 'AbortError';
    throw err;
  };
  try {
    const resp = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/timetable?code=36179&grade=1&class=1'));
    const body = await resp.json();
    assertFallbackContract(resp, body, 'timeout');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

await runTest('buildFallbackPayload returns exact contract shape', () => {
  const payload = buildFallbackPayload('upstream down');
  assert.deepEqual(payload, {
    ok: true,
    fallback: true,
    degraded: true,
    source: 'comcigan-fallback',
    periods: [],
    timetable: [],
    warning: 'upstream down',
  });
});

// 5. School search obfuscated row decoding tests
await runTest('extractSchoolCodeDecoder parses var-based, inline, and absent divisors', () => {
  const snippetVar =
    "function 학교명단_출력하기(data){if(data[i][0]===0){continue;}var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));}";
  assert.deepEqual(extractSchoolCodeDecoder(snippetVar), { schoolCodeDiv: 7908, schoolCodeOffset: 2 });

  const snippetInline = 'var r=Math.floor(data[i][0]/5123)+3;';
  assert.deepEqual(extractSchoolCodeDecoder(snippetInline), { schoolCodeDiv: 5123, schoolCodeOffset: 3 });

  assert.deepEqual(extractSchoolCodeDecoder('<html>no decoder</html>'), { schoolCodeDiv: 0, schoolCodeOffset: 2 });
});

await runTest('parseSchoolSearchRows decodes obfuscated Comcigan rows with XOR/EUC-KR codes and filters notice rows', () => {
  const xorKey = String.fromCharCode(62, 105, 43, 71, 112, 96, 101, 108, 93, 105, 57, 118);
  const rows = [
    // Non-selectable notice row (r[0] === 0) must be skipped in obfuscated mode
    [0, 'jo+apQ==', 'gI6e+LG/orzs2g==', 'Cl4Yfkc='],
    // 경기 양동중학교 -> Math.floor(23724 / 7908) + 2 = 5 -> "ClwSf0U=" -> 45985
    [23724, 'jo+apQ==', 'gI6e+LG/orzs2g==', 'Cl4Yfkc=', 'CVESdkU=', 'ClwSf0U='],
    // 서울 양동중학교 -> Math.floor(15816 / 7908) + 2 = 4 -> "Cl0adEQ=" -> 44134
    [15816, 'gsSUqA==', 'gI6e+LG/orzs2g==', 'BlgfdEY=', 'Cl0adEQ=', 'ClkedUQ='],
  ];
  const parsed = parseSchoolSearchRows(rows, { xorKey, schoolCodeDiv: 7908, schoolCodeOffset: 2 });
  assert.deepEqual(parsed, [
    { region: '경기', name: '양동중학교', code: 45985 },
    { region: '서울', name: '양동중학교', code: 44134 },
  ]);

  // Legacy format fallback when schoolCodeDiv === 0
  const legacyRows = [[0, '서울', '양동중학교', 44134]];
  assert.deepEqual(parseSchoolSearchRows(legacyRows, { xorKey: '', schoolCodeDiv: 0, schoolCodeOffset: 2 }), [
    { region: '서울', name: '양동중학교', code: 44134 },
  ]);
});

await runTest('/api/comcigan/search returns decoded schools from obfuscated Comcigan search response', async () => {
  const bootstrapHtml = [
    "<html><script>window.__HourRequestToken='tok123';",
    "url:'./121855';var s7='19767l'+encodeURIComponent(sc);btoa(s7+'_2514');",
    "String.fromCharCode(62,105,43,71,112,96,101,108,93,105,57,118);",
    "var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));",
    '</script></html>',
  ].join('');
  const searchPayload = {
    학교검색: [
      [23724, 'jo+apQ==', 'gI6e+LG/orzs2g==', 'Cl4Yfkc=', 'CVESdkU=', 'ClwSf0U='],
      [15816, 'gsSUqA==', 'gI6e+LG/orzs2g==', 'BlgfdEY=', 'Cl0adEQ=', 'ClkedUQ='],
    ],
  };
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      return new Response(bootstrapHtml, { status: 200 });
    }
    return new Response(JSON.stringify(searchPayload), { status: 200 });
  };
  try {
    const resp = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=양동중학교'));
    assert.equal(resp.status, 200);
    const body = await resp.json();
    assert.equal(body.ok, true);
    assert.equal(body.fallback, false);
    assert.equal(body.source, 'comcigan-v2');
    assert.equal(body.count, 2);
    assert.deepEqual(body.schools, [
      { region: '경기', name: '양동중학교', code: 45985 },
      { region: '서울', name: '양동중학교', code: 44134 },
    ]);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

// 6. In-memory session cache & auto-invalidation retry tests
await runTest('searchComciganSchools reuses cached bootstrap session on warm calls (1 upstream POST)', async () => {
  clearComciSessionCache();
  let bootstrapCalls = 0;
  let postCalls = 0;
  const bootstrapHtml = [
    "<html><script>window.__HourRequestToken='tok_warm';",
    "url:'./121855';var s7='19767l'+encodeURIComponent(sc);btoa(s7+'_2514');",
    "String.fromCharCode(62,105,43,71,112,96,101,108,93,105,57,118);",
    "var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));",
    '</script></html>',
  ].join('');
  const searchPayload = {
    학교검색: [
      [15816, 'gsSUqA==', 'gI6e+LG/orzs2g==', 'BlgfdEY=', 'Cl0adEQ=', 'ClkedUQ='],
    ],
  };
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      bootstrapCalls++;
      return new Response(bootstrapHtml, { status: 200 });
    }
    postCalls++;
    return new Response(JSON.stringify(searchPayload), { status: 200 });
  };
  try {
    const r1 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=양동중학교'));
    const b1 = await r1.json();
    assert.equal(b1.ok, true);
    assert.equal(b1.fallback, false);
    assert.equal(b1.count, 1);

    const r2 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=서울중학교'));
    const b2 = await r2.json();
    assert.equal(b2.ok, true);
    assert.equal(b2.fallback, false);
    assert.equal(b2.count, 1);

    assert.equal(bootstrapCalls, 1, 'Expected only 1 bootstrap call across 2 searches');
    assert.equal(postCalls, 2, 'Expected 2 search POST calls');
  } finally {
    globalThis.fetch = originalFetch;
    clearComciSessionCache();
  }
});

await runTest('stale cached session auto-invalidates and retries once on corrupt/invalid JSON', async () => {
  clearComciSessionCache();
  let bootstrapCalls = 0;
  let postCalls = 0;
  const bootstrapHtml = [
    "<html><script>window.__HourRequestToken='tok_retry';",
    "url:'./121855';var s7='19767l'+encodeURIComponent(sc);btoa(s7+'_2514');",
    "String.fromCharCode(62,105,43,71,112,96,101,108,93,105,57,118);",
    "var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));",
    '</script></html>',
  ].join('');
  const searchPayload = {
    학교검색: [
      [15816, 'gsSUqA==', 'gI6e+LG/orzs2g==', 'BlgfdEY=', 'Cl0adEQ=', 'ClkedUQ='],
    ],
  };
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      bootstrapCalls++;
      return new Response(bootstrapHtml, { status: 200 });
    }
    postCalls++;
    // 1st POST warms the cache; 2nd POST simulates stale token corrupt response; 3rd POST succeeds after retry
    if (postCalls === 2) {
      return new Response('<<<STALE_SESSION_GARBAGE>>>', { status: 200 });
    }
    return new Response(JSON.stringify(searchPayload), { status: 200 });
  };
  try {
    const r1 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=양동중학교'));
    assert.equal((await r1.json()).fallback, false);

    const r2 = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=서울중학교'));
    const b2 = await r2.json();
    assert.equal(b2.ok, true);
    assert.equal(b2.fallback, false);
    assert.equal(b2.count, 1);
    assert.equal(bootstrapCalls, 2, 'Expected cache invalidation + 1 fresh bootstrap');
    assert.equal(postCalls, 3, 'Expected 1 retry POST after stale session failure');
  } finally {
    globalThis.fetch = originalFetch;
    clearComciSessionCache();
  }
});


// 6. Dynamic hourly-rotated [A-Z]{3}\d{3} keys & ">"-prefixed daily-change cells regression tests
await runTest('parseCellValue handles numbers, ">"-prefixed daily changes, ">0" cancellations, and invalid values safely', () => {
  assert.deepEqual(parseCellValue(21039), { value: 21039, explicitChange: false });
  assert.deepEqual(parseCellValue('>26049'), { value: 26049, explicitChange: true });
  assert.deepEqual(parseCellValue('>0'), { value: 0, explicitChange: true });
  assert.deepEqual(parseCellValue('0'), { value: 0, explicitChange: false });
  assert.deepEqual(parseCellValue(null), { value: 0, explicitChange: false });
  assert.deepEqual(parseCellValue('101_과학실'), { value: 0, explicitChange: false });
});

const dynamicRotatedRaw = {
  교사수: 4,
  분리: 1000,
  버젼: '2023.11.06',
  열람제한일: '1899-12-30',
  학기시작일자: '2026-08-01',
  PYQ757: '2026-12-21',
  ENY491: '2026-12-16 14:16:31',
  // Bell times should NOT be mistaken for subjects or teachers
  ZVA226: ['1(09:00)', '2(09:55)', '3(10:50)', '4(11:45)'],
  // Dynamic teacher array: length === 교사수 + 1, index 0 is ''
  GZC288: ['', '조현*', '김예*', '이미*', '박영*'],
  // Dynamic subject array: index 0 is count (length - 1)
  SXP602: [4, '진로', '과학2', '수학', '국어'],
  // Room 4D grid (must be ignored by timetable grid detector)
  JXC452: [
    3,
    [
      null,
      [null, [0, '101_진로실', '202_과학실', 0], [0], [0], [0], [0]],
    ],
  ],
  // Orig 4D grid (pure numeric)
  FQE218: [
    3,
    [
      null,
      [
        null,
        // Mon: 1교시 국어(4) 박영*(4)=4004, 2교시 과학2(2) 김예*(2)=2002, 3교시 수학(3) 이미*(3)=3003, 4교시 국어(4) 박영*(4)=4004
        [4, 4004, 2002, 3003, 4004],
        [0],
        [0],
        [0],
        [0],
      ],
    ],
  ],
  // Daily 4D grid (with ">" change prefix and ">0" cancellation)
  RJW555: [
    3,
    [
      null,
      [
        null,
        // Mon: 1교시 changed to 진로(1) 조현*(1)=">1001", 2교시 unchanged 2002, 3교시 0 -> fallback to FQE218 (3003), 4교시 cancelled ">0"
        [4, '>1001', 2002, 0, '>0'],
        [0],
        [0],
        [0],
        [0],
      ],
    ],
  ],
};

await runTest('resolveComciganStructure auto-detects dynamic [A-Z]{3}\d{3} keys and excludes room/bell arrays with 0-crash fallback', () => {
  const detected = resolveComciganStructure(dynamicRotatedRaw);
  assert.equal(detected.keys.subjectsKey, 'SXP602');
  assert.equal(detected.keys.teachersKey, 'GZC288');
  assert.equal(detected.keys.dailyKey, 'RJW555');
  assert.equal(detected.keys.origKey, 'FQE218');
  assert.equal(detected.keys.updatedAtKey, 'ENY491');
  assert.equal(detected.updatedAt, '2026-12-16 14:16:31');

  // Safe 0-crash fallback on malformed/empty objects
  const emptyDetected = resolveComciganStructure(null);
  assert.deepEqual(emptyDetected.subjects, []);
  assert.deepEqual(emptyDetected.teachers, []);
  assert.equal(emptyDetected.primaryGrid, null);
  assert.equal(parseTimetableGrid({ foo: 'bar' }, 1, 1), null);
});

await runTest('parseTimetableGrid & extractTeacherPeriodsFromRaw map Korean subjects and teachers on dynamic [A-Z]{3}\d{3} layout', () => {
  const parsed = parseTimetableGrid(dynamicRotatedRaw, 1, 1);
  assert.ok(parsed);
  assert.equal(parsed.updatedAt, '2026-12-16 14:16:31');
  assert.equal(parsed.timetable['월'][0].subject, '진로');
  assert.equal(parsed.timetable['월'][0].teacher, '조현*');
  assert.equal(parsed.timetable['월'][0].teacherKey, '조현');
  assert.equal(parsed.timetable['월'][1].subject, '과학2');
  assert.equal(parsed.timetable['월'][1].teacher, '김예*');
  assert.equal(parsed.timetable['월'][2].subject, '수학');
  assert.equal(parsed.timetable['월'][2].teacher, '이미*');
  // 4교시 was explicitly cancelled with ">0" in daily grid (must remain empty, not fallback to FQE218)
  assert.equal(parsed.timetable['월'][3].subject, '');
  assert.equal(parsed.timetable['월'][3].teacher, '');

  const teacherRes = extractTeacherPeriodsFromRaw(dynamicRotatedRaw, '조현우');
  assert.equal(teacherRes.anonymousMatchKey, '조현');
  assert.equal(teacherRes.periods.length, 1);
  assert.equal(teacherRes.periods[0].subject, '진로');
  assert.equal(teacherRes.periods[0].teacher, '조현*');
});

await runTest('/api/comcigan/by-neis and /api/comcigan/by-teacher use dynamic key detection end-to-end without network calls', async () => {
  clearComciSessionCache();
  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes('open.neis.go.kr/hub/schoolInfo')) {
      return new Response(
        JSON.stringify({
          schoolInfo: [
            { head: [{ list_total_count: 1 }] },
            { row: [{ ATPT_OFCDC_SC_NM: '서울특별시교육청', SCHUL_NM: '양동중학교' }] },
          ],
        }),
        { status: 200 }
      );
    }
    if (u.endsWith('/st')) {
      return new Response("<html><script>window.__HourRequestToken='tok-dyn';</script></html>", { status: 200 });
    }
    // Search POST vs Timetable POST: inspect body not needed if we return both keys or check call order
    return new Response(
      JSON.stringify({
        학교검색: [[0, '서울', '양동중학교', 44134]],
        ...dynamicRotatedRaw,
      }),
      { status: 200 }
    );
  };
  try {
    const neisResp = await worker.fetch(
      new Request('https://comcigan.753210.xyz/api/comcigan/by-neis?office=B10&neisCode=7081508&grade=1&class=1')
    );
    assert.equal(neisResp.status, 200);
    const neisBody = await neisResp.json();
    assert.equal(neisBody.ok, true);
    assert.equal(neisBody.fallback, false);
    assert.equal(neisBody.updatedAt, '2026-12-16 14:16:31');
    assert.equal(neisBody.timetable['월'][0].subject, '진로');
    assert.equal(neisBody.timetable['월'][0].teacher, '조현*');

    const teacherResp = await worker.fetch(
      new Request('https://comcigan.753210.xyz/api/comcigan/by-teacher?region=서울&school=양동중학교&teacher=김예진')
    );
    assert.equal(teacherResp.status, 200);
    const teacherBody = await teacherResp.json();
    assert.equal(teacherBody.ok, true);
    assert.equal(teacherBody.fallback, false);
    assert.equal(teacherBody.periods.length, 1);
    assert.equal(teacherBody.periods[0].subject, '과학2');
    assert.equal(teacherBody.periods[0].teacher, '김예*');
  } finally {
    globalThis.fetch = originalFetch;
    clearComciSessionCache();
  }
});


// --- PR: /api/comcigan/health & query validation ---
{
  const healthRes = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/health'));
  assert.equal(healthRes.status, 200);
  assert.equal(healthRes.headers.get('X-Content-Type-Options'), 'nosniff');
  const healthBody = await healthRes.json();
  assert.equal(healthBody.ok, true);
  assert.equal(healthBody.service, 'comcigan');

  for (const bad of ['abc', '-10', '1.5', '0']) {
    const res = await worker.fetch(
      new Request(`https://comcigan.753210.xyz/api/comcigan/timetable?code=${encodeURIComponent(bad)}`)
    );
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.fallback, true);
  }
  console.log('  [PASS] /api/comcigan/health and invalid timetable code query validation');
}

await runTest('BDK-R3-05: fallback warning hides raw internal error details and coalesces concurrent session bootstraps', async () => {
  clearComciSessionCache();
  globalThis.fetch = async () => {
    throw new Error('ECONNREFUSED http://comci.net:4082/internal-secret-token');
  };
  try {
    const resp = await worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=양동중'));
    assert.equal(resp.status, 200);
    const body = await resp.json();
    assert.equal(body.fallback, true);
    assert.ok(!body.warning.includes('ECONNREFUSED'));
    assert.ok(!body.warning.includes('internal-secret-token'));
    assert.ok(!body.warning.includes('comci.net:4082'));
  } finally {
    globalThis.fetch = originalFetch;
  }

  clearComciSessionCache();
  let bootstrapCalls = 0;
  const bootstrapHtml = [
    "<html><script>window.__HourRequestToken='tok_coalesce';",
    "url:'./121855';var s7='19767l'+encodeURIComponent(sc);btoa(s7+'_2514');",
    "String.fromCharCode(62,105,43,71,112,96,101,108,93,105,57,118);",
    "var k=7908;var r=Math.floor(data[i][0]/k)+2;var data3=Number(Db82(data[i][r]));",
    '</script></html>',
  ].join('');
  globalThis.fetch = async (url) => {
    if (String(url).endsWith('/st')) {
      bootstrapCalls++;
      await new Promise((r) => setTimeout(r, 25));
      return new Response(bootstrapHtml, { status: 200 });
    }
    return new Response(JSON.stringify({ 학교검색: [] }), { status: 200 });
  };
  try {
    await Promise.all([
      worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=테스트1')),
      worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=테스트2')),
      worker.fetch(new Request('https://comcigan.753210.xyz/api/comcigan/search?school=테스트3')),
    ]);
    assert.equal(bootstrapCalls, 1, 'concurrent cold-start requests should coalesce bootstrap');
  } finally {
    globalThis.fetch = originalFetch;
    clearComciSessionCache();
  }
});

console.log(`\nAll ${passed} Comcigan Worker tests passed!`);
