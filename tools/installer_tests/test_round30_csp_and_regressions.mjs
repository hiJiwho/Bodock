import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import vm from 'node:vm';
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

test('BDK-R30-10: bodock-login echoes validated OAuth state in savePendingState, popup postMessage, and redirect hash (and stays backward-compatible without state)', async () => {
  const loginHtml = fs.readFileSync(path.join(repoRoot, 'hosting/bodock-login/index.html'), 'utf8');
  assert.match(loginHtml, /function sanitizeOAuthState\(raw\)/);
  assert.match(loginHtml, /let oauthState = sanitizeOAuthState\(params\.get\('state'\)\)/);
  assert.match(loginHtml, /if \(activeState\) postPayload\.state = activeState;/);
  assert.match(loginHtml, /if \(activeState\) hashParams\.set\('state', activeState\);/);

  // Extract inline script functions and execute behavioral checks in a lightweight VM harness
  const fnSanitize = loginHtml.match(/function sanitizeOAuthState\(raw\) \{[\s\S]*?\n    \}/)[0];
  const fnSave = loginHtml.match(/function savePendingState\(meta\) \{[\s\S]*?\n    \}/)[0];
  const fnAllowed = loginHtml.match(/function isAllowedRedirectOrigin\(rawUrl\) \{[\s\S]*?\n    \}/)[0];
  const fnComplete = loginHtml.match(/async function completeRedirect\(payload, destOverride\) \{[\s\S]*?\n    \}/)[0];

  function createHarness({ initialState = '', hasOpener = false } = {}) {
    const ss = new Map();
    const ls = new Map();
    const posted = [];
    let replacedUrl = null;
    const ctx = {
      URL,
      URLSearchParams,
      Date,
      JSON,
      Boolean,
      String,
      Number,
      Set,
      console,
      setTimeout: () => 0,
      clearTimeout: () => {},
      PENDING_OAUTH_KEY: 'bodock_pending_oauth_v1',
      isCodockApp: true,
      target: 'web',
      port: '1217',
      redirect: 'https://edit.codock.753210.xyz/',
      oauthState: initialState,
      statusEl: { style: {}, textContent: '' },
      sessionStorage: { setItem: (k, v) => ss.set(k, v), getItem: (k) => ss.get(k) ?? null },
      localStorage: { setItem: (k, v) => ls.set(k, v), getItem: (k) => ls.get(k) ?? null },
      window: {
        opener: hasOpener
          ? { closed: false, postMessage: (data, origin) => posted.push({ data, origin }) }
          : null,
        close: () => {},
      },
      location: { replace: (u) => { replacedUrl = u; } },
      showAppFallback: () => {},
    };
    vm.createContext(ctx);
    vm.runInContext(`${fnSanitize}\n${fnSave}\n${fnAllowed}\n${fnComplete}`, ctx);
    return { ctx, ss, ls, posted, getReplacedUrl: () => replacedUrl };
  }

  // Case A: sanitizeOAuthState accepts valid tokens and rejects control chars / overlong strings
  const h0 = createHarness();
  assert.equal(h0.ctx.sanitizeOAuthState('codock_nonce_Ab12-._~'), 'codock_nonce_Ab12-._~');
  assert.equal(h0.ctx.sanitizeOAuthState('bad\r\nstate'), '');
  assert.equal(h0.ctx.sanitizeOAuthState('bad\x00state'), '');
  assert.equal(h0.ctx.sanitizeOAuthState('a'.repeat(257)), '');
  assert.equal(h0.ctx.sanitizeOAuthState(null), '');

  // Case B: WITH valid state — savePendingState, popup postMessage, and redirect hash all echo state
  const hPopup = createHarness({ initialState: 'codock_state_xyz123', hasOpener: true });
  hPopup.ctx.savePendingState({ target: 'web', redirect: 'https://edit.codock.753210.xyz/' });
  const savedPending = JSON.parse(hPopup.ss.get('bodock_pending_oauth_v1'));
  assert.equal(savedPending.state, 'codock_state_xyz123');

  await hPopup.ctx.completeRedirect({
    token: 'tok-1',
    idToken: 'id-1',
    name: 'Kim',
    email: 'kim@example.com',
    redirect: 'https://edit.codock.753210.xyz/',
    state: 'codock_state_xyz123',
  });
  assert.equal(hPopup.posted.length, 1);
  assert.equal(hPopup.posted[0].origin, 'https://edit.codock.753210.xyz');
  assert.equal(hPopup.posted[0].data.state, 'codock_state_xyz123');
  assert.equal(hPopup.posted[0].data.token, 'tok-1');

  const hRedirect = createHarness({ initialState: 'codock_state_xyz123', hasOpener: false });
  await hRedirect.ctx.completeRedirect({
    token: 'tok-2',
    idToken: 'id-2',
    name: 'Kim',
    email: 'kim@example.com',
    redirect: 'https://edit.codock.753210.xyz/',
    state: 'codock_state_xyz123',
  });
  const redirUrl = new URL(hRedirect.getReplacedUrl());
  const redirHash = new URLSearchParams(redirUrl.hash.replace(/^#/, ''));
  assert.equal(redirHash.get('state'), 'codock_state_xyz123');
  assert.equal(redirHash.get('token'), 'tok-2');

  // Case C: WITHOUT state (legacy callers) — state omitted cleanly in pending, popup, and redirect hash
  const hLegacyPopup = createHarness({ initialState: '', hasOpener: true });
  hLegacyPopup.ctx.savePendingState({ target: 'web', redirect: 'https://fast.bodock.753210.xyz/' });
  const savedLegacy = JSON.parse(hLegacyPopup.ss.get('bodock_pending_oauth_v1'));
  assert.equal('state' in savedLegacy, false);

  await hLegacyPopup.ctx.completeRedirect({
    token: 'tok-3',
    name: 'Lee',
    email: 'lee@example.com',
    redirect: 'https://fast.bodock.753210.xyz/',
  });
  assert.equal(hLegacyPopup.posted.length, 1);
  assert.equal('state' in hLegacyPopup.posted[0].data, false);
  assert.equal(hLegacyPopup.posted[0].data.token, 'tok-3');

  const hLegacyRedirect = createHarness({ initialState: '', hasOpener: false });
  await hLegacyRedirect.ctx.completeRedirect({
    token: 'tok-4',
    name: 'Lee',
    email: 'lee@example.com',
    redirect: 'https://fast.bodock.753210.xyz/',
  });
  const legacyRedirHash = new URLSearchParams(new URL(hLegacyRedirect.getReplacedUrl()).hash.replace(/^#/, ''));
  assert.equal(legacyRedirHash.has('state'), false);
  assert.equal(legacyRedirHash.get('token'), 'tok-4');
});
