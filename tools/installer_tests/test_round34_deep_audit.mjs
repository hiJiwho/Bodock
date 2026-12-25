import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');

test('BDK-R34-01: desktop_system_apps_service.dart preserves $env:ProgramData and $env:APPDATA', () => {
  const src = fs.readFileSync(
    path.join(ROOT, 'apps/bodock_class/lib/services/desktop_system_apps_service.dart'),
    'utf8'
  );
  assert.ok(src.includes('$env:ProgramData\\Microsoft\\Windows\\Start Menu\\Programs'));
  assert.ok(src.includes('$env:APPDATA\\Microsoft\\Windows\\Start Menu\\Programs'));
  assert.ok(!src.includes('sanitize(e)}nv:'));
});

test('BDK-R34-01: build_web_module.sh separates continue from gen command', () => {
  const src = fs.readFileSync(
    path.join(ROOT, 'tools/web_modules/build_web_module.sh'),
    'utf8'
  );
  assert.ok(!src.includes('continue gen'));
  assert.match(src, /\[\[ -d "\$m" \]\] \|\| continue\r?\n\s+gen /);
});

test('BDK-R34-05: apps/bodock_class/windows/runner/main.cpp hardens Utf8ToWideMain', () => {
  const src = fs.readFileSync(
    path.join(ROOT, 'apps/bodock_class/windows/runner/main.cpp'),
    'utf8'
  );
  assert.ok(src.includes('utf8.size() > 65536'));
  assert.ok(src.includes('MB_ERR_INVALID_CHARS'));
  assert.ok(src.includes('if (written <= 0) return std::wstring();'));
});

test('BDK-R34-08: firestore.rules & database.rules.json R34 hardenings are intact', () => {
  const fsRules = fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8');
  assert.ok(fsRules.includes("request.auth.token.get('email', null) != null"));
  assert.ok(fsRules.includes("request.auth.token.get('email_verified', false) == true"));
  assert.ok(fsRules.includes('match /user_settings/{userId}'));
  assert.ok(fsRules.includes('schoolCodeUnchanged() && !isClassroomEmail()'));
  assert.ok(
    fsRules.includes('match /teachers_cloud/{uid}/{document=**} {\n      allow read: if isOwner(uid) || isAdmin();\n      allow write: if isAdmin() || (isOwner(uid) && !isClassroomEmail());')
  );
  assert.ok(
    fsRules.includes('match /cloud_connections/{uid}/{document=**} {\n      allow read: if isOwner(uid) || isAdmin();\n      allow write: if isAdmin() || (isOwner(uid) && !isClassroomEmail());')
  );

  const rtdbRules = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'database.rules.json'), 'utf8')
  );
  const metaWrite = rtdbRules.rules.class_sessions['$school']['$class_id'].meta['.write'];
  assert.ok(
    metaWrite.includes("(!data.child('teacherUid').exists() && newData.child('teacherUid').val() == auth.uid)"),
    'meta/.write must require teacherUid == auth.uid on initial creation'
  );
});

