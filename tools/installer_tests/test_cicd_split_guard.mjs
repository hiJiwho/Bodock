import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');

const CI_BODOCK_PATH = path.join(REPO_ROOT, '.github/workflows/ci-bodock-web.yml');
const CI_CODOCK_PATH = path.join(REPO_ROOT, '.github/workflows/ci-codock-web.yml');
const CD_PATH = path.join(REPO_ROOT, '.github/workflows/cd-bodock-hosting.yml');
const LEGACY_PATH = path.join(REPO_ROOT, '.github/workflows/deploy-web.yml');

function stripComments(yamlText) {
  return yamlText
    .split('\n')
    .filter((line) => !line.trimStart().startsWith('#'))
    .join('\n');
}

function extractStepRunBlock(yamlText, stepName) {
  const escaped = stepName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(`- name:\\s*${escaped}[\\s\\S]*?run:\\s*\\|\\n([\\s\\S]*?)(?=\\n\\s*- name:|$)`);
  const m = yamlText.match(re);
  assert.ok(m, `Could not extract run block for step '${stepName}'`);
  const lines = m[1].split('\n');
  const nonEmpty = lines.filter((l) => l.trim().length > 0);
  const indent = Math.min(...nonEmpty.map((l) => l.match(/^\s*/)[0].length));
  return lines.map((l) => (l.length >= indent ? l.slice(indent) : '')).join('\n');
}

test('CICD-SPLIT-01: Split CI/CD workflows exist and legacy deploy-web.yml is retired fail-closed', () => {
  assert.ok(fs.existsSync(CI_BODOCK_PATH), 'ci-bodock-web.yml must exist');
  assert.ok(fs.existsSync(CI_CODOCK_PATH), 'ci-codock-web.yml must exist');
  assert.ok(fs.existsSync(CD_PATH), 'cd-bodock-hosting.yml must exist');
  assert.ok(fs.existsSync(LEGACY_PATH), 'deploy-web.yml must exist as retired fail-closed stub');

  const legacyActive = stripComments(fs.readFileSync(LEGACY_PATH, 'utf8'));
  assert.match(legacyActive, /on:\s*\n\s+workflow_dispatch:/, 'retired deploy-web.yml must trigger on workflow_dispatch only');
  assert.doesNotMatch(legacyActive, /\bpush:/, 'retired deploy-web.yml must not trigger on push');
  assert.doesNotMatch(legacyActive, /\bpull_request:/, 'retired deploy-web.yml must not trigger on pull_request');
  assert.doesNotMatch(legacyActive, /firebase-tools|firebase\s+deploy/i, 'retired deploy-web.yml must not run firebase deploy');
  assert.doesNotMatch(legacyActive, /FIREBASE_SERVICE_ACCOUNT/, 'retired deploy-web.yml must not reference deploy secrets');
  assert.doesNotMatch(legacyActive, /hiJiwho\/Codock|Codock\/dist|npm run build:web/i, 'retired deploy-web.yml must not checkout or build Codock');
  assert.doesNotMatch(legacyActive, /jiwhosboardest/i, 'retired deploy-web.yml must not reference jiwhosboardest');
});

