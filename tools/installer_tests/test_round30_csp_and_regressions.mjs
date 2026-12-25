import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

function inlineScriptHashes(htmlPath) {
  const raw = fs.readFileSync(path.join(repoRoot, htmlPath), 'utf8');
  const hashes = [];
  const re = /<script([^>]*)>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(raw)) !== null) {
    if (/\bsrc\s*=/i.test(m[1])) continue;
    if (m[2].trim().length === 0) continue;
    const h = crypto.createHash('sha256').update(m[2], 'utf8').digest('base64');
    hashes.push(`'sha256-${h}'`);
  }
  return hashes;
}

test('BDK-R30-03: All 8 static hosting _headers enforce CSP, HSTS, Permissions-Policy and exact inline script hashes', () => {
  const sites = ['bdm', 'bdo', 'bodock', 'bodock-admin', 'bodock-login', 'bodock-shell', 'boteach', 'install'];
  for (const site of sites) {
    const hdr = fs.readFileSync(path.join(repoRoot, 'hosting', site, '_headers'), 'utf8');
    assert.match(hdr, /Content-Security-Policy:/, `${site}/_headers must set CSP`);
    assert.match(hdr, /Strict-Transport-Security:\s*max-age=31536000/, `${site}/_headers must set HSTS`);
    assert.match(hdr, /Permissions-Policy:/, `${site}/_headers must set Permissions-Policy`);
    assert.match(hdr, /object-src 'none'/, `${site}/_headers must set object-src 'none'`);
    assert.match(hdr, /base-uri 'self'/, `${site}/_headers must set base-uri 'self'`);
    assert.match(hdr, /form-action 'self'/, `${site}/_headers must set form-action 'self'`);
  }

  // Loopback-fetching sites must NOT set upgrade-insecure-requests
  for (const loopbackSite of ['install', 'bodock-login']) {
    const hdr = fs.readFileSync(path.join(repoRoot, 'hosting', loopbackSite, '_headers'), 'utf8');
    assert.doesNotMatch(hdr, /upgrade-insecure-requests/, `${loopbackSite} must not upgrade http://127.0.0.1 loopback`);
  }

  // Verify exact inline script SHA-256 hashes match current HTML files
  const hashChecks = [
    ['hosting/bdm/_headers', 'hosting/bdm/index.html'],
    ['hosting/bdo/_headers', 'hosting/bdo/index.html'],
    ['hosting/bdo/_headers', 'hosting/bdo/pdf-pen/index.html'],
    ['hosting/bodock/_headers', 'hosting/bodock/index.html'],
    ['hosting/bodock/_headers', 'hosting/bodock/join/index.html'],
    ['hosting/bodock/_headers', 'hosting/bodock/web-modules/meal/index.html'],
    ['hosting/bodock/_headers', 'hosting/bodock/web-modules/msgdock/index.html'],
    ['hosting/bodock-admin/_headers', 'hosting/bodock-admin/index.html'],
    ['hosting/bodock-login/_headers', 'hosting/bodock-login/index.html'],
    ['hosting/bodock-login/_headers', 'hosting/bodock-login/sso.html'],
    ['hosting/bodock-shell/_headers', 'hosting/bodock-shell/index.html'],
  ];
  for (const [hdrRel, htmlRel] of hashChecks) {
    const hdr = fs.readFileSync(path.join(repoRoot, hdrRel), 'utf8');
    for (const h of inlineScriptHashes(htmlRel)) {
      assert.ok(hdr.includes(h), `${hdrRel} missing inline script hash ${h} for ${htmlRel}`);
    }
  }

  // bodock-login /sso and /sso.html must be embeddable via frame-ancestors
  const loginHdr = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/_headers'), 'utf8');
  assert.match(loginHdr, /^\/sso$/m);
  assert.match(loginHdr, /^\/sso\.html$/m);

  // clouddock uses meta CSP without creating hosting/clouddock/_headers (Track AI parity)
  assert.equal(fs.existsSync(path.join(repoRoot, 'hosting/clouddock/_headers')), false);
  for (const rel of ['hosting/clouddock/index.html', 'hosting/clouddock/connect/index.html']) {
    const html = fs.readFileSync(path.join(repoRoot, rel), 'utf8');
    assert.match(html, /http-equiv="Content-Security-Policy"/);
  }
});

test('BDK-R30-05: R28 3 minor observations remediated (handleOtpConnect, startCountdown, bdm inline meal status)', () => {
  const connect = fs.readFileSync(path.join(repoRoot, 'hosting/clouddock/connect/index.html'), 'utf8');
  assert.match(connect, /function stopCountdown\(\)/);
  assert.match(connect, /typeof expiresAtMs !== "number" \|\| !Number\.isFinite\(expiresAtMs\)/);
  assert.match(connect, /if \(!isCompleted && !isRejected && !isExpired\)/);
  assert.match(connect, /async function handleOtpConnect\(\) \{\s*if \(isSubmitting \|\| isCompleted\) return;/);
  assert.match(connect, /schoolId: String\(schoolId \|\| ""\)\.slice\(0, 48\)/);
  assert.match(connect, /device: String\(deviceLabel \|\| `Cloud #\$\{decoded\.cloudId\}`\)\.slice\(0, 64\)/);

  const bdm = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/index.html'), 'utf8');
  assert.match(bdm, /id="mealCallStatus"/);
  const mealHandler = bdm.slice(bdm.indexOf("document.getElementById('btnSendMealCall')"), bdm.indexOf("// 4. MSG"));
  assert.match(mealHandler, /setMealStatus\(/);
  assert.doesNotMatch(mealHandler, /\balert\(/, 'btnSendMealCall must use inline status instead of alert() blocked by bdo iframe sandbox');
});

test('BDK-R30-07: Cross-regression guards across class web, SSO, SDK CLI, and install app', () => {
  const classWeb = fs.readFileSync(path.join(repoRoot, 'apps/bodock_class/web/index.html'), 'utf8');
  assert.match(classWeb, /var allowedOrigin = new URL\(rule\.origin\)\.origin;/);
  assert.match(classWeb, /if \(url\.origin !== allowedOrigin\) return;/);

  const ssoClient = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/sso-client.js'), 'utf8');
  assert.match(ssoClient, /Number\.isFinite\(timeoutMs\) && timeoutMs > 0/);

  const loginHtml = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/index.html'), 'utf8');
  assert.match(loginHtml, /isLoopbackReferrer/);
  assert.match(loginHtml, /\.finally\(showLoggedOut\)/);

  const cli = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  assert.match(cli, /'X-Content-Type-Options': 'nosniff'/);
  assert.match(cli, /Entry symlink escapes module directory/);
  assert.match(cli, /Entry path must be a regular file/);

  const installApp = fs.readFileSync(path.join(repoRoot, 'hosting/install/app.js'), 'utf8');
  assert.match(installApp, /function safeHttpsUrl\(/);
  assert.match(installApp, /itemObj\.sha256 = plat\.sha256\.trim\(\)\.toLowerCase\(\)/);
});
