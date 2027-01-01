#!/usr/bin/env node
/**
 * Bodock Hosting CD Provenance, Preview-QA Attestation & Deploy-Plan Helper
 * (Fail-Closed Draft Implementation — Zero Live Firebase Execution by Default)
 *
 * Enforces:
 * 1. Project isolation: strictly `bodock` ONLY (rejects `jiwhosboardest` and any other project).
 * 2. CI Provenance: verifies GitHub Actions run (`ci-bodock-web.yml`, event=`push`,
 *    head_branch=`main`, status=`completed`, conclusion=`success`, exact `head_sha`),
 *    artifact metadata (`bodock-web-ci-artifact`, exact `artifact_id`, non-expired,
 *    bound to `ci_run_id` & `expected_commit_sha`), exact file-set equality,
 *    hidden-file allowlist (`.well-known/assetlinks.json`, `.well-known/webauthn`),
 *    byte-for-byte SHA-256 verification against `SHA256SUMS.txt`, and
 *    `artifact-manifest.json` (`apiKeyVerified === true`, `eligibleForLivePromotion === true`).
 * 3. Same-artifact Preview -> Independent Approval -> Live promotion:
 *    Live promotion requires a Preview QA attestation whose `(ciRunId, artifactId,
 *    commitSha, bundleSha256, targetSite)` matches the verified CI provenance 1:1.
 * 4. Hard Fail-Closed Draft Guard: `plan-preview` / `plan-live` NEVER invoke
 *    `firebase-tools` or any Firebase API. Even future execution paths require
 *    explicit unlock guards that are intentionally unset in draft workflows.
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const ALLOWED_PROJECT_ID = 'bodock';
export const REQUIRED_WORKFLOW_PATH = '.github/workflows/ci-bodock-web.yml';
export const REQUIRED_WORKFLOW_FILE = 'ci-bodock-web.yml';
export const REQUIRED_ARTIFACT_NAME = 'bodock-web-ci-artifact';

export const ALLOWED_HIDDEN_FILES = Object.freeze([
  'hosting/clouddock/.well-known/assetlinks.json',
  'hosting/clouddock/.well-known/webauthn',
]);

export const ALLOWED_TARGET_SITES = Object.freeze({
  'bodock-landing-753210': Object.freeze({
    projectId: ALLOWED_PROJECT_ID,
    artifactSubdir: 'hosting/bodock',
    hostingTarget: 'bodock-landing',
    targetMappingConfigured: false, // [BLOCKED] .firebaserc/firebase.json target mapping not yet approved
  }),
  'bodock-class-753210': Object.freeze({
    projectId: ALLOWED_PROJECT_ID,
    artifactSubdir: 'bodock-web',
    hostingTarget: 'bodock-class',
    targetMappingConfigured: false, // [BLOCKED] .firebaserc/firebase.json target mapping not yet approved
  }),
  'bodock-by-jiwho': Object.freeze({
    projectId: ALLOWED_PROJECT_ID,
    artifactSubdir: 'hosting/bodock',
    hostingTarget: 'bodock-by-jiwho',
    targetMappingConfigured: true,
  }),
  'bodock-install': Object.freeze({
    projectId: ALLOWED_PROJECT_ID,
    artifactSubdir: 'hosting/install',
    hostingTarget: 'install',
    targetMappingConfigured: true,
  }),
});

export function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

export function sha256Buffer(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

export function sha256File(filePath) {
  return sha256Buffer(fs.readFileSync(filePath));
}

export function assertBodockProject(projectId) {
  assert(
    projectId === ALLOWED_PROJECT_ID,
    `Project '${projectId}' is forbidden; only Firebase project '${ALLOWED_PROJECT_ID}' is allowed.`,
  );
}

export function getSiteConfig(targetSite) {
  assert(
    typeof targetSite === 'string' && Object.prototype.hasOwnProperty.call(ALLOWED_TARGET_SITES, targetSite),
    `Unsupported target_site '${targetSite}'. Allowed: ${Object.keys(ALLOWED_TARGET_SITES).join(', ')}`,
  );
  const cfg = ALLOWED_TARGET_SITES[targetSite];
  assertBodockProject(cfg.projectId);
  return cfg;
}

function walkFilesRelative(rootDir) {
  const results = [];
  function visit(currentDir) {
    const entries = fs.readdirSync(currentDir, { withFileTypes: true });
    for (const entry of entries) {
      const fullPath = path.join(currentDir, entry.name);
      if (entry.isSymbolicLink()) {
        throw new Error(`Symlink is forbidden inside CI artifact: ${path.relative(rootDir, fullPath)}`);
      }
      if (entry.isDirectory()) {
        visit(fullPath);
      } else if (entry.isFile()) {
        const rel = path.relative(rootDir, fullPath).split(path.sep).join('/');
        results.push(rel);
      }
    }
  }
  visit(rootDir);
  return results.sort();
}

export function parseSha256Sums(text) {
  const entries = new Map();
  for (const rawLine of text.split(/\r?\n/)) {
    if (!rawLine.trim()) continue;
    const match = rawLine.match(/^([0-9a-f]{64})  (.+)$/);
    assert(match, `Malformed SHA256SUMS.txt line: ${rawLine}`);
    const [, digest, relPath] = match;
    assert(
      !relPath.startsWith('/') && !relPath.split('/').includes('..') && !relPath.includes('\\'),
      `Unsafe relative path in SHA256SUMS.txt: ${relPath}`,
    );
    assert(!entries.has(relPath), `Duplicate entry in SHA256SUMS.txt: ${relPath}`);
    entries.set(relPath, digest);
  }
  assert(entries.size > 0, 'SHA256SUMS.txt must not be empty.');
  return entries;
}

/**
 * Verifies CI run metadata, artifact metadata, downloaded artifact files,
 * SHA256SUMS.txt, hidden-file allowlist, and artifact-manifest.json.
 */
