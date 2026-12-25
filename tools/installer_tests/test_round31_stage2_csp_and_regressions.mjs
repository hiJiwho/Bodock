import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import vm from 'node:vm';

const REPO_ROOT = path.resolve(import.meta.dirname, '..', '..');

function sha256Csp(content) {
  return `'sha256-${crypto.createHash('sha256').update(content, 'utf8').digest('base64')}'`;
}

function extractInlineTags(html, tag) {
  const re = new RegExp(`<${tag}\\b([^>]*)>([\\s\\S]*?)<\\/${tag}>`, 'gi');
  const out = [];
  let m;
  while ((m = re.exec(html)) !== null) {
    if (tag === 'script' && /\bsrc\s*=/i.test(m[1])) continue;
    out.push(m[2]);
  }
  return out;
}

function stripScriptsAndStyles(html) {
  return html
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, '');
}

function parseHeaderBlocks(text) {
  const blocks = new Map();
  let current = null;
  for (const rawLine of text.split(/\r?\n/)) {
    if (!rawLine.trim()) continue;
    if (!rawLine.startsWith(' ') && !rawLine.startsWith('\t')) {
      current = rawLine.trim();
      blocks.set(current, []);
    } else if (current) {
      blocks.get(current).push(rawLine.trim());
    }
  }
  return blocks;
}

function getCsp(lines) {
  const line = (lines || []).find((l) => l.startsWith('Content-Security-Policy:'));
  return line ? line.slice('Content-Security-Policy:'.length).trim() : '';
}

test('BDK-R31-01: deploy-web.yml and functions/package.json run full Functions + Hosting/CSP suites', () => {
  const deployYml = fs.readFileSync(path.join(REPO_ROOT, '.github/workflows/deploy-web.yml'), 'utf8');
  assert.match(deployYml, /node --test test\/\*\.test\.mjs/, 'deploy-web.yml must run all functions/test/*.test.mjs');
  assert.ok(deployYml.includes('tools/installer_tests/test_round29_sdk_and_hosting.mjs'));
  assert.ok(deployYml.includes('tools/installer_tests/test_round30_csp_and_regressions.mjs'));
  assert.ok(deployYml.includes('tools/installer_tests/test_round31_stage2_csp_and_regressions.mjs'));
  assert.ok(deployYml.includes("'tools/installer_tests/**'"));

  const pkg = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'functions/package.json'), 'utf8'));
  assert.ok(pkg.scripts.test.includes('test/round29_cloud_auth.test.mjs'));
  assert.ok(pkg.scripts.test.includes('test/round30_deep_audit.test.mjs'));
  assert.ok(pkg.scripts.test.includes('test/round31_deep_audit.test.mjs'));
});

