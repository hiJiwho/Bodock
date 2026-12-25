import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const ROOT = path.resolve(import.meta.dirname, '..', '..');

function extractInlineHashes(html, tag) {
  const re =
    tag === 'script'
      ? /<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi
      : /<style[^>]*>([\s\S]*?)<\/style>/gi;
  const out = [];
  let m;
  while ((m = re.exec(html)) !== null) {
    const hash = crypto.createHash('sha256').update(m[1], 'utf8').digest('base64');
    out.push(`'sha256-${hash}'`);
  }
  return out;
}

test('BDK-R33-07: Firestore and RTDB rules enforce schoolCode immutability, expanded privileged fields, and class_session_codes isolation', () => {
  const fsRules = fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8');
  assert.match(fsRules, /function\s+schoolCodeUnchanged\s*\(/);
  assert.match(fsRules, /request\.auth\.token\.get\('email',\s*null\)\s*!=\s*null/);
  for (const key of ['roles', 'is_admin', 'claims', 'entitlements', 'subscription']) {
    assert.ok(fsRules.includes(`'${key}'`), `firestore.rules should protect privileged field ${key}`);
  }
  const classroomsBlock = fsRules.match(/match \/classrooms\/\{id\}\s*\{[\s\S]*?\n\s*\}/)?.[0] || '';
  assert.ok(classroomsBlock.includes('schoolCodeUnchanged()'), 'classrooms update must lock schoolCode');
  const eatCallsBlock = fsRules.match(/match \/eat_calls\/\{id\}\s*\{[\s\S]*?\n\s*\}/)?.[0] || '';
  assert.ok(eatCallsBlock.includes('schoolCodeUnchanged()'), 'eat_calls update must lock schoolCode');
  const teacherProfilesBlock = fsRules.match(/match \/teacher_profiles\/\{uid\}\s*\{[\s\S]*?\n\s*\}/)?.[0] || '';
  assert.ok(teacherProfilesBlock.includes('!isClassroomEmail()'), 'teacher_profiles must block classroom accounts');
  const teacherTokensBlock = fsRules.match(/match \/teacher_cloud_tokens\/\{uid\}\s*\{[\s\S]*?\n\s*\}/)?.[0] || '';
  assert.ok(teacherTokensBlock.includes('!isClassroomEmail()'), 'teacher_cloud_tokens must block classroom accounts');

  const rtdb = JSON.parse(fs.readFileSync(path.join(ROOT, 'database.rules.json'), 'utf8'));
  const joinCodeWrite = rtdb.rules.class_session_codes.$join_code['.write'];
  assert.ok(joinCodeWrite.includes(".endsWith('.bodock.local')"), 'class_session_codes must exclude .bodock.local');
  const classSessionWrite = rtdb.rules.class_sessions.$school.$class_id['.write'];
  assert.ok(
    !classSessionWrite.includes("!newData.child('meta/teacherUid').exists()"),
    'class_sessions.$class_id .write must require newData meta/teacherUid == auth.uid on initial write'
  );
});

test('BDK-R33-08: Hosting loopback OAuth state/port, bdm timer cleanup, SDK template CSP, and SHA-256 hash sync', () => {
  const loginHtml = fs.readFileSync(path.join(ROOT, 'hosting/bodock-login/index.html'), 'utf8');
  const loginHdr = fs.readFileSync(path.join(ROOT, 'hosting/bodock-login/_headers'), 'utf8');
  assert.ok(loginHtml.includes('parsedPort < 1024 || parsedPort > 65535'), 'loopback port must be >= 1024');
  assert.ok(loginHtml.includes("if (activeState) cb.searchParams.set('state', activeState)"), 'desktop loopback must forward state');
  for (const h of extractInlineHashes(loginHtml, 'script')) {
    assert.ok(loginHdr.includes(h), `hosting/bodock-login/_headers missing script hash ${h}`);
  }
  for (const h of extractInlineHashes(loginHtml, 'style')) {
    assert.ok(loginHdr.includes(h), `hosting/bodock-login/_headers missing style hash ${h}`);
  }

  const bdmHtml = fs.readFileSync(path.join(ROOT, 'hosting/bdm/index.html'), 'utf8');
  const bdmHdr = fs.readFileSync(path.join(ROOT, 'hosting/bdm/_headers'), 'utf8');
  assert.ok(bdmHtml.includes('const prevCleanup = cleanupPendockListeners;'), 'bdm clock module must register timer cleanup');
  for (const h of extractInlineHashes(bdmHtml, 'script')) {
    assert.ok(bdmHdr.includes(h), `hosting/bdm/_headers missing script hash ${h}`);
  }

  const sdkTpl = fs.readFileSync(path.join(ROOT, 'sdk/bodock-sdk/templates/web-module/index.html'), 'utf8');
  const hostTpl = fs.readFileSync(path.join(ROOT, 'hosting/bodock/sdk/templates/web-module/index.html'), 'utf8');
  assert.equal(sdkTpl, hostTpl, 'SDK web-module template mirror must be identical');
  assert.doesNotMatch(sdkTpl, /\sonerror\s*=/i, 'SDK web-module template must not use inline onerror= attribute');

  const teacherWebHdr = fs.readFileSync(path.join(ROOT, 'apps/bodock_teacher_web/web/_headers'), 'utf8');
  assert.ok(teacherWebHdr.includes("worker-src 'self' blob:;"), 'bodock_teacher_web CSP should include worker-src');
});

test('BDK-R33-09: install.sh, bodock CLI, SDK CLI mirror, and pack_standalone_app hardening', () => {
  const installSh = fs.readFileSync(path.join(ROOT, 'hosting/install/install.sh'), 'utf8');
  assert.ok(installSh.includes('symlink_paths.add(norm_entry.lower())'), 'install.sh symlink check must be case-insensitive');
  assert.ok(installSh.includes('if _is_zip_symlink(info):'), 'install.sh Python fallback must reject symlinks');
  assert.ok(installSh.includes('except Exception as exc:\n        if staging_app.is_symlink():'), 'install.sh except cleanup must guard symlinks');

  const cliJs = fs.readFileSync(path.join(ROOT, 'tools/bodock_cli/bin/bodock.js'), 'utf8');
  assert.ok(cliJs.includes('decodeURIComponent'), 'bodock.js cmdDev must decode reqPath');
  assert.ok(!cliJs.includes("'Access-Control-Allow-Origin': '*'"), 'bodock.js cmdDev must not send wildcard CORS');
  assert.ok(cliJs.includes('isFile()'), 'bodock.js validateManifest must require regular file');

  const sdkCli = fs.readFileSync(path.join(ROOT, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  const hostCli = fs.readFileSync(path.join(ROOT, 'hosting/bodock/sdk/bodock-cli.mjs'), 'utf8');
  assert.equal(sdkCli, hostCli, 'bodock-cli.mjs mirror must be byte-for-byte identical');
  assert.ok(sdkCli.includes("hostHdr !== `127.0.0.1:${port}`"), 'bodock-cli.mjs cmdDev must validate Host header');

  const packPs1 = fs.readFileSync(path.join(ROOT, 'tools/pack_standalone_app.ps1'), 'utf8');
  assert.ok(packPs1.includes('$entryActualBytes += $read'), 'pack_standalone_app.ps1 must count actual decompressed bytes');
});

test('BDK-R33-11: Round 33 audit report documents Firebase Hosting _headers gap and sync design', () => {
  const reportPath = path.join(ROOT, 'audit/bodock_deep_audit_round33_2026-12-25.md');
  assert.ok(fs.existsSync(reportPath), 'Round 33 audit report must exist');
  const report = fs.readFileSync(reportPath, 'utf8');
  assert.ok(report.includes('firebase.json'), 'report must document firebase.json sync design');
  assert.ok(report.includes('firebase.bodock-os.json'), 'report must document firebase.bodock-os.json sync design');
  assert.ok(report.includes('_headers'), 'report must explain Firebase Hosting ignores _headers');
});