export function verifyCiArtifactProvenance({
  ciRunId,
  ciArtifactId,
  expectedCommitSha,
  expectedArtifactSha256,
  targetSite,
  runMeta,
  artifactMeta,
  artifactDir,
  projectId = ALLOWED_PROJECT_ID,
}) {
  assertBodockProject(projectId);
  const siteCfg = getSiteConfig(targetSite);

  assert(/^\d+$/.test(String(ciRunId)), `Invalid ci_run_id: '${ciRunId}'`);
  assert(/^\d+$/.test(String(ciArtifactId)), `Invalid ci_artifact_id: '${ciArtifactId}'`);
  assert(/^[0-9a-f]{40}$/.test(String(expectedCommitSha)), `Invalid 40-char expected_commit_sha: '${expectedCommitSha}'`);
  assert(
    /^[0-9a-f]{64}$/.test(String(expectedArtifactSha256)),
    `Invalid 64-char expected_artifact_sha256: '${expectedArtifactSha256}'`,
  );

  // 1. Verify GitHub Actions CI run provenance
  assert(runMeta && typeof runMeta === 'object', 'Missing CI run metadata.');
  assert(String(runMeta.id) === String(ciRunId), `CI runMeta.id (${runMeta.id}) != ci_run_id (${ciRunId})`);
  assert(
    runMeta.path === REQUIRED_WORKFLOW_PATH,
    `CI run workflow path '${runMeta.path}' != '${REQUIRED_WORKFLOW_PATH}'`,
  );
  assert(runMeta.event === 'push', `CI run event '${runMeta.event}' must be 'push' (PR/manual artifacts rejected).`);
  assert(runMeta.head_branch === 'main', `CI run head_branch '${runMeta.head_branch}' must be 'main'.`);
  assert(runMeta.status === 'completed', `CI run status '${runMeta.status}' must be 'completed'.`);
  assert(runMeta.conclusion === 'success', `CI run conclusion '${runMeta.conclusion}' must be 'success'.`);
  assert(
    runMeta.head_sha === expectedCommitSha,
    `CI run head_sha '${runMeta.head_sha}' != expected_commit_sha '${expectedCommitSha}'`,
  );

  // 2. Verify GitHub Actions artifact metadata
  assert(artifactMeta && typeof artifactMeta === 'object', 'Missing CI artifact metadata.');
  assert(
    String(artifactMeta.id) === String(ciArtifactId),
    `Artifact metadata id (${artifactMeta.id}) != ci_artifact_id (${ciArtifactId})`,
  );
  assert(
    artifactMeta.name === REQUIRED_ARTIFACT_NAME,
    `Artifact name '${artifactMeta.name}' != '${REQUIRED_ARTIFACT_NAME}'`,
  );
  assert(artifactMeta.expired === false, 'Artifact is expired.');
  assert(
    String(artifactMeta.workflow_run?.id) === String(ciRunId),
    `Artifact workflow_run.id (${artifactMeta.workflow_run?.id}) != ci_run_id (${ciRunId})`,
  );
  assert(
    artifactMeta.workflow_run?.head_sha === expectedCommitSha,
    `Artifact workflow_run.head_sha (${artifactMeta.workflow_run?.head_sha}) != expected_commit_sha (${expectedCommitSha})`,
  );
  assert(
    artifactMeta.workflow_run?.head_branch === 'main',
    `Artifact workflow_run.head_branch (${artifactMeta.workflow_run?.head_branch}) must be 'main'.`,
  );

  // 3. Verify downloaded artifact layout, checksums, hidden-file allowlist, and manifest
  assert(fs.existsSync(artifactDir) && fs.statSync(artifactDir).isDirectory(), `Artifact dir missing: ${artifactDir}`);
  const sumsPath = path.join(artifactDir, 'SHA256SUMS.txt');
  const manifestPath = path.join(artifactDir, 'artifact-manifest.json');
  assert(fs.existsSync(sumsPath), 'Downloaded artifact missing SHA256SUMS.txt');
  assert(fs.existsSync(manifestPath), 'Downloaded artifact missing artifact-manifest.json');

  const sumsBytes = fs.readFileSync(sumsPath);
  const actualBundleSha256 = sha256Buffer(sumsBytes);
  assert(
    actualBundleSha256 === expectedArtifactSha256,
    `SHA256SUMS.txt digest '${actualBundleSha256}' != expected_artifact_sha256 '${expectedArtifactSha256}'`,
  );

  const expectedSums = parseSha256Sums(sumsBytes.toString('utf8'));
  const allFiles = walkFilesRelative(artifactDir).filter(
    (rel) => rel !== 'SHA256SUMS.txt' && rel !== 'artifact-manifest.json',
  );

  const actualSet = new Set(allFiles);
  for (const [relPath, expectedDigest] of expectedSums.entries()) {
    assert(actualSet.has(relPath), `File listed in SHA256SUMS.txt is missing from artifact: ${relPath}`);
    const actualDigest = sha256File(path.join(artifactDir, relPath));
    assert(
      actualDigest === expectedDigest,
      `Checksum mismatch for '${relPath}': actual=${actualDigest} expected=${expectedDigest}`,
    );
  }
  for (const relPath of allFiles) {
    assert(expectedSums.has(relPath), `Unverified extra file found in artifact: ${relPath}`);
  }

  // Strict hidden-file allowlist check
  const actualHidden = allFiles.filter((rel) => rel.split('/').some((seg) => seg.startsWith('.'))).sort();
  const allowedHiddenSorted = [...ALLOWED_HIDDEN_FILES].sort();
  assert(
    JSON.stringify(actualHidden) === JSON.stringify(allowedHiddenSorted),
    `Hidden-file allowlist mismatch. actual=${JSON.stringify(actualHidden)} allowed=${JSON.stringify(allowedHiddenSorted)}`,
  );

  // Manifest contract checks
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  assert(manifest.workflow === REQUIRED_WORKFLOW_FILE, `manifest.workflow '${manifest.workflow}' != '${REQUIRED_WORKFLOW_FILE}'`);
  assert(String(manifest.runId) === String(ciRunId), `manifest.runId '${manifest.runId}' != '${ciRunId}'`);
  assert(manifest.commitSha === expectedCommitSha, `manifest.commitSha '${manifest.commitSha}' != '${expectedCommitSha}'`);
  assert(manifest.ref === 'refs/heads/main', `manifest.ref '${manifest.ref}' must be 'refs/heads/main'.`);
  assert(manifest.eventName === 'push', `manifest.eventName '${manifest.eventName}' must be 'push'.`);
  assert(manifest.apiKeyVerified === true, 'manifest.apiKeyVerified must be true (fail-closed).');
  assert(manifest.eligibleForLivePromotion === true, 'manifest.eligibleForLivePromotion must be true (fail-closed).');
  assert(
    manifest.bundleSha256 === expectedArtifactSha256,
    `manifest.bundleSha256 '${manifest.bundleSha256}' != expected_artifact_sha256 '${expectedArtifactSha256}'`,
  );
  assert(
    Array.isArray(manifest.includedPaths) && manifest.includedPaths.includes(siteCfg.artifactSubdir),
    `manifest.includedPaths does not include target subdir '${siteCfg.artifactSubdir}'.`,
  );

  const targetDir = path.join(artifactDir, siteCfg.artifactSubdir);
  assert(fs.existsSync(targetDir) && fs.statSync(targetDir).isDirectory(), `Target artifact subdir missing: ${siteCfg.artifactSubdir}`);
  const targetFiles = allFiles.filter((rel) => rel.startsWith(`${siteCfg.artifactSubdir}/`));
  assert(targetFiles.length > 0, `Target artifact subdir '${siteCfg.artifactSubdir}' contains 0 files.`);

  return {
    verified: true,
    projectId: ALLOWED_PROJECT_ID,
    workflow: REQUIRED_WORKFLOW_FILE,
    ciRunId: String(ciRunId),
    artifactId: String(ciArtifactId),
    commitSha: expectedCommitSha,
    bundleSha256: actualBundleSha256,
    targetSite,
    artifactSubdir: siteCfg.artifactSubdir,
    hostingTarget: siteCfg.hostingTarget,
    targetMappingConfigured: siteCfg.targetMappingConfigured,
    verifiedFileCount: allFiles.length,
    targetFileCount: targetFiles.length,
    verifiedHiddenFiles: actualHidden,
  };
}

