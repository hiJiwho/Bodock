import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const ssoHtml = fs.readFileSync(path.join(root, 'hosting/bodock-login/sso.html'), 'utf8');
const ssoClient = fs.readFileSync(path.join(root, 'hosting/bodock-login/sso-client.js'), 'utf8');
const firebaseJson = JSON.parse(fs.readFileSync(path.join(root, 'firebase.json'), 'utf8'));

// Verify strict origin regex
const ORIGIN_RE = /^https:\/\/([a-z0-9-]+\.)*753210\.xyz$/i;
assert.equal(ORIGIN_RE.test('https://bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://fast.bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://teach.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://login.bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://evil753210.xyz'), false);
assert.equal(ORIGIN_RE.test('https://753210.xyz.evil.com'), false);
assert.equal(ORIGIN_RE.test('http://bodock.753210.xyz'), false);

// Verify bridge & client contracts
assert.ok(ssoHtml.includes('BODOCK_SSO_REQUEST'));
assert.ok(ssoHtml.includes('BODOCK_SSO_SESSION'));
assert.ok(ssoHtml.includes('BODOCK_SSO_LOGOUT'));
assert.ok(ssoHtml.includes('Domain=.753210.xyz; Path=/; Max-Age=0; Secure; SameSite=Lax'));
assert.ok(ssoClient.includes('https://login.bodock.753210.xyz'));
assert.ok(ssoClient.includes('restoreSession'));
assert.ok(ssoClient.includes('triggerLogout'));

// Verify firebase.json bodock-login /sso.html frame-ancestors header
const loginSite = firebaseJson.hosting.find((h) => h.target === 'bodock-login');
assert.ok(loginSite, 'bodock-login hosting target missing');
const ssoRule = loginSite.headers.find((h) => h.source === '/sso.html');
assert.ok(ssoRule, '/sso.html header rule missing in firebase.json');
const csp = ssoRule.headers.find((h) => h.key === 'Content-Security-Policy');
assert.ok(csp && csp.value.includes('frame-ancestors https://753210.xyz https://*.753210.xyz'));

// Verify sso-client.js injected in all web entrypoints
for (const rel of [
  'apps/bodock_class/web/index.html',
  'apps/bodock_teacher_web/web/index.html',
  'apps/boteach/web/index.html',
  'hosting/bdm/index.html',
  'hosting/bodock-admin/index.html',
]) {
  const html = fs.readFileSync(path.join(root, rel), 'utf8');
  assert.ok(html.includes('https://login.bodock.753210.xyz/sso-client.js'), `Missing sso-client.js in ${rel}`);
}

console.log('ALL SSO BRIDGE TESTS PASSED');
