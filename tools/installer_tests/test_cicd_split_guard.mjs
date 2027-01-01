import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');

const CI_PATH = path.join(REPO_ROOT, '.github/workflows/ci-bodock-web.yml');
const CD_PATH = path.join(REPO_ROOT, '.github/workflows/cd-bodock-hosting.yml');
const LEGACY_PATH = path.join(REPO_ROOT, '.github/workflows/deploy-web.yml');

function stripComments(yamlText) {
  return yamlText
    .split('\n')
    .filter((line) => !line.trimStart().startsWith('#'))
    .join('\n');
}

test('CICD-SPLIT-01: CI and CD workflow files exist and legacy deploy-web.yml is retired fail-closed', () => {
  assert.ok(fs.existsSync(CI_PATH), 'ci-bodock-web.yml must exist');
  assert.ok(fs.existsSync(CD_PATH), 'cd-bodock-hosting.yml must exist');
  assert.ok(fs.existsSync(LEGACY_PATH), 'deploy-web.yml must exist as retired fail-closed stub');

  const legacyActive = stripComments(fs.readFileSync(LEGACY_PATH, 'utf8'));
  assert.match(legacyActive, /on:\s*\n\s+workflow_dispatch:/, 'retired deploy-web.yml must trigger on workflow_dispatch only');
  assert.doesNotMatch(legacyActive, /\bpush:/, 'retired deploy-web.yml must not trigger on push');
  assert.doesNotMatch(legacyActive, /\bpull_request:/, 'retired deploy-web.yml must not trigger on pull_request');
  assert.doesNotMatch(legacyActive, /firebase-tools|firebase\s+deploy/i, 'retired deploy-web.yml must not run firebase deploy');
  assert.doesNotMatch(legacyActive, /FIREBASE_SERVICE_ACCOUNT/, 'retired deploy-web.yml must not reference deploy secrets');
  assert.doesNotMatch(legacyActive, /hiJiwho\/Codock|Codock/i, 'retired deploy-web.yml must not reference Codock');
  assert.doesNotMatch(legacyActive, /jiwhosboardest/i, 'retired deploy-web.yml must not reference jiwhosboardest');
});

test('CICD-SPLIT-02: ci-bodock-web.yml is strictly read-only CI with zero deploy secrets, zero Codock, and immutable artifact digest', () => {
  const ciRaw = fs.readFileSync(CI_PATH, 'utf8');
  const ciActive = stripComments(ciRaw);

  assert.match(ciActive, /permissions:\s*\n\s+contents:\s*read/, 'ci-bodock-web.yml must use top-level contents: read');
  assert.doesNotMatch(ciActive, /contents:\s*write/, 'ci-bodock-web.yml must never request contents: write');
  assert.match(ciActive, /persist-credentials:\s*false/, 'ci-bodock-web.yml must set persist-credentials: false');
  assert.match(ciActive, /group:\s*ci-bodock-web-\$\{\{\s*github\.ref\s*\}\}/, 'ci-bodock-web.yml must use dedicated CI concurrency group');
  assert.doesNotMatch(ciActive, /FIREBASE_SERVICE_ACCOUNT/, 'ci-bodock-web.yml must never access deploy service account secrets');
  assert.doesNotMatch(ciActive, /firebase-tools|firebase\s+deploy|firebase\s+hosting:/i, 'ci-bodock-web.yml must never run Firebase deploy commands');
  assert.doesNotMatch(ciActive, /hiJiwho\/Codock|Codock\/dist/i, 'ci-bodock-web.yml must be decoupled from Codock');
  assert.doesNotMatch(ciActive, /jiwhosboardest|wrangler/i, 'ci-bodock-web.yml must not reference jiwhosboardest or Cloudflare Workers');
  assert.match(
    ciActive,
    /BODOCK_FIREBASE_API_KEY:\s*\$\{\{\s*github\.event_name == 'push' && github\.ref == 'refs\/heads\/main' && secrets\.BODOCK_FIREBASE_API_KEY \|\| ''\s*\}\}/,
    'ci-bodock-web.yml must prevent pull_request runs from reading BODOCK_FIREBASE_API_KEY secret',
  );
  assert.ok(ciActive.includes('SHA256SUMS.txt'), 'ci-bodock-web.yml must generate SHA256SUMS.txt');
  assert.ok(ciActive.includes('artifact-manifest.json'), 'ci-bodock-web.yml must generate artifact-manifest.json');
  assert.ok(ciActive.includes('bundleSha256'), 'ci-bodock-web.yml must record bundleSha256');
  assert.ok(ciActive.includes('eligibleForLivePromotion'), 'ci-bodock-web.yml must flag main-push live eligibility');
});

test('CICD-SPLIT-03: cd-bodock-hosting.yml is workflow_dispatch-only and hard fail-closed for both preview and live in draft', () => {
  const cdRaw = fs.readFileSync(CD_PATH, 'utf8');
  const cdActive = stripComments(cdRaw);

  assert.match(cdActive, /on:\s*\n\s+workflow_dispatch:/, 'cd-bodock-hosting.yml must trigger on workflow_dispatch only');
  assert.doesNotMatch(cdActive, /\n\s*push:/, 'cd-bodock-hosting.yml must not trigger on push');
  assert.doesNotMatch(cdActive, /\n\s*pull_request:/, 'cd-bodock-hosting.yml must not trigger on pull_request');
  assert.doesNotMatch(cdActive, /\n\s*workflow_run:/, 'cd-bodock-hosting.yml must not auto-trigger on workflow_run');

  assert.match(cdActive, /group:\s*cd-bodock-hosting-/, 'cd-bodock-hosting.yml must use dedicated site-serialized CD concurrency group');
  assert.match(cdActive, /cancel-in-progress:\s*false/, 'cd-bodock-hosting.yml must disable cancel-in-progress');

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
