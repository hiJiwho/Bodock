import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..', '..');

function extractInlineHashes(html, tag) {
  const hashes = [];
  const re = new RegExp(`<${tag}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${tag}>`, 'gi');
  let m;
  while ((m = re.exec(html)) !== null) {
    const body = m[1];
    if (!body || !body.trim()) continue;
    const h = crypto.createHash('sha256').update(body, 'utf8').digest('base64');
    hashes.push(`'sha256-${h}'`);
  }
  return hashes;
}

test('BDK-R37-06: hosting/bodock/index.html & hosting/bdm/index.html unify Bodock copy and keep CSP SHA-256 synchronized', () => {
  const bodockHtml = fs.readFileSync(path.join(rootDir, 'hosting/bodock/index.html'), 'utf8');
  const bodockHeaders = fs.readFileSync(path.join(rootDir, 'hosting/bodock/_headers'), 'utf8');
  assert.match(bodockHtml, /Bodock 스토어에 바로 등록하세요\./);
  assert.doesNotMatch(bodockHtml, /Bo-dock 스토어/);

  for (const h of extractInlineHashes(bodockHtml, 'style')) {
    assert.ok(bodockHeaders.includes(h), `hosting/bodock/_headers missing style hash ${h}`);
  }
  for (const h of extractInlineHashes(bodockHtml, 'script')) {
    assert.ok(bodockHeaders.includes(h), `hosting/bodock/_headers missing script hash ${h}`);
  }

  const bdmHtml = fs.readFileSync(path.join(rootDir, 'hosting/bdm/index.html'), 'utf8');
  const bdmHeaders = fs.readFileSync(path.join(rootDir, 'hosting/bdm/_headers'), 'utf8');
  assert.match(bdmHtml, /<title>BDM — Bodock Web Module Runtime<\/title>/);
  for (const h of extractInlineHashes(bdmHtml, 'style')) {
    assert.ok(bdmHeaders.includes(h), `hosting/bdm/_headers missing style hash ${h}`);
  }
  for (const h of extractInlineHashes(bdmHtml, 'script')) {
    assert.ok(bdmHeaders.includes(h), `hosting/bdm/_headers missing script hash ${h}`);
  }
});

test('BDK-R37-06: sdk/bodock-sdk/bodock-cli.mjs and hosting/bodock/sdk/bodock-cli.mjs remain byte-for-byte identical', () => {
  const a = fs.readFileSync(path.join(rootDir, 'sdk/bodock-sdk/bodock-cli.mjs'));
  const b = fs.readFileSync(path.join(rootDir, 'hosting/bodock/sdk/bodock-cli.mjs'));
  assert.equal(Buffer.compare(a, b), 0, 'bodock-cli.mjs mirrors diverged');
});