/**
 * Creates a deterministic Preview QA attestation JSON binding the exact immutable
 * CI artifact to a Preview deployment run.
 */
export function createPreviewQaAttestation({
  provenance,
  previewRunId,
  previewChannelId,
  previewUrl,
  createdAt = new Date().toISOString(),
}) {
  assert(provenance && provenance.verified === true, 'Cannot create Preview QA attestation from unverified provenance.');
  assertBodockProject(provenance.projectId);
  assert(/^\d+$/.test(String(previewRunId)), `Invalid previewRunId: '${previewRunId}'`);
  assert(/^[a-z0-9][a-z0-9-]{2,62}$/.test(String(previewChannelId)), `Invalid previewChannelId: '${previewChannelId}'`);
  assert(
    typeof previewUrl === 'string' && previewUrl.startsWith('https://'),
    `Invalid previewUrl: '${previewUrl}'`,
  );

  const payload = {
    schemaVersion: 1,
    projectId: ALLOWED_PROJECT_ID,
    stage: 'preview',
    status: 'preview_deployed',
    previewRunId: String(previewRunId),
    previewChannelId: String(previewChannelId),
    previewUrl,
    ciRunId: String(provenance.ciRunId),
    artifactId: String(provenance.artifactId),
    commitSha: provenance.commitSha,
    bundleSha256: provenance.bundleSha256,
    targetSite: provenance.targetSite,
    artifactSubdir: provenance.artifactSubdir,
    createdAt,
  };
  const canonicalJson = `${JSON.stringify(payload, null, 2)}\n`;
  const attestationSha256 = sha256Buffer(Buffer.from(canonicalJson, 'utf8'));
  return { payload, canonicalJson, attestationSha256 };
}

