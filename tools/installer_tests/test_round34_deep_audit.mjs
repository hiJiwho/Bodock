import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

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

  const rtdbRules = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'database.rules.json'), 'utf8')
  );
  const metaWrite = rtdbRules.rules.class_sessions['$school']['$class_id'].meta['.write'];
  assert.ok(
    metaWrite.includes("(!data.child('teacherUid').exists() && newData.child('teacherUid').val() == auth.uid)"),
    'meta/.write must require teacherUid == auth.uid on initial creation'
  );
});

test('BDK-R34-10: SDK CLI mirror parity, dangling symlink guard & userInfo rejection', () => {
  const sdkCli = fs.readFileSync(path.join(ROOT, 'sdk/bodock-sdk/bodock-cli.mjs'), 'utf8');
  const hostCli = fs.readFileSync(path.join(ROOT, 'hosting/bodock/sdk/bodock-cli.mjs'), 'utf8');
  assert.equal(sdkCli, hostCli, 'sdk/bodock-sdk/bodock-cli.mjs and hosting mirror must be byte-identical');
  assert.ok(sdkCli.includes('!parsed.username && !parsed.password'));
  assert.ok(!sdkCli.includes('fs.existsSync(outPath) && fs.lstatSync(outPath).isSymbolicLink()'));
  assert.ok(sdkCli.includes('fs.lstatSync(outPath).isSymbolicLink()'));
  assert.ok(sdkCli.includes('!Number.isInteger(port) || port < 1 || port > 65535'));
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
