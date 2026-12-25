import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');

function sha256Csp(content) {
  return `'sha256-${crypto.createHash('sha256').update(content, 'utf8').digest('base64')}'`;
}

function extractInlineBlocks(html, tagName) {
  const re = new RegExp(`<${tagName}\\b([^>]*)>([\\s\\S]*?)<\\/${tagName}>`, 'gi');
  const results = [];
  let m;
  while ((m = re.exec(html)) !== null) {
    const attrs = m[1] || '';
    if (tagName.toLowerCase() === 'script' && /\bsrc\s*=/i.test(attrs)) continue;
    results.push(m[2]);
  }
  return results;
}

test('BDK-R32-01: R31 audit report erratum matches platform_io_bridge_io.dart liveness contract', () => {
  const r31 = fs.readFileSync(
    path.join(REPO_ROOT, 'audit/bodock_deep_audit_round31_2026-12-25.md'),
    'utf8'
  );
  assert.match(r31, /정정 메모 \(Erratum/);
  assert.match(r31, /f5a0d304/);
  assert.match(r31, /platform_io_bridge_hardening_test\.dart:99/);
  assert.match(r31, /52개/);
});

test('BDK-R32-05 & BDK-R32-06: Firestore and RTDB rules close ownership hijack and cascade bypass', () => {
  const fsRules = fs.readFileSync(path.join(REPO_ROOT, 'firestore.rules'), 'utf8');
  assert.match(fsRules, /function noPrivilegedFields\(data\)/);
  assert.match(fsRules, /function privilegedFieldsUnchanged\(\)/);
  // Every user-owned update rule with isResourceOwner must enforce ownerFieldsUnchanged()
  const ownerUpdateLines = fsRules
    .split('\n')
    .filter((l) => l.includes('allow update:') && l.includes('isResourceOwner(resource.data)'));
  assert.ok(ownerUpdateLines.length >= 10);
  for (const line of ownerUpdateLines) {
    assert.ok(
      line.includes('ownerFieldsUnchanged()'),
      `Missing ownerFieldsUnchanged() on line: ${line.trim()}`
    );
  }
  // personalAuthKeys delete must block classroom email
  const pakBlock = fsRules.slice(
    fsRules.indexOf('match /personalAuthKeys/{tokenId}'),
    fsRules.indexOf('match /control_configs/')
  );
  assert.match(pakBlock, /allow delete:.*!isClassroomEmail\(\)/);

  // RTDB class_sessions/$school/$class_id and meta must block .bodock.local
  const rtdb = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'database.rules.json'), 'utf8'));
  const classNode = rtdb.rules.class_sessions.$school.$class_id;
  assert.match(classNode['.write'], /\.bodock\.local/);
  assert.match(classNode.meta['.write'], /\.bodock\.local/);
});

test('BDK-R32-08: All hosting/*/_headers CSP inline script/style SHA-256 hashes are synchronized and teacher_web has CSP', () => {
  const checks = [
    { headers: 'hosting/bdm/_headers', html: 'hosting/bdm/index.html', checkStyles: false },
    { headers: 'hosting/bdo/_headers', html: 'hosting/bdo/index.html', checkStyles: false },
    { headers: 'hosting/bdo/_headers', html: 'hosting/bdo/pdf-pen/index.html', checkStyles: false },
    { headers: 'hosting/bodock/_headers', html: 'hosting/bodock/index.html', checkStyles: false },
    { headers: 'hosting/bodock/_headers', html: 'hosting/bodock/join/index.html', checkStyles: false },
    { headers: 'hosting/bodock/_headers', html: 'hosting/bodock/web-modules/meal/index.html', checkStyles: false },
    { headers: 'hosting/bodock/_headers', html: 'hosting/bodock/web-modules/msgdock/index.html', checkStyles: false },
    { headers: 'hosting/bodock-admin/_headers', html: 'hosting/bodock-admin/index.html', checkStyles: false },
    { headers: 'hosting/bodock-login/_headers', html: 'hosting/bodock-login/index.html', checkStyles: true },
    { headers: 'hosting/bodock-login/_headers', html: 'hosting/bodock-login/sso.html', checkStyles: true },
    { headers: 'hosting/bodock-shell/_headers', html: 'hosting/bodock-shell/index.html', checkStyles: false },
    { headers: 'hosting/boteach/_headers', html: 'hosting/boteach/index.html', checkStyles: false },
  ];

  for (const item of checks) {
    const hdr = fs.readFileSync(path.join(REPO_ROOT, item.headers), 'utf8');
    const html = fs.readFileSync(path.join(REPO_ROOT, item.html), 'utf8');
    for (const scriptBody of extractInlineBlocks(html, 'script')) {
      const hash = sha256Csp(scriptBody);
      assert.ok(hdr.includes(hash), `${item.headers} missing script hash ${hash} for ${item.html}`);
    }
    if (item.checkStyles) {
      for (const styleBody of extractInlineBlocks(html, 'style')) {
        const hash = sha256Csp(styleBody);
        assert.ok(hdr.includes(hash), `${item.headers} missing style hash ${hash} for ${item.html}`);
      }
    }
  }

  const teacherHeaders = fs.readFileSync(
    path.join(REPO_ROOT, 'apps/bodock_teacher_web/web/_headers'),
    'utf8'
  );
  assert.match(teacherHeaders, /Content-Security-Policy:/);
  assert.match(teacherHeaders, /script-src-attr 'none'/);
  assert.match(teacherHeaders, /object-src 'none'/);
});

test('BDK-R32-10: CLI id validation, SDK mirror parity, HTML escaping, and install.sh symlink/sha256 hardening', () => {
  const sdkCli = fs.readFileSync(path.join(REPO_ROOT, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  const mirrorCli = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock/sdk/bodock-cli.mjs'), 'utf8');
  assert.equal(sdkCli, mirrorCli, 'SDK CLI and hosting mirror must match byte-for-byte');
  assert.match(sdkCli, /const safeDisplayName = escapeHtml\(displayName\)/);

  // bodock.js rejects path traversal & XSS module IDs
  const bodockCliPath = path.join(REPO_ROOT, 'tools/bodock_cli/bin/bodock.js');
  for (const badId of ['../escape', "x';alert(1)//"]) {
    assert.throws(() => {
      execFileSync(process.execPath, [bodockCliPath, 'init', badId], {
        stdio: 'pipe',
      });
    });
  }

  // install.sh forwards sha256 in single-app shorthand & unlinks symlinks instead of rmtree
  const installSh = fs.readFileSync(path.join(REPO_ROOT, 'hosting/install/install.sh'), 'utf8');
  assert.match(installSh, /"sha256": payload\.get\("sha256"\)/);
  assert.match(installSh, /if staging_app\.is_symlink\(\):\s+staging_app\.unlink\(\)/);

  // deploy-web.yml has timeout-minutes on deploy-firebase
  const deployYml = fs.readFileSync(path.join(REPO_ROOT, '.github/workflows/deploy-web.yml'), 'utf8');
  assert.match(deployYml, /deploy-firebase:\n\s+runs-on: ubuntu-latest\n\s+timeout-minutes: 30/);
});