/**
 * Verifies that a Live promotion targets the EXACT SAME immutable artifact
 * that was deployed and verified in Preview QA.
 */
export function verifyPreviewQaAttestation({
  provenance,
  attestationRawText,
  expectedAttestationSha256,
  qaVerificationRef,
}) {
  assert(provenance && provenance.verified === true, 'Provenance must be verified before Live promotion.');
  assertBodockProject(provenance.projectId);
  assert(
    typeof qaVerificationRef === 'string' && qaVerificationRef.trim().length > 0,
    'qa_verification_ref is required for Live promotion.',
  );
  assert(
    /^[0-9a-f]{64}$/.test(String(expectedAttestationSha256)),
    `Invalid 64-char expected_preview_attestation_sha256: '${expectedAttestationSha256}'`,
  );

  const actualAttestationSha256 = sha256Buffer(Buffer.from(attestationRawText, 'utf8'));
  assert(
    actualAttestationSha256 === expectedAttestationSha256,
    `Preview QA attestation SHA-256 mismatch: actual=${actualAttestationSha256} expected=${expectedAttestationSha256}`,
  );

  const att = JSON.parse(attestationRawText);
  assertBodockProject(att.projectId);
  assert(att.stage === 'preview', `Attestation stage '${att.stage}' must be 'preview'.`);
  assert(att.status === 'preview_deployed', `Attestation status '${att.status}' must be 'preview_deployed'.`);
  assert(
    String(att.previewRunId) === String(qaVerificationRef).trim(),
    `qa_verification_ref '${qaVerificationRef}' does not match attestation.previewRunId '${att.previewRunId}'.`,
  );

  // Strict 1:1 same-artifact binding between Preview QA and Live promotion
  assert(String(att.ciRunId) === String(provenance.ciRunId), `Preview/Live ciRunId mismatch (${att.ciRunId} != ${provenance.ciRunId})`);
  assert(String(att.artifactId) === String(provenance.artifactId), `Preview/Live artifactId mismatch (${att.artifactId} != ${provenance.artifactId})`);
  assert(att.commitSha === provenance.commitSha, `Preview/Live commitSha mismatch (${att.commitSha} != ${provenance.commitSha})`);
  assert(att.bundleSha256 === provenance.bundleSha256, `Preview/Live bundleSha256 mismatch (${att.bundleSha256} != ${provenance.bundleSha256})`);
  assert(att.targetSite === provenance.targetSite, `Preview/Live targetSite mismatch (${att.targetSite} != ${provenance.targetSite})`);

  return {
    verified: true,
    attestationSha256: actualAttestationSha256,
    previewRunId: att.previewRunId,
    previewChannelId: att.previewChannelId,
    previewUrl: att.previewUrl,
  };
}

