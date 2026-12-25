import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');

test('BDK-R38-02: database.rules.json cloud_notes/$room_key enforces schema bounds, tombstone-only, and $other rejection', () => {
  const rules = JSON.parse(
    fs.readFileSync(path.join(repoRoot, 'database.rules.json'), 'utf8'),
  );
  const cn = rules.rules?.cloud_notes?.['$room_key'];
  assert.ok(cn, 'cloud_notes/$room_key rule must exist');

  // Auth & write guard preserved
  assert.equal(cn['.read'], 'auth != null');
  assert.match(cn['.write'], /\.bodock\.local/);

  // Top-level validate: node deletion, room key regex, items OR tombstones, bounded updatedAt
  const v = cn['.validate'];
  assert.match(v, /!newData\.exists\(\)/);
  assert.match(v, /\$room_key\.matches\(\/\^\[a-zA-Z0-9_-\]\{1,64\}\$\/\)/);
  assert.match(v, /hasChildren\(\['items'\]\)\s*\|\|\s*newData\.hasChildren\(\['tombstones'\]\)/);
  assert.match(v, /updatedAt/);

  // Unknown top-level keys rejected
  assert.equal(cn['$other']?.['.validate'], false);

  // items/$idx field validation & $other rejection
  const itemRule = cn.items?.['$idx'];
  assert.ok(itemRule, 'items/$idx rule must exist');
  assert.match(itemRule['.validate'], /hasChildren\(\['id'\]\)/);
  assert.match(itemRule.id?.['.validate'] || '', /length <= 128/);
  assert.match(itemRule.title?.['.validate'] || '', /length <= 200/);
  assert.match(itemRule.body?.['.validate'] || '', /length <= 8000/);
  assert.match(itemRule.updatedAt?.['.validate'] || '', /length <= 64/);
  assert.match(itemRule.createdAt?.['.validate'] || '', /length <= 64/);
  assert.equal(itemRule['$other']?.['.validate'], false);

  // tombstones/$note_id validation
  const tombRule = cn.tombstones?.['$note_id']?.['.validate'] || '';
  assert.match(tombRule, /length <= 64/);
  assert.match(tombRule, /isNumber\(\)/);

  // updatedAt validation
  const updRule = cn.updatedAt?.['.validate'] || '';
  assert.match(updRule, /length <= 64/);
  assert.match(updRule, /isNumber\(\)/);
});
