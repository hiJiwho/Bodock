import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const bodockHtml = fs.readFileSync(path.join(root, 'hosting/bodock/index.html'), 'utf8');
const codockHtml = fs.readFileSync(path.join(root, 'hosting/codock/index.html'), 'utf8');

for (const [name, html] of [['bodock', bodockHtml], ['codock', codockHtml]]) {
  assert.ok(html.includes('<!DOCTYPE html>') || html.includes('<!doctype html>'), `${name}: missing DOCTYPE`);
  assert.ok(!html.includes('.web.app'), `${name}: must not reference legacy *.web.app`);
  assert.ok(!html.includes('workers.dev'), `${name}: must not reference legacy workers.dev`);
  assert.ok(html.includes('753210.xyz'), `${name}: must reference canonical 753210.xyz`);
}

assert.ok(bodockHtml.includes('Bo-dock'), 'bodock landing must mention Bo-dock');
assert.ok(codockHtml.includes('Codock'), 'codock landing must mention Codock');

console.log('ALL LANDING PAGE STATIC TESTS PASSED');