test('CICD-SPLIT-02: ci-bodock-web.yml runs safely on PR/feature-branch/main push with full tests, all 10 Bodock artifact paths, zero deploy secrets, and zero Codock', () => {
  const ciRaw = fs.readFileSync(CI_BODOCK_PATH, 'utf8');
  const ciActive = stripComments(ciRaw);

  // Trigger coverage: PR to main + push to all branches (feature branches + main)
  assert.match(ciActive, /pull_request:\s*\n\s+branches:\s*\[main\]/, 'ci-bodock-web.yml must run on pull_request targeting main');
  assert.match(ciActive, /push:\s*\n\s+branches:\s*\['\*\*'\]/, 'ci-bodock-web.yml must run on feature branch and main push');

  // Least privilege & isolation
  assert.match(ciActive, /permissions:\s*\n\s+contents:\s*read/, 'ci-bodock-web.yml must use top-level contents: read');
  assert.doesNotMatch(ciActive, /contents:\s*write/, 'ci-bodock-web.yml must never request contents: write');
  assert.match(ciActive, /persist-credentials:\s*false/, 'ci-bodock-web.yml must set persist-credentials: false');
  assert.match(ciActive, /group:\s*ci-bodock-web-\$\{\{\s*github\.ref\s*\}\}/, 'ci-bodock-web.yml must use dedicated CI concurrency group');
  assert.doesNotMatch(ciActive, /FIREBASE_SERVICE_ACCOUNT/, 'ci-bodock-web.yml must never access deploy service account secrets');
  assert.doesNotMatch(ciActive, /firebase-tools|firebase\s+deploy|firebase\s+hosting:/i, 'ci-bodock-web.yml must never run Firebase deploy commands');
  assert.doesNotMatch(ciActive, /hiJiwho\/Codock|Codock\/dist/i, 'ci-bodock-web.yml must be decoupled from Codock checkout/build');
  assert.doesNotMatch(ciActive, /jiwhosboardest|wrangler/i, 'ci-bodock-web.yml must not reference jiwhosboardest or Cloudflare Workers');

  // Secret gating: strictly main push only (never PR or feature branch push)
  assert.match(
    ciActive,
    /BODOCK_FIREBASE_API_KEY:\s*\$\{\{\s*github\.event_name == 'push' && github\.ref == 'refs\/heads\/main' && secrets\.BODOCK_FIREBASE_API_KEY \|\| ''\s*\}\}/,
    'ci-bodock-web.yml must prevent PR and feature-branch push runs from reading BODOCK_FIREBASE_API_KEY secret',
  );

  // Full preserved test scope (zero reduction)
  for (const requiredCmd of [
    'test -f test/bdm_cloud.test.mjs',
    'node --test test/*.test.mjs',
    'node --test tools/sso_tests/test_sso_bridge.mjs',
    'node --test tools/landing_tests/test_landing_pages.mjs',
    'node --test tools/installer_tests/test_round29_sdk_and_hosting.mjs',
    'node --test tools/installer_tests/test_round30_csp_and_regressions.mjs',
    'node --test tools/installer_tests/test_round31_stage2_csp_and_regressions.mjs',
    'node --test tools/installer_tests/test_round32_deep_audit.mjs',
    'node --test tools/installer_tests/test_cicd_split_guard.mjs',
  ]) {
    assert.ok(ciActive.includes(requiredCmd), `ci-bodock-web.yml must preserve test command: ${requiredCmd}`);
  }

  // All 10 Bodock web/hosting artifact paths restored
  for (const requiredPath of [
    'ci-dist/bodock-web',
    'ci-dist/hosting/bodock',
    'ci-dist/hosting/bdo',
    'ci-dist/hosting/codock',
    'ci-dist/hosting/bodock-login',
    'ci-dist/hosting/bodock-admin',
    'ci-dist/hosting/bodock-shell',
    'ci-dist/hosting/bdm',
    'ci-dist/hosting/clouddock',
    'ci-dist/hosting/install',
    'ci-dist/SHA256SUMS.txt',
    'ci-dist/artifact-manifest.json',
  ]) {
    assert.ok(ciActive.includes(requiredPath), `ci-bodock-web.yml must package and upload '${requiredPath}'`);
  }
  assert.ok(ciActive.includes('bundleSha256'), 'ci-bodock-web.yml must record bundleSha256');
  assert.ok(ciActive.includes('apiKeyVerified'), 'ci-bodock-web.yml must record apiKeyVerified');
  assert.ok(ciActive.includes('eligibleForLivePromotion'), 'ci-bodock-web.yml must record eligibleForLivePromotion');
});

