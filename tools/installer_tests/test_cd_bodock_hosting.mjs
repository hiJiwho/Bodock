import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

import {
  ALLOWED_PROJECT_ID,
  REQUIRED_ARTIFACT_NAME,
  REQUIRED_WORKFLOW_FILE,
  REQUIRED_WORKFLOW_PATH,
  buildDeployPlan,
  createPreviewQaAttestation,
  sha256Buffer,
  verifyCiArtifactProvenance,
  verifyPreviewQaAttestation,
} from '../../scripts/cd_bodock_hosting.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const SCRIPT_PATH = path.join(REPO_ROOT, 'scripts/cd_bodock_hosting.mjs');
const CD_YML_PATH = path.join(REPO_ROOT, '.github/workflows/cd-bodock-hosting.yml');

const SAMPLE_SHA = 'beb50f8cd0a2d3bec1b07450f559a7ef53d5b935';
const SAMPLE_RUN_ID = '53108771936';
const SAMPLE_ARTIFACT_ID = '987654321';

function createFakeVerifiedArtifactFixture(rootDir, overrides = {}) {
  const artifactDir = path.join(rootDir, 'artifact');
  fs.mkdirSync(path.join(artifactDir, 'bodock-web'), { recursive: true });
  fs.mkdirSync(path.join(artifactDir, 'hosting/bodock'), { recursive: true });
  fs.mkdirSync(path.join(artifactDir, 'hosting/install'), { recursive: true });
  fs.mkdirSync(path.join(artifactDir, 'hosting/clouddock/.well-known'), { recursive: true });

  fs.writeFileSync(path.join(artifactDir, 'bodock-web/main.dart.js'), 'window.__bodock="ok";');
  fs.writeFileSync(path.join(artifactDir, 'hosting/bodock/index.html'), '<!doctype html><title>Bodock</title>');
  fs.writeFileSync(path.join(artifactDir, 'hosting/install/index.html'), '<!doctype html><title>Install</title>');
  fs.copyFileSync(
    path.join(REPO_ROOT, 'hosting/clouddock/.well-known/assetlinks.json'),
    path.join(artifactDir, 'hosting/clouddock/.well-known/assetlinks.json'),
  );
  fs.copyFileSync(
    path.join(REPO_ROOT, 'hosting/clouddock/.well-known/webauthn'),
    path.join(artifactDir, 'hosting/clouddock/.well-known/webauthn'),
  );

  const relFiles = [
    'bodock-web/main.dart.js',
    'hosting/bodock/index.html',
    'hosting/clouddock/.well-known/assetlinks.json',
    'hosting/clouddock/.well-known/webauthn',
    'hosting/install/index.html',
  ].sort();

  const sumsLines = relFiles.map((rel) => {
    const digest = sha256Buffer(fs.readFileSync(path.join(artifactDir, rel)));
    return `${digest}  ${rel}`;
  });
  const sumsText = `${sumsLines.join('\n')}\n`;
  fs.writeFileSync(path.join(artifactDir, 'SHA256SUMS.txt'), sumsText, 'utf8');
  const bundleSha256 = sha256Buffer(Buffer.from(sumsText, 'utf8'));

  const manifest = {
    workflow: REQUIRED_WORKFLOW_FILE,
    runId: SAMPLE_RUN_ID,
    runAttempt: '1',
    commitSha: SAMPLE_SHA,
    ref: 'refs/heads/main',
    eventName: 'push',
    apiKeyVerified: true,
    apiKeyVerificationStatus: 'verified',
    eligibleForLivePromotion: true,
    includedPaths: ['bodock-web', 'hosting/bodock', 'hosting/clouddock', 'hosting/install'],
    allowedHiddenFiles: [
      'hosting/clouddock/.well-known/assetlinks.json',
      'hosting/clouddock/.well-known/webauthn',
    ],
    bundleSha256,
    ...overrides.manifest,
  };
  fs.writeFileSync(path.join(artifactDir, 'artifact-manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');

  const runMeta = {
    id: Number(SAMPLE_RUN_ID),
    path: REQUIRED_WORKFLOW_PATH,
    event: 'push',
    head_branch: 'main',
    status: 'completed',
    conclusion: 'success',
    head_sha: SAMPLE_SHA,
    ...overrides.runMeta,
  };

  const artifactMeta = {
    id: Number(SAMPLE_ARTIFACT_ID),
    name: REQUIRED_ARTIFACT_NAME,
    expired: false,
    workflow_run: {
      id: Number(SAMPLE_RUN_ID),
      head_sha: SAMPLE_SHA,
      head_branch: 'main',
    },
    ...overrides.artifactMeta,
  };

  return { artifactDir, bundleSha256, runMeta, artifactMeta, manifest };
}

test('CD-IMPL-01: verifyCiArtifactProvenance succeeds on valid main push CI artifact via API and CLI', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cd-01-'));
  try {
    const fx = createFakeVerifiedArtifactFixture(tmp);
    const res = verifyCiArtifactProvenance({
      ciRunId: SAMPLE_RUN_ID,
      ciArtifactId: SAMPLE_ARTIFACT_ID,
      expectedCommitSha: SAMPLE_SHA,
      expectedArtifactSha256: fx.bundleSha256,
      targetSite: 'bodock-by-jiwho',
      runMeta: fx.runMeta,
      artifactMeta: fx.artifactMeta,
      artifactDir: fx.artifactDir,
    });
    assert.equal(res.verified, true);
    assert.equal(res.projectId, ALLOWED_PROJECT_ID);
    assert.equal(res.bundleSha256, fx.bundleSha256);
    assert.equal(res.verifiedFileCount, 5);
    assert.deepEqual(res.verifiedHiddenFiles, [
      'hosting/clouddock/.well-known/assetlinks.json',
      'hosting/clouddock/.well-known/webauthn',
    ]);

    // CLI subprocess verification
    const runMetaPath = path.join(tmp, 'run.json');
    const artifactMetaPath = path.join(tmp, 'artifact.json');
    const outPath = path.join(tmp, 'provenance.json');
    fs.writeFileSync(runMetaPath, JSON.stringify(fx.runMeta));
    fs.writeFileSync(artifactMetaPath, JSON.stringify(fx.artifactMeta));

    const cli = spawnSync(
      'node',
      [
        SCRIPT_PATH,
        'verify-provenance',
        '--run-id',
        SAMPLE_RUN_ID,
        '--artifact-id',
        SAMPLE_ARTIFACT_ID,
        '--expected-commit-sha',
        SAMPLE_SHA,
        '--expected-artifact-sha256',
        fx.bundleSha256,
        '--target-site',
        'bodock-by-jiwho',
        '--run-meta-file',
        runMetaPath,
        '--artifact-meta-file',
        artifactMetaPath,
        '--artifact-dir',
        fx.artifactDir,
        '--out-file',
        outPath,
      ],
      { encoding: 'utf8' },
    );
    assert.equal(cli.status, 0, `CLI failed: ${cli.stderr}`);
    const parsedOut = JSON.parse(fs.readFileSync(outPath, 'utf8'));
    assert.equal(parsedOut.verified, true);
    assert.equal(parsedOut.projectId, 'bodock');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('CD-IMPL-02: verifyCiArtifactProvenance fails closed on wrong project, PR/feature artifacts, expired/tampered/extra/hidden-file violations', () => {
  const baseCases = [
    {
      name: 'non-bodock project (jiwhosboardest)',
      callOverrides: { projectId: 'jiwhosboardest' },
      errPattern: /forbidden/,
    },
    {
      name: 'wrong workflow path',
      fixtureOverrides: { runMeta: { path: '.github/workflows/ci-codock-web.yml' } },
      errPattern: /workflow path/,
    },
    {
      name: 'pull_request event rejected',
      fixtureOverrides: { runMeta: { event: 'pull_request' } },
      errPattern: /must be 'push'/,
    },
    {
      name: 'feature branch rejected',
      fixtureOverrides: { runMeta: { head_branch: 'feat/test' } },
      errPattern: /must be 'main'/,
    },
    {
      name: 'failed CI conclusion rejected',
      fixtureOverrides: { runMeta: { conclusion: 'failure' } },
      errPattern: /must be 'success'/,
    },
    {
      name: 'commit SHA mismatch rejected',
      fixtureOverrides: { runMeta: { head_sha: '0'.repeat(40) } },
      errPattern: /head_sha/,
    },
    {
      name: 'expired artifact rejected',
      fixtureOverrides: { artifactMeta: { expired: true } },
      errPattern: /expired/,
    },
    {
      name: 'wrong artifact ID rejected',
      fixtureOverrides: { artifactMeta: { id: 111 } },
      errPattern: /ci_artifact_id/,
    },
    {
      name: 'unverified API key in manifest rejected',
      fixtureOverrides: { manifest: { apiKeyVerified: false } },
      errPattern: /apiKeyVerified/,
    },
    {
      name: 'eligibleForLivePromotion=false rejected',
      fixtureOverrides: { manifest: { eligibleForLivePromotion: false } },
      errPattern: /eligibleForLivePromotion/,
    },
  ];

  for (const tc of baseCases) {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cd-02-'));
    try {
      const fx = createFakeVerifiedArtifactFixture(tmp, tc.fixtureOverrides || {});
      assert.throws(
        () =>
          verifyCiArtifactProvenance({
            ciRunId: SAMPLE_RUN_ID,
            ciArtifactId: SAMPLE_ARTIFACT_ID,
            expectedCommitSha: SAMPLE_SHA,
            expectedArtifactSha256: fx.bundleSha256,
            targetSite: 'bodock-by-jiwho',
            runMeta: fx.runMeta,
            artifactMeta: fx.artifactMeta,
            artifactDir: fx.artifactDir,
            ...(tc.callOverrides || {}),
          }),
        tc.errPattern,
        `Expected failure for case: ${tc.name}`,
      );
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  }

  // Filesystem tamper / missing / extra / unexpected hidden file checks
  const fsCases = [
    {
      name: '1-byte file tamper',
      mutate: (dir) => fs.appendFileSync(path.join(dir, 'hosting/bodock/index.html'), ' '),
      errPattern: /Checksum mismatch/,
    },
    {
      name: 'missing allowlisted hidden file',
      mutate: (dir) => fs.rmSync(path.join(dir, 'hosting/clouddock/.well-known/webauthn')),
      errPattern: /missing from artifact/,
    },
    {
      name: 'unhashed extra file injected',
      mutate: (dir) => fs.writeFileSync(path.join(dir, 'hosting/bodock/injected.js'), 'alert(1)'),
      errPattern: /Unverified extra file/,
    },
    {
      name: 'unexpected hidden file (.env) hashed into SHA256SUMS',
      mutate: (dir) => {
        fs.writeFileSync(path.join(dir, 'hosting/bodock/.env'), 'SECRET=1');
        const digest = sha256Buffer(fs.readFileSync(path.join(dir, 'hosting/bodock/.env')));
        fs.appendFileSync(path.join(dir, 'SHA256SUMS.txt'), `${digest}  hosting/bodock/.env\n`);
      },
      updateExpectedDigest: true,
      errPattern: /Hidden-file allowlist mismatch/,
    },
  ];

  for (const tc of fsCases) {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cd-02fs-'));
    try {
      const fx = createFakeVerifiedArtifactFixture(tmp);
      tc.mutate(fx.artifactDir);
      let expectedDigest = fx.bundleSha256;
      if (tc.updateExpectedDigest) {
        expectedDigest = sha256Buffer(fs.readFileSync(path.join(fx.artifactDir, 'SHA256SUMS.txt')));
        const mPath = path.join(fx.artifactDir, 'artifact-manifest.json');
        const m = JSON.parse(fs.readFileSync(mPath, 'utf8'));
        m.bundleSha256 = expectedDigest;
        fs.writeFileSync(mPath, JSON.stringify(m));
      }
      assert.throws(
        () =>
          verifyCiArtifactProvenance({
            ciRunId: SAMPLE_RUN_ID,
            ciArtifactId: SAMPLE_ARTIFACT_ID,
            expectedCommitSha: SAMPLE_SHA,
            expectedArtifactSha256: expectedDigest,
            targetSite: 'bodock-by-jiwho',
            runMeta: fx.runMeta,
            artifactMeta: fx.artifactMeta,
            artifactDir: fx.artifactDir,
          }),
        tc.errPattern,
        `Expected filesystem failure for case: ${tc.name}`,
      );
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  }
});

test('CD-IMPL-03: Preview QA attestation enforces 1:1 same-artifact binding for Live promotion', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cd-03-'));
  try {
    const fx = createFakeVerifiedArtifactFixture(tmp);
    const provenance = verifyCiArtifactProvenance({
      ciRunId: SAMPLE_RUN_ID,
      ciArtifactId: SAMPLE_ARTIFACT_ID,
      expectedCommitSha: SAMPLE_SHA,
      expectedArtifactSha256: fx.bundleSha256,
      targetSite: 'bodock-by-jiwho',
      runMeta: fx.runMeta,
      artifactMeta: fx.artifactMeta,
      artifactDir: fx.artifactDir,
    });

    const previewAtt = createPreviewQaAttestation({
      provenance,
      previewRunId: '53109999999',
      previewChannelId: 'preview-beb50f8',
      previewUrl: 'https://bodock-by-jiwho--preview-beb50f8.web.app',
    });

    // Exact match passes
    const verified = verifyPreviewQaAttestation({
      provenance,
      attestationRawText: previewAtt.canonicalJson,
      expectedAttestationSha256: previewAtt.attestationSha256,
      qaVerificationRef: '53109999999',
    });
    assert.equal(verified.verified, true);
    assert.equal(verified.previewRunId, '53109999999');

    // Mismatch on qa_verification_ref rejected
    assert.throws(
      () =>
        verifyPreviewQaAttestation({
          provenance,
          attestationRawText: previewAtt.canonicalJson,
          expectedAttestationSha256: previewAtt.attestationSha256,
          qaVerificationRef: '99999999999',
        }),
      /qa_verification_ref/,
    );

    // Mismatch on bundleSha256 (different artifact promoted to Live) rejected
    assert.throws(
      () =>
        verifyPreviewQaAttestation({
          provenance: { ...provenance, bundleSha256: 'f'.repeat(64) },
          attestationRawText: previewAtt.canonicalJson,
          expectedAttestationSha256: previewAtt.attestationSha256,
          qaVerificationRef: '53109999999',
        }),
      /bundleSha256 mismatch/,
    );

    // Mismatch on targetSite rejected
    assert.throws(
      () =>
        verifyPreviewQaAttestation({
          provenance: { ...provenance, targetSite: 'bodock-install' },
          attestationRawText: previewAtt.canonicalJson,
          expectedAttestationSha256: previewAtt.attestationSha256,
          qaVerificationRef: '53109999999',
        }),
      /targetSite mismatch/,
    );

    // Tampered attestation JSON rejected by SHA-256 check
    assert.throws(
      () =>
        verifyPreviewQaAttestation({
          provenance,
          attestationRawText: `${previewAtt.canonicalJson} `,
          expectedAttestationSha256: previewAtt.attestationSha256,
          qaVerificationRef: '53109999999',
        }),
      /SHA-256 mismatch/,
    );
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('CD-IMPL-04: buildDeployPlan enforces bodock-only, blocks unmapped sites, and hard-locks execution in draft', () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock-cd-04-'));
  try {
    const fx = createFakeVerifiedArtifactFixture(tmp);

    // Unconfigured target mapping (`bodock-landing-753210`) must be blocked
    const landingProv = verifyCiArtifactProvenance({
      ciRunId: SAMPLE_RUN_ID,
      ciArtifactId: SAMPLE_ARTIFACT_ID,
      expectedCommitSha: SAMPLE_SHA,
      expectedArtifactSha256: fx.bundleSha256,
      targetSite: 'bodock-landing-753210',
      runMeta: fx.runMeta,
      artifactMeta: fx.artifactMeta,
      artifactDir: fx.artifactDir,
    });
    assert.throws(
      () => buildDeployPlan({ stage: 'preview', provenance: landingProv, execute: false }),
      /\[BLOCKED\]/,
    );

    // Configured site (`bodock-by-jiwho`) dry-run plan is bodock-only
    const mappedProv = verifyCiArtifactProvenance({
      ciRunId: SAMPLE_RUN_ID,
      ciArtifactId: SAMPLE_ARTIFACT_ID,
      expectedCommitSha: SAMPLE_SHA,
      expectedArtifactSha256: fx.bundleSha256,
      targetSite: 'bodock-by-jiwho',
      runMeta: fx.runMeta,
      artifactMeta: fx.artifactMeta,
      artifactDir: fx.artifactDir,
    });
    const previewPlan = buildDeployPlan({ stage: 'preview', provenance: mappedProv, execute: false });
    assert.equal(previewPlan.mode, 'dry_run_plan_only');
    assert.equal(previewPlan.projectId, 'bodock');
    assert.ok(previewPlan.args.includes('--project'));
    assert.ok(previewPlan.args.includes('bodock'));
    assert.ok(!previewPlan.args.join(' ').includes('jiwhosboardest'));

    const livePlan = buildDeployPlan({ stage: 'live', provenance: mappedProv, execute: false });
    assert.equal(livePlan.mode, 'dry_run_plan_only');
    assert.equal(livePlan.projectId, 'bodock');
    assert.deepEqual(livePlan.args, ['deploy', '--project', 'bodock', '--only', 'hosting:bodock-by-jiwho']);

    // Execution attempt while draft lock is active MUST fail closed
    assert.throws(
      () => buildDeployPlan({ stage: 'live', provenance: mappedProv, execute: true, env: {} }),
      /FAIL-CLOSED DRAFT/,
    );
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test('CD-IMPL-05: cd-bodock-hosting.yml wires real helper script while remaining hard fail-closed in draft', () => {
  const raw = fs.readFileSync(CD_YML_PATH, 'utf8');
  const active = raw
    .split('\n')
    .filter((l) => !l.trimStart().startsWith('#'))
    .join('\n');

  assert.ok(active.includes('ci_artifact_id:'), 'must require ci_artifact_id input');
  assert.ok(active.includes('expected_preview_attestation_sha256:'), 'must define expected_preview_attestation_sha256 input');
  assert.ok(active.includes('node scripts/cd_bodock_hosting.mjs verify-provenance'), 'must wire verify-provenance');
  assert.ok(active.includes('node scripts/cd_bodock_hosting.mjs verify-preview-attestation'), 'must wire verify-preview-attestation');
  assert.ok(active.includes('node scripts/cd_bodock_hosting.mjs plan-preview'), 'must wire plan-preview');
  assert.ok(active.includes('node scripts/cd_bodock_hosting.mjs plan-live'), 'must wire plan-live');
  assert.doesNotMatch(active, /CD_BODOCK_DRAFT_UNLOCK/, 'draft workflow must never set CD_BODOCK_DRAFT_UNLOCK');
  assert.doesNotMatch(active, /--execute\b/, 'draft workflow must never pass --execute');
});
