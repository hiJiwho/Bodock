import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..', '..');
const headersFilePath = path.join(repoRoot, 'hosting', 'install', '_headers');
const firebaseJsonPath = path.join(repoRoot, 'firebase.json');

function parseHeadersFile(raw) {
  const blocks = [];
  let current = null;

  for (const rawLine of raw.split(/\r?\n/)) {
    if (!rawLine.trim() || rawLine.trimStart().startsWith('#')) {
      continue;
    }
    if (!rawLine.startsWith(' ') && !rawLine.startsWith('\t')) {
      current = { source: rawLine.trim(), headers: [] };
      blocks.push(current);
      continue;
    }
    assert.ok(current, `Orphan header line in _headers: ${rawLine}`);
    const sepIdx = rawLine.indexOf(':');
    assert.ok(sepIdx > 0, `Malformed header line in _headers: ${rawLine}`);
    const key = rawLine.slice(0, sepIdx).trim();
    const value = rawLine.slice(sepIdx + 1).trim();
    current.headers.push({ key, value });
  }

  return blocks;
}

test('firebase.json install target headers match hosting/install/_headers exactly', () => {
  const expectedBlocks = parseHeadersFile(fs.readFileSync(headersFilePath, 'utf8'));
  assert.ok(expectedBlocks.length > 0, 'hosting/install/_headers must contain at least one path block');

  const firebaseJson = JSON.parse(fs.readFileSync(firebaseJsonPath, 'utf8'));
  const installTarget = (firebaseJson.hosting || []).find((entry) => entry.target === 'install');
  assert.ok(installTarget, 'firebase.json must define hosting target "install"');
  assert.equal(installTarget.public, 'hosting/install');
  assert.equal(installTarget.cleanUrls, false);
  assert.equal(installTarget.rewrites, undefined);
  assert.equal(installTarget.redirects, undefined);

  assert.deepEqual(
    installTarget.headers,
    expectedBlocks,
    'firebase.json install target headers must match every path and key/value in hosting/install/_headers in order',
  );
});