test('BDK-R31-02: bodock-login enforces Stage-2 CSP with exact per-route script & style SHA-256 hashes', () => {
  const indexHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock-login/index.html'), 'utf8');
  const ssoHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock-login/sso.html'), 'utf8');
  const headersRaw = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock-login/_headers'), 'utf8');
  const blocks = parseHeaderBlocks(headersRaw);

  // Zero inline style= or on*= attributes in markup
  const indexMarkup = stripScriptsAndStyles(indexHtml);
  const ssoMarkup = stripScriptsAndStyles(ssoHtml);
  assert.doesNotMatch(indexMarkup, /\bstyle\s*=/i, 'bodock-login/index.html must have zero inline style= attrs');
  assert.doesNotMatch(indexMarkup, /\bon[a-z]+\s*=/i, 'bodock-login/index.html must have zero inline on*= attrs');
  assert.doesNotMatch(ssoMarkup, /\bstyle\s*=/i, 'bodock-login/sso.html must have zero inline style= attrs');
  assert.doesNotMatch(ssoMarkup, /\bon[a-z]+\s*=/i, 'bodock-login/sso.html must have zero inline on*= attrs');

  const rootCsp = getCsp(blocks.get('/*'));
  assert.ok(rootCsp, '/* must define CSP');
  assert.ok(!rootCsp.includes("'unsafe-inline'"), '/* Stage-2 CSP must not contain unsafe-inline');
  assert.ok(rootCsp.includes("script-src-attr 'none'"));
  assert.ok(rootCsp.includes("style-src-attr 'none'"));
  assert.ok(rootCsp.includes("worker-src 'none'"));
  assert.ok(rootCsp.includes("manifest-src 'none'"));
  assert.ok(rootCsp.includes("media-src 'none'"));
  assert.ok(rootCsp.includes("object-src 'none'"));
  assert.ok(rootCsp.includes("base-uri 'self'"));
  assert.ok(rootCsp.includes("form-action 'self'"));
  assert.ok(rootCsp.includes("frame-ancestors 'self'"));
  assert.ok(!rootCsp.includes('upgrade-insecure-requests'), '/* must preserve http://127.0.0.1 loopback callback');
  assert.ok(!headersRaw.includes('Cross-Origin-Opener-Policy: same-origin'), 'must not break OAuth popup window.opener');

  // Exact script + style hash set equality on /*
  const expectedRootScriptHashes = extractInlineTags(indexHtml, 'script').map(sha256Csp);
  const expectedRootStyleHashes = extractInlineTags(indexHtml, 'style').map(sha256Csp);
  const rootScriptDir = rootCsp.split(';').find((d) => d.trim().startsWith('script-src ')) || '';
  const rootStyleDir = rootCsp.split(';').find((d) => d.trim().startsWith('style-src ')) || '';
  const actualRootScriptHashes = rootScriptDir.match(/'sha256-[^']+'/g) || [];
  const actualRootStyleHashes = rootStyleDir.match(/'sha256-[^']+'/g) || [];
  assert.deepEqual(actualRootScriptHashes, expectedRootScriptHashes);
  assert.deepEqual(actualRootStyleHashes, expectedRootStyleHashes);

  // Exact script hash equality & zero unsafe-inline on /sso and /sso.html
  const expectedSsoHashes = extractInlineTags(ssoHtml, 'script').map(sha256Csp);
  for (const route of ['/sso', '/sso.html']) {
    const csp = getCsp(blocks.get(route));
    assert.ok(csp, `${route} must define CSP`);
    assert.ok(!csp.includes("'unsafe-inline'"), `${route} must not allow unsafe-inline`);
    assert.ok(csp.includes("default-src 'none'"));
    assert.ok(csp.includes("script-src-attr 'none'"));
    assert.ok(csp.includes("style-src 'none'"));
    assert.ok(csp.includes("style-src-attr 'none'"));
    const scriptDir = csp.split(';').find((d) => d.trim().startsWith('script-src ')) || '';
    assert.deepEqual(scriptDir.match(/'sha256-[^']+'/g) || [], expectedSsoHashes);
  }
});

test('BDK-R31-02b: bodock-login does not bleed stale restoredPending.state into fresh login URL without state', () => {
  const indexHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock-login/index.html'), 'utf8');
  assert.ok(
    indexHtml.includes("const isFreshLoginInitiation = params.has('redirect') || params.has('app') || params.has('target');"),
    'index.html must detect fresh login initiation',
  );
  assert.ok(
    indexHtml.includes("!isFreshLoginInitiation ? sanitizeOAuthState(restoredPending && restoredPending.state) : ''"),
    'fresh login URL without state must not inherit stale restoredPending.state',
  );
  // Popup postMessage fallback aligns consistently with safeRedirect
  assert.ok(
    indexHtml.includes("window.opener.postMessage(postPayload, isAllowedRedirectOrigin(activeRedirect) || 'https://fast.bodock.753210.xyz');"),
    'popup postMessage fallback origin must match safeRedirect fallback',
  );
});

test('BDK-R31-03: boteach & clouddock/connect remove inline handlers & unsafe-inline; all hosting _headers enforce script-src-attr none', () => {
  // Track AI rule: hosting/clouddock/_headers must NOT be created
  assert.equal(fs.existsSync(path.join(REPO_ROOT, 'hosting/clouddock/_headers')), false);

  // boteach
  const btHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/boteach/index.html'), 'utf8');
  const btHdr = fs.readFileSync(path.join(REPO_ROOT, 'hosting/boteach/_headers'), 'utf8');
  assert.ok(!btHtml.includes('onclick='), 'hosting/boteach/index.html must have zero onclick=');
  assert.ok(!btHdr.includes("script-src 'self' 'unsafe-inline'"), 'hosting/boteach/_headers must not allow script unsafe-inline');
  assert.ok(btHdr.includes("script-src-attr 'none'"));
  for (const h of extractInlineTags(btHtml, 'script').map(sha256Csp)) {
    assert.ok(btHdr.includes(h), `hosting/boteach/_headers missing hash ${h}`);
  }

  // clouddock/connect
  const ccHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/clouddock/connect/index.html'), 'utf8');
  assert.ok(!ccHtml.includes('onclick=') && !ccHtml.includes('oninput='), 'clouddock/connect must have zero inline handlers');
  const metaMatch = ccHtml.match(/<meta http-equiv="Content-Security-Policy" content="([^"]+)">/);
  assert.ok(metaMatch, 'clouddock/connect must have meta CSP');
  assert.ok(!metaMatch[1].includes("script-src 'self' 'unsafe-inline'"));
  assert.ok(metaMatch[1].includes("script-src-attr 'none'"));
  for (const h of extractInlineTags(ccHtml, 'script').map(sha256Csp)) {
    assert.ok(metaMatch[1].includes(h), `clouddock/connect meta CSP missing hash ${h}`);
  }

  // All remaining hosting _headers include script-src-attr 'none'
  for (const site of ['bdm', 'bdo', 'bodock', 'bodock-admin', 'bodock-shell', 'install']) {
    const hdr = fs.readFileSync(path.join(REPO_ROOT, `hosting/${site}/_headers`), 'utf8');
    assert.ok(hdr.includes("script-src-attr 'none'"), `hosting/${site}/_headers must enforce script-src-attr 'none'`);
  }
});

test('BDK-R31-10: bodock-cli mirror parity & widget.entry path-traversal guard', () => {
  const sdkCli = fs.readFileSync(path.join(REPO_ROOT, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  const hostCli = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock/sdk/bodock-cli.mjs'), 'utf8');
  assert.equal(sdkCli, hostCli, 'sdk/bodock-sdk/bodock-cli.mjs and hosting/bodock/sdk/bodock-cli.mjs must match exactly');
  assert.ok(sdkCli.includes('Widget entry escapes module directory'), 'must guard widget.entry path traversal');
  assert.ok(sdkCli.includes('Refusing to overwrite symbolic link'), 'cmdPack must refuse symlink overwrite');
});