test('CICD-SPLIT-03: ci-codock-web.yml decouples Codock/dist build/test with zero secrets and zero deploys', () => {
  const codockRaw = fs.readFileSync(CI_CODOCK_PATH, 'utf8');
  const codockActive = stripComments(codockRaw);

  assert.match(codockActive, /pull_request:\s*\n\s+branches:\s*\[main\]/, 'ci-codock-web.yml must run on pull_request targeting main');
  assert.match(codockActive, /push:\s*\n\s+branches:\s*\['\*\*'\]/, 'ci-codock-web.yml must run on feature branch and main push');
  assert.match(codockActive, /permissions:\s*\n\s+contents:\s*read/, 'ci-codock-web.yml must use top-level contents: read');
  assert.doesNotMatch(codockActive, /contents:\s*write/, 'ci-codock-web.yml must never request contents: write');
  assert.match(codockActive, /persist-credentials:\s*false/, 'ci-codock-web.yml must set persist-credentials: false');
  assert.match(codockActive, /group:\s*ci-codock-web-\$\{\{\s*github\.ref\s*\}\}/, 'ci-codock-web.yml must use dedicated Codock CI concurrency group');
  assert.match(codockActive, /repository:\s*hiJiwho\/Codock/, 'ci-codock-web.yml must checkout hiJiwho/Codock');
  assert.ok(codockActive.includes('npm install --no-audit --no-fund'), 'ci-codock-web.yml must run npm install --no-audit --no-fund');
  assert.ok(codockActive.includes('npm run build:web'), 'ci-codock-web.yml must run npm run build:web');
  assert.ok(codockActive.includes('Codock/dist'), 'ci-codock-web.yml must upload Codock/dist artifact');
  assert.doesNotMatch(codockActive, /secrets\./, 'ci-codock-web.yml must not reference any repository secrets');
  assert.doesNotMatch(codockActive, /firebase-tools|firebase\s+deploy|firebase\s+hosting:/i, 'ci-codock-web.yml must never run Firebase deploy commands');
  assert.doesNotMatch(codockActive, /jiwhosboardest|wrangler/i, 'ci-codock-web.yml must not reference jiwhosboardest or Cloudflare Workers');
});

test('CICD-SPLIT-04: cd-bodock-hosting.yml is workflow_dispatch-only, site-serialized across preview/live, and hard fail-closed in draft', () => {
  const cdRaw = fs.readFileSync(CD_PATH, 'utf8');
  const cdActive = stripComments(cdRaw);

  assert.match(cdActive, /on:\s*\n\s+workflow_dispatch:/, 'cd-bodock-hosting.yml must trigger on workflow_dispatch only');
  assert.doesNotMatch(cdActive, /\n\s*push:/, 'cd-bodock-hosting.yml must not trigger on push');
  assert.doesNotMatch(cdActive, /\n\s*pull_request:/, 'cd-bodock-hosting.yml must not trigger on pull_request');
  assert.doesNotMatch(cdActive, /\n\s*workflow_run:/, 'cd-bodock-hosting.yml must not auto-trigger on workflow_run');

  // Blocker #1: site-scoped serialization across BOTH preview & live (NO inputs.stage in group!)
  assert.match(
    cdActive,
    /group:\s*cd-bodock-hosting-\$\{\{\s*inputs\.target_site \|\| 'none'\s*\}\}/,
    'cd-bodock-hosting.yml must serialize by target_site only (without stage) so preview and live for the same site never overlap',
  );
  assert.doesNotMatch(
    cdActive,
    /group:.*inputs\.stage/,
    'cd-bodock-hosting.yml concurrency group must NOT split by inputs.stage',
  );
  assert.match(cdActive, /cancel-in-progress:\s*false/, 'cd-bodock-hosting.yml must disable cancel-in-progress');
  assert.match(cdRaw, /pending queue limit of 1/i, 'cd-bodock-hosting.yml must document pending queue limit of 1');
  assert.match(cdRaw, /No multi-site atomicity/i, 'cd-bodock-hosting.yml must document lack of multi-site atomicity');

  // Hard fail-closed checks on every real deployment job in draft
  assert.match(
    cdActive,
    /verify-ci-artifact:\s*\n\s+if:\s*\$\{\{\s*false\s*&&\s*github\.event_name == 'workflow_dispatch'\s*\}\}/,
    'verify-ci-artifact must be hard fail-closed in draft',
  );
  assert.match(
    cdActive,
    /deploy-preview:[\s\S]*?if:\s*\$\{\{\s*false\s*&&\s*github\.event_name == 'workflow_dispatch'\s*&&\s*inputs\.stage == 'preview'\s*\}\}/,
    'deploy-preview must be hard fail-closed in draft',
  );
  assert.match(
    cdActive,
    /deploy-live:[\s\S]*?if:\s*\$\{\{\s*false\s*&&\s*github\.event_name == 'workflow_dispatch'\s*&&\s*inputs\.stage == 'live'\s*\}\}/,
    'deploy-live must be hard fail-closed in draft',
  );

  // Must not auto-create unprotected GitHub Environments while unconfigured
  assert.doesNotMatch(cdActive, /^\s+environment:/m, 'cd-bodock-hosting.yml must not activate unprotected environment blocks in draft');

  // Must not invoke Firebase deploy tools, deploy secrets, Codock, jiwhosboardest, or Workers
  assert.doesNotMatch(cdActive, /firebase-tools|firebase\s+deploy|firebase\s+hosting:/i, 'cd-bodock-hosting.yml draft must not invoke firebase deploy');
  assert.doesNotMatch(cdActive, /FIREBASE_SERVICE_ACCOUNT/, 'cd-bodock-hosting.yml draft must not bind deploy service account secrets');
  assert.doesNotMatch(cdActive, /hiJiwho\/Codock|jiwhosboardest|wrangler/i, 'cd-bodock-hosting.yml must not reference Codock, jiwhosboardest, or Workers');

  // Required provenance & QA inputs
  for (const inputName of ['stage', 'target_site', 'ci_run_id', 'expected_commit_sha', 'expected_artifact_sha256', 'qa_verification_ref']) {
    assert.ok(cdActive.includes(`${inputName}:`), `cd-bodock-hosting.yml must define input '${inputName}'`);
  }
});