test('BDK-R34-10: SDK CLI behavioral tests (userInfo URL rejection, dangling symlink refusal, invalid port, mirror parity)', async () => {
  const sdkCliPath = path.join(ROOT, 'sdk/bodock-sdk/bodock-cli.mjs');
  const hostCliPath = path.join(ROOT, 'hosting/bodock/sdk/bodock-cli.mjs');
  assert.equal(
    fs.readFileSync(sdkCliPath, 'utf8'),
    fs.readFileSync(hostCliPath, 'utf8'),
    'sdk/bodock-sdk/bodock-cli.mjs and hosting mirror must be byte-identical'
  );

  const { validateModuleDir } = await import(pathToFileURL(sdkCliPath).href);
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'bodock_r34_cli_'));
  try {
    const modDir = path.join(tmpDir, 'demo-mod');
    fs.mkdirSync(modDir, { recursive: true });
    fs.writeFileSync(path.join(modDir, 'index.html'), '<!doctype html><title>ok</title>');
    fs.writeFileSync(
      path.join(modDir, 'manifest.json'),
      JSON.stringify({
        schemaVersion: 3,
        id: 'demo-mod',
        name: 'Demo',
        version: '1.0.0',
        tier: 'third',
        developer: 'Test Dev',
        permissions: [],
        entry: 'index.html',
        url: 'https://user:pass@example.com/demo-mod.web.BDM',
      })
    );

    // 1. Behavioral: validateModuleDir rejects userInfo URL
    const validation = validateModuleDir(modDir);
    assert.equal(validation.ok, false);
    assert.ok(
      validation.errors.some((e) => e.includes('url')),
      `Expected URL validation error, got: ${JSON.stringify(validation.errors)}`
    );

    // Fix manifest URL for cmdPack dangling symlink test
    fs.writeFileSync(
      path.join(modDir, 'manifest.json'),
      JSON.stringify({
        schemaVersion: 3,
        id: 'demo-mod',
        name: 'Demo',
        version: '1.0.0',
        tier: 'third',
        developer: 'Test Dev',
        permissions: [],
        entry: 'index.html',
        url: 'https://example.com/demo-mod.web.BDM',
      })
    );

    // 2. Behavioral: cmdPack refuses to write through a dangling symlink
    const danglingTarget = path.join(tmpDir, 'never-created-target.bdm');
    const danglingLink = path.join(tmpDir, 'out.web.BDM');
    fs.symlinkSync(danglingTarget, danglingLink);
    let packFailed = false;
    try {
      execFileSync(process.execPath, [sdkCliPath, 'pack', modDir, '--out', danglingLink], {
        stdio: 'pipe',
      });
    } catch (err) {
      packFailed = true;
      const stderr = String(err.stderr || '');
      assert.match(stderr, /symbolic link/i);
    }
    assert.equal(packFailed, true, 'cmdPack must refuse dangling symlink output');
    assert.equal(fs.existsSync(danglingTarget), false, 'dangling symlink target must not be created');

    // 3. Behavioral: cmdDev rejects out-of-range port
    let devFailed = false;
    try {
      execFileSync(process.execPath, [sdkCliPath, 'dev', modDir, '--port', '99999'], {
        stdio: 'pipe',
      });
    } catch (err) {
      devFailed = true;
      assert.match(String(err.stderr || ''), /Invalid port/i);
    }
    assert.equal(devFailed, true, 'cmdDev must reject port > 65535');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('BDK-R34-10: hosting inline <script>/<style> SHA-256 hashes 100% match _headers', () => {
  const checks = [
    { html: 'hosting/bdm/index.html', headers: 'hosting/bdm/_headers' },
    { html: 'hosting/bdo/index.html', headers: 'hosting/bdo/_headers' },
    { html: 'hosting/bdo/pdf-pen/index.html', headers: 'hosting/bdo/_headers' },
    { html: 'hosting/bodock/index.html', headers: 'hosting/bodock/_headers' },
    { html: 'hosting/bodock/join/index.html', headers: 'hosting/bodock/_headers' },
    { html: 'hosting/bodock/web-modules/meal/index.html', headers: 'hosting/bodock/_headers' },
    { html: 'hosting/bodock/web-modules/msgdock/index.html', headers: 'hosting/bodock/_headers' },
    { html: 'hosting/bodock-admin/index.html', headers: 'hosting/bodock-admin/_headers' },
    { html: 'hosting/bodock-login/index.html', headers: 'hosting/bodock-login/_headers', checkStyles: true },
    { html: 'hosting/bodock-login/sso.html', headers: 'hosting/bodock-login/_headers' },
    { html: 'hosting/bodock-shell/index.html', headers: 'hosting/bodock-shell/_headers' },
    { html: 'hosting/boteach/index.html', headers: 'hosting/boteach/_headers' },
  ];

  for (const item of checks) {
    const html = fs.readFileSync(path.join(ROOT, item.html), 'utf8');
    const hdr = fs.readFileSync(path.join(ROOT, item.headers), 'utf8');
    const scriptMatches = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
    for (const m of scriptMatches) {
      if (/\bsrc\s*=/.test(m[1])) continue;
      if (!m[2].trim()) continue;
      const hash = 'sha256-' + crypto.createHash('sha256').update(m[2], 'utf8').digest('base64');
      assert.ok(hdr.includes(hash), `${item.html} inline <script> hash ${hash} missing in ${item.headers}`);
    }
    if (item.checkStyles) {
      const styleMatches = [...html.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/gi)];
      for (const m of styleMatches) {
        if (!m[1].trim()) continue;
        const hash = 'sha256-' + crypto.createHash('sha256').update(m[1], 'utf8').digest('base64');
        assert.ok(hdr.includes(hash), `${item.html} inline <style> hash ${hash} missing in ${item.headers}`);
      }
    }
  }
});
