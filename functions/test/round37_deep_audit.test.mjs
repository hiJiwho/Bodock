import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import worker, { parseTimetableGrid } from '../src/comcigan.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..', '..');

test('BDK-R37-05: all 4 comcigan routes reject invalid grade/class with INVALID_GRADE_CLASS', async () => {
  const routes = [
    '/api/comcigan/timetable?code=12345',
    '/api/comcigan/lookup?code=12345',
    '/api/comcigan/by-school?school=테스트고',
    '/api/comcigan/by-neis?office=B10&neisCode=7010057',
  ];
  const badParams = [
    '&grade=0&class=1',
    '&grade=-1&class=1',
    '&grade=13&class=1',
    '&grade=1.5&class=1',
    '&grade=abc&class=1',
    '&grade=0x2&class=1',
    '&grade=1e1&class=1',
    '&grade=1&class=0',
    '&grade=1&class=-5',
    '&grade=1&class=61',
    '&grade=1&class=2.5',
    '&grade=1&class=NaN',
  ];

  for (const route of routes) {
    for (const bad of badParams) {
      const req = new Request(`https://comcigan.753210.xyz${route}${bad}`);
      const res = await worker.fetch(req);
      const body = await res.json();
      assert.equal(body.fallback, true, `expected fallback=true for ${route}${bad}`);
      assert.equal(
        body.errorCode,
        'INVALID_GRADE_CLASS',
        `expected INVALID_GRADE_CLASS for ${route}${bad}, got ${JSON.stringify(body)}`
      );
    }
  }
});

test('BDK-R37-05: parseTimetableGrid rejects non-positive or non-integer grade/classNo', () => {
  const dummy = { '분리': 1000, '자료481': [], '자료492': [], '자료446': [] };
  assert.equal(parseTimetableGrid(dummy, 0, 1), null);
  assert.equal(parseTimetableGrid(dummy, -1, 1), null);
  assert.equal(parseTimetableGrid(dummy, 1.5, 1), null);
  assert.equal(parseTimetableGrid(dummy, Number.NaN, 1), null);
  assert.equal(parseTimetableGrid(dummy, 1, 0), null);
});

test('BDK-R37-02: database.rules.json allows tombstone-only cloud_notes payload & bdm_cloud handles missing items', () => {
  const rules = JSON.parse(fs.readFileSync(path.join(rootDir, 'database.rules.json'), 'utf8'));
  const validate = rules.rules.cloud_notes.$room_key['.validate'];
  assert.match(validate, /hasChildren\(\['tombstones'\]\)/);

  const bdmCloudSrc = fs.readFileSync(path.join(rootDir, 'functions/src/bdm_cloud.js'), 'utf8');
  assert.match(bdmCloudSrc, /hasEnvelopeKeys/);
});
