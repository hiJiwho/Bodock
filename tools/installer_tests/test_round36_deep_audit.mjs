import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');

function extractInlineHashes(html, tag) {
  const re = new RegExp(`<${tag}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${tag}>`, 'gi');
  const hashes = [];
  let m;
  while ((m = re.exec(html)) !== null) {
    const body = m[1];
    if (!body || !body.trim()) continue;
    const h = crypto.createHash('sha256').update(body, 'utf8').digest('base64');
    hashes.push(`'sha256-${h}'`);
  }
  return hashes;
}

test('R36 hosting/bodock/index.html has SDK guide copy button and unified Bodock branding', () => {
  const html = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/index.html'), 'utf8');
  assert.match(html, /id="sdk-guide"/);
  assert.match(html, /https:\/\/github\.com\/hiJiwho\/bodock-sdk/);
  assert.match(html, /id="copySdkUrlBtn"/);
  assert.match(html, /<title>Bodock\b/);
  assert.doesNotMatch(html, /<title>Bo-dock\b/);
  assert.doesNotMatch(html, /Bo-<span>dock<\/span>/);
});

test('R36 hosting/bodock/_headers CSP SHA-256 hashes match index.html 100%', () => {
  const html = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/index.html'), 'utf8');
  const headers = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/_headers'), 'utf8');
  for (const h of extractInlineHashes(html, 'style')) {
    assert.ok(headers.includes(h), `Missing style CSP hash ${h} in hosting/bodock/_headers`);
  }
  for (const h of extractInlineHashes(html, 'script')) {
    assert.ok(headers.includes(h), `Missing script CSP hash ${h} in hosting/bodock/_headers`);
  }
});

test('R36 hosting/bdm/_headers CSP SHA-256 hashes match hosting/bdm/index.html and include meal cache', () => {
  const html = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/index.html'), 'utf8');
  const headers = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/_headers'), 'utf8');
  assert.match(html, /__bdmMealCache/);
  assert.match(html, /function renderItems\(/);
  for (const h of extractInlineHashes(html, 'script')) {
    assert.ok(headers.includes(h), `Missing script CSP hash ${h} in hosting/bdm/_headers`);
  }
});

test('R36 database.rules.json restricts cloud_notes writes to non-anonymous authenticated users', () => {
  const rules = JSON.parse(fs.readFileSync(path.join(repoRoot, 'database.rules.json'), 'utf8'));
  const cloudNotes = rules.rules?.cloud_notes?.['$room_key'];
  assert.ok(cloudNotes, 'cloud_notes/$room_key rule must exist');
  assert.match(String(cloudNotes['.write']), /auth\.token\.email != null/);
  assert.ok(cloudNotes['.validate'], 'cloud_notes/$room_key must define .validate');
});

test('R36 dead assets removed and bodock-cli mirror diff is 0', () => {
  assert.equal(fs.existsSync(path.join(repoRoot, 'hosting/bdo/_deprecated')), false);
  assert.equal(fs.existsSync(path.join(repoRoot, 'hosting/bodock/sdk/bodock-sdk-v0.7.0.0.zip')), false);
  const a = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-cli.mjs'));
  const b = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/sdk/bodock-cli.mjs'));
  assert.equal(Buffer.compare(a, b), 0, 'sdk/bodock-sdk/bodock-cli.mjs and hosting/bodock/sdk/bodock-cli.mjs must match');
});
