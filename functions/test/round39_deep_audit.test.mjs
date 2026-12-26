import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

test('BDK-R39-02: database.rules.json cloud_notes/$room_key allows null delete, tombstone-only & items envelope', () => {
  const rules = JSON.parse(fs.readFileSync(path.join(repoRoot, 'database.rules.json'), 'utf8'));
  const cn = rules.rules.cloud_notes.$room_key;
  assert.ok(cn, 'cloud_notes.$room_key rule must exist');
  assert.match(cn['.validate'], /!newData\.exists\(\)/);
  assert.match(cn['.validate'], /\^\[a-zA-Z0-9_-\]\{1,64\}\$/);
  assert.match(cn['.validate'], /hasChildren\(\['items'\]\)/);
  assert.match(cn['.validate'], /hasChildren\(\['tombstones'\]\)/);
  assert.equal(cn.items.$idx.title['.validate'], 'newData.isString() && newData.val().length <= 200');
  assert.equal(cn.items.$idx.body['.validate'], 'newData.isString() && newData.val().length <= 8000');
  assert.equal(cn.items.$idx.$other['.validate'], false);
  assert.equal(cn.$other['.validate'], false);
});

test('BDK-R39-04: functions/src/comcigan.js service field uses unified Bodock branding', () => {
  const src = fs.readFileSync(path.join(repoRoot, 'functions/src/comcigan.js'), 'utf8');
  assert.match(src, /service:\s*'Bodock REAL Comcigan v2 API'/);
  assert.doesNotMatch(src, /service:\s*'Bo-dock/);
});
