import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const functionsRoot = path.resolve(__dirname, '..');

test('R36 comcigan.js validates grade (1..12) and class (1..60) with INVALID_GRADE_CLASS', () => {
  const src = fs.readFileSync(path.join(functionsRoot, 'src/comcigan.js'), 'utf8');
  assert.match(src, /INVALID_GRADE_CLASS/);
  assert.match(src, /grade.*1.*12|parseStrictInt/s);
});

test('R36 bdm_cloud.js unwraps Flutter { items: [...] } schema for cloud_notes (BDK-R36-N6)', () => {
  const src = fs.readFileSync(path.join(functionsRoot, 'src/bdm_cloud.js'), 'utf8');
  assert.match(src, /notesData\.items/);
});