/**
 * Builds a reviewable bodock-only deploy plan without executing Firebase CLI.
 * Fails closed if project != bodock, target mapping is unconfigured, or execution
 * is attempted while draft lock is active.
 */
export function buildDeployPlan({ stage, provenance, previewChannelId = '', execute = false, env = process.env }) {
  assert(stage === 'preview' || stage === 'live', `Invalid stage: '${stage}'`);
  assert(provenance && provenance.verified === true, 'Cannot build deploy plan from unverified provenance.');
  assertBodockProject(provenance.projectId);
  const siteCfg = getSiteConfig(provenance.targetSite);

  assert(
    siteCfg.targetMappingConfigured === true,
    `[BLOCKED] Target site '${provenance.targetSite}' does not yet have an approved .firebaserc/firebase.json hosting target mapping.`,
  );

  if (execute) {
    assert(
      env.CD_BODOCK_DRAFT_UNLOCK === 'ALLOW_LIVE_EXECUTION',
      '[FAIL-CLOSED DRAFT] Live/Preview execution is hard-locked in draft mode. No Firebase API or CLI call is permitted.',
    );
  }

  const args =
    stage === 'preview'
      ? [
          'hosting:channel:deploy',
          previewChannelId || `preview-${provenance.commitSha.slice(0, 7)}`,
          '--project',
          ALLOWED_PROJECT_ID,
          '--only',
          siteCfg.hostingTarget,
          '--expires',
          '7d',
        ]
      : ['deploy', '--project', ALLOWED_PROJECT_ID, '--only', `hosting:${siteCfg.hostingTarget}`];

  return {
    mode: execute ? 'execute_unlocked' : 'dry_run_plan_only',
    projectId: ALLOWED_PROJECT_ID,
    stage,
    targetSite: provenance.targetSite,
    hostingTarget: siteCfg.hostingTarget,
    artifactSubdir: siteCfg.artifactSubdir,
    args,
  };
}

function parseCliArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token.startsWith('--')) {
      const key = token.slice(2);
      const next = argv[i + 1];
      if (!next || next.startsWith('--')) {
        out[key] = true;
      } else {
        out[key] = next;
        i += 1;
      }
    }
  }
  return out;
}

function main() {
  const [subcmd, ...rest] = process.argv.slice(2);
  const args = parseCliArgs(rest);

  if (subcmd === 'verify-provenance') {
    const runMeta = JSON.parse(fs.readFileSync(args['run-meta-file'], 'utf8'));
    const artifactMeta = JSON.parse(fs.readFileSync(args['artifact-meta-file'], 'utf8'));
    const result = verifyCiArtifactProvenance({
      ciRunId: args['run-id'],
      ciArtifactId: args['artifact-id'],
      expectedCommitSha: args['expected-commit-sha'],
      expectedArtifactSha256: args['expected-artifact-sha256'],
      targetSite: args['target-site'],
      runMeta,
      artifactMeta,
      artifactDir: args['artifact-dir'],
    });
    const json = `${JSON.stringify(result, null, 2)}\n`;
    if (args['out-file']) {
      fs.writeFileSync(args['out-file'], json, 'utf8');
    }
    process.stdout.write(json);
    return;
  }

  if (subcmd === 'verify-preview-attestation') {
    const provenance = JSON.parse(fs.readFileSync(args['provenance-file'], 'utf8'));
    const attestationRawText = fs.readFileSync(args['attestation-file'], 'utf8');
    const result = verifyPreviewQaAttestation({
      provenance,
      attestationRawText,
      expectedAttestationSha256: args['expected-attestation-sha256'],
      qaVerificationRef: args['qa-verification-ref'],
    });
    process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
    return;
  }

  if (subcmd === 'plan-preview' || subcmd === 'plan-live') {
    const provenance = JSON.parse(fs.readFileSync(args['provenance-file'], 'utf8'));
    const plan = buildDeployPlan({
      stage: subcmd === 'plan-preview' ? 'preview' : 'live',
      provenance,
      previewChannelId: args['preview-channel-id'] || '',
      execute: Boolean(args.execute),
    });
    process.stdout.write(`${JSON.stringify(plan, null, 2)}\n`);
    return;
  }

  throw new Error(`Unknown subcommand '${subcmd || ''}'. Expected: verify-provenance | verify-preview-attestation | plan-preview | plan-live`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main();
  } catch (err) {
    console.error(`::error title=CD Bodock Hosting Guard::${err.message}`);
    process.exit(1);
  }
}
