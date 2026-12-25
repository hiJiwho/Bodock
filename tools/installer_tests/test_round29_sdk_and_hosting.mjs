import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

test('sdk/bodock-sdk mirrors cleanly to hosting/bodock/sdk', () => {
  for (const name of ['bodock-sdk.js', 'bodock-sdk.mjs', 'bodock-sdk.d.ts', 'bodock-cli.mjs']) {
    const src = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk', name), 'utf8');
    const dst = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/sdk', name), 'utf8');
    assert.equal(dst, src, `Mirror mismatch for ${name}`);
  }
});

test('bodock-sdk enforces fail-closed postMessage origin/source and exposes os API', () => {
  const umd = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-sdk.js'), 'utf8');
  const esm = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-sdk.mjs'), 'utf8');
  const dts = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-sdk.d.ts'), 'utf8');

  assert.match(umd, /ev\.source !== window\.parent/);
  assert.match(umd, /os\.openUrl/);
  assert.match(umd, /os\.openDeepLink/);
  assert.doesNotMatch(umd, /\/https\?:\\\/\\\//);
  assert.match(esm, /export const os = sdk\.os;/);
  assert.match(dts, /openDeepLink\(url: string/);
});

test('bodock-cli hardens dev server path traversal and HTTPS check', () => {
  const cli = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  assert.match(cli, /decodeURIComponent/);
  assert.match(cli, /&lt;/);
  assert.match(cli, /new URL\(trimmedUrl\)/);
});

test('firebase.bodock-os.json and non-PR331 _headers include baseline security headers', () => {
  const fbOs = JSON.parse(fs.readFileSync(path.join(repoRoot, 'firebase.bodock-os.json'), 'utf8'));
  assert.equal(fbOs.hosting.length, 4);
  for (const site of fbOs.hosting) {
    assert.ok(Array.isArray(site.headers) && site.headers.length > 0, `Missing headers on ${site.site}`);
    const keys = site.headers[0].headers.map((h) => h.key);
    assert.ok(keys.includes('X-Content-Type-Options'));
    assert.ok(keys.includes('Referrer-Policy'));
    assert.ok(keys.includes('X-Frame-Options'));
  }

  for (const dir of ['bdm', 'bdo', 'bodock-admin', 'bodock-login', 'bodock-shell', 'boteach']) {
    const hdr = fs.readFileSync(path.join(repoRoot, 'hosting', dir, '_headers'), 'utf8');
    assert.match(hdr, /X-Content-Type-Options:\s*nosniff/);
    assert.match(hdr, /Referrer-Policy:\s*strict-origin-when-cross-origin/);
    assert.match(hdr, /X-Frame-Options:\s*(DENY|SAMEORIGIN)/);
  }
});

test('hosting/bdm, hosting/bodock-login, and hosting/clouddock hardening checks', () => {
  const bdm = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/index.html'), 'utf8');
  assert.match(bdm, /\/\^\[A-Za-z0-9_-\]\{6,64\}\$\//);
  assert.match(bdm, /Array\.isArray\(j\.timetable/);

  const login = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/index.html'), 'utf8');
  assert.match(login, /parsed\.username \|\| parsed\.password/);
  assert.match(login, /firebase\.auth\(\)\.signOut\(\)/);

  const sso = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/sso.html'), 'utf8');
  assert.match(sso, /session\.accessToken \|\| session\.idToken/);

  const clouddock = fs.readFileSync(path.join(repoRoot, 'hosting/clouddock/index.html'), 'utf8');
  assert.doesNotMatch(clouddock, /rel="noopener"/);
  assert.match(clouddock, /rel="noopener noreferrer"/);
});