test('CICD-SPLIT-05: API key verification & manifest generation fail closed on missing/unembedded key and never mark unverified artifacts live-eligible', () => {
  const ciRaw = fs.readFileSync(CI_BODOCK_PATH, 'utf8');
  const verifyScript = extractStepRunBlock(
    ciRaw,
    'Verify BODOCK_FIREBASE_API_KEY in Bo-dock Web bundle (fail-closed on main push)',
  );
  const manifestStep = extractStepRunBlock(
    ciRaw,
    'Generate Immutable Artifact Digest & Provenance Manifest',
  );
  const pyMatch = manifestStep.match(/python3 - <<'PY'\n([\s\S]*?)\nPY/);
  assert.ok(pyMatch, 'Manifest step must contain embedded Python generator');
  const manifestPy = pyMatch[1];

  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cicd-guard-'));
  try {
    const bundleDir = path.join(tmpRoot, 'build/web');
    fs.mkdirSync(bundleDir, { recursive: true });
    fs.mkdirSync(path.join(tmpRoot, 'ci-dist'), { recursive: true });
    fs.writeFileSync(path.join(tmpRoot, 'ci-dist/SHA256SUMS.txt'), 'deadbeef  bodock-web/main.dart.js\n');
    const dummyKey = 'AIzaSyTestFakeKeyForUnitCheck12345';
    fs.writeFileSync(path.join(bundleDir, 'main.dart.js'), `window.__cfg="${dummyKey}";`);

    const runVerify = (envOverrides) => {
      const outFile = path.join(tmpRoot, `gh-out-${Math.random().toString(36).slice(2)}.txt`);
      fs.writeFileSync(outFile, '');
      const res = spawnSync('bash', ['-c', `cd "$TEST_CWD"\n${verifyScript}`], {
        cwd: tmpRoot,
        env: { ...process.env, TEST_CWD: tmpRoot, GITHUB_OUTPUT: outFile, ...envOverrides },
        encoding: 'utf8',
      });
      const outputs = Object.fromEntries(
        fs
          .readFileSync(outFile, 'utf8')
          .trim()
          .split('\n')
          .filter(Boolean)
          .map((line) => line.split('=')),
      );
      return { status: res.status, stdout: res.stdout, stderr: res.stderr, outputs };
    };

    const runManifest = (envOverrides) => {
      const res = spawnSync('python3', ['-c', manifestPy], {
        cwd: tmpRoot,
        env: {
          ...process.env,
          GITHUB_RUN_ID: '12345',
          GITHUB_RUN_ATTEMPT: '1',
          GITHUB_SHA: 'a'.repeat(40),
          ...envOverrides,
        },
        encoding: 'utf8',
      });
      const manifestPath = path.join(tmpRoot, 'ci-dist/artifact-manifest.json');
      const manifest =
        res.status === 0 && fs.existsSync(manifestPath)
          ? JSON.parse(fs.readFileSync(manifestPath, 'utf8'))
          : null;
      return { status: res.status, stdout: res.stdout, stderr: res.stderr, manifest };
    };

    // Case 1: main push with MISSING secret -> MUST FAIL CLOSED (exit 1) & api_key_verified=false
    const mainMissing = runVerify({
      GITHUB_EVENT_NAME: 'push',
      GITHUB_REF: 'refs/heads/main',
      BODOCK_FIREBASE_API_KEY: '',
    });
    assert.notEqual(mainMissing.status, 0, 'main push with missing API key must fail closed');
    assert.equal(mainMissing.outputs.api_key_verified, 'false');
    assert.equal(mainMissing.outputs.api_key_status, 'missing_secret');

    // Defense-in-depth: manifest generator also refuses main push when API_KEY_VERIFIED != true
    const mainManifestUnverified = runManifest({
      GITHUB_EVENT_NAME: 'push',
      GITHUB_REF: 'refs/heads/main',
      API_KEY_VERIFIED: 'false',
      API_KEY_STATUS: 'missing_secret',
    });
    assert.notEqual(mainManifestUnverified.status, 0, 'manifest generator must refuse unverified main push');

    // Case 2: main push with key NOT embedded in main.dart.js -> MUST FAIL CLOSED (exit 1)
    const mainUnembedded = runVerify({
      GITHUB_EVENT_NAME: 'push',
      GITHUB_REF: 'refs/heads/main',
      BODOCK_FIREBASE_API_KEY: 'AIzaSyDifferentKeyNotInBundle99999',
    });
    assert.notEqual(mainUnembedded.status, 0, 'main push with unembedded API key must fail closed');
    assert.equal(mainUnembedded.outputs.api_key_verified, 'false');
    assert.equal(mainUnembedded.outputs.api_key_status, 'not_embedded');

    // Case 3: pull_request / feature branch push without secret -> passes CI safely, eligibleForLivePromotion=false
    for (const [ev, ref] of [
      ['pull_request', 'refs/pull/383/merge'],
      ['push', 'refs/heads/draft/cicd-split-bodock-hosting-2027-01-01'],
    ]) {
      const nonMain = runVerify({
        GITHUB_EVENT_NAME: ev,
        GITHUB_REF: ref,
        BODOCK_FIREBASE_API_KEY: '',
      });
      assert.equal(nonMain.status, 0, `${ev} (${ref}) without secret should pass CI cleanly`);
      assert.equal(nonMain.outputs.api_key_verified, 'false');
      assert.equal(nonMain.outputs.api_key_status, 'skipped_non_main_push');

      const nonMainManifest = runManifest({
        GITHUB_EVENT_NAME: ev,
        GITHUB_REF: ref,
        API_KEY_VERIFIED: nonMain.outputs.api_key_verified,
        API_KEY_STATUS: nonMain.outputs.api_key_status,
      });
      assert.equal(nonMainManifest.status, 0);
      assert.equal(nonMainManifest.manifest.apiKeyVerified, false);
      assert.equal(nonMainManifest.manifest.eligibleForLivePromotion, false);
    }

    // Case 4: main push with verified embedded key -> passes & eligibleForLivePromotion=true
    const mainOk = runVerify({
      GITHUB_EVENT_NAME: 'push',
      GITHUB_REF: 'refs/heads/main',
      BODOCK_FIREBASE_API_KEY: dummyKey,
    });
    assert.equal(mainOk.status, 0, 'main push with embedded API key should pass');
    assert.equal(mainOk.outputs.api_key_verified, 'true');
    assert.equal(mainOk.outputs.api_key_status, 'verified');

    const mainOkManifest = runManifest({
      GITHUB_EVENT_NAME: 'push',
      GITHUB_REF: 'refs/heads/main',
      API_KEY_VERIFIED: mainOk.outputs.api_key_verified,
      API_KEY_STATUS: mainOk.outputs.api_key_status,
    });
    assert.equal(mainOkManifest.status, 0);
    assert.equal(mainOkManifest.manifest.apiKeyVerified, true);
    assert.equal(mainOkManifest.manifest.eligibleForLivePromotion, true);
  } finally {
    fs.rmSync(tmpRoot, { recursive: true, force: true });
  }
});
