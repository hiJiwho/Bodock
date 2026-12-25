import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');

function sha256Csp(content) {
  return 'sha256-' + crypto.createHash('sha256').update(content, 'utf8').digest('base64');
}

function extractInlineScripts(html) {
  const out = [];
  const re = /<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(html)) !== null) {
    out.push(m[1]);
  }
  return out;
}

test('BDK-R38-04: hosting registries unify Bo-dock -> Bodock', () => {
  for (const rel of [
    'hosting/bodock/store/registry.json',
    'hosting/bodock/registry.json',
  ]) {
    const raw = fs.readFileSync(path.join(repoRoot, rel), 'utf8');
    assert.doesNotMatch(raw, /Bo-dock/i, `${rel} must not contain Bo-dock`);
    const data = JSON.parse(raw);
    assert.equal(data.platform, 'Bodock Store');
    const storeMod = data.modules.find((m) => m.id === 'store');
    assert.equal(storeMod?.name, 'Bodock 스토어');
  }

  const sysmodRaw = fs.readFileSync(
    path.join(repoRoot, 'hosting/bdo/sysmod/registry.json'),
    'utf8',
  );
  assert.doesNotMatch(sysmodRaw, /Bo-dock/i);
});

test('BDK-R38-04: all hosting HTML pages unify Bo-dock -> Bodock and keep CSP SHA-256 synced', () => {
  const htmlFiles = [
    'hosting/bodock/index.html',
    'hosting/bodock/join/index.html',
    'hosting/bodock/web-modules/msgdock/index.html',
    'hosting/bodock/web-modules/meal/index.html',
    'hosting/clouddock/index.html',
    'hosting/clouddock/connect/index.html',
    'hosting/bodock-admin/index.html',
    'hosting/bdo/index.html',
    'hosting/bdo/bst-end/index.html',
    'hosting/bdo/pdf-pen/index.html',
    'hosting/install/index.html',
    'hosting/codock/index.html',
    'hosting/bodock-login/index.html',
    'hosting/bodock-login/sso.html',
    'hosting/bodock-shell/index.html',
  ];

  for (const rel of htmlFiles) {
    const html = fs.readFileSync(path.join(repoRoot, rel), 'utf8');
    assert.doesNotMatch(html, /Bo-dock/i, `${rel} still contains Bo-dock`);
  }

  // Verify CSP hashes for bodock-admin & bodock-login after inline script text update
  for (const [htmlRel, hdrRel] of [
    ['hosting/bodock-admin/index.html', 'hosting/bodock-admin/_headers'],
    ['hosting/bodock-login/index.html', 'hosting/bodock-login/_headers'],
  ]) {
    const html = fs.readFileSync(path.join(repoRoot, htmlRel), 'utf8');
    const hdr = fs.readFileSync(path.join(repoRoot, hdrRel), 'utf8');
    const scripts = extractInlineScripts(html);
    assert.ok(scripts.length > 0, `${htmlRel} should have inline scripts`);
    for (const s of scripts) {
      const h = sha256Csp(s);
      assert.ok(hdr.includes(h), `${hdrRel} missing CSP hash ${h} for ${htmlRel}`);
    }
  }
});

test('BDK-R38-04: SDK CLI mirror parity and functional identifiers preserved', () => {
  const a = fs.readFileSync(path.join(repoRoot, 'sdk/bodock-sdk/bodock-cli.mjs'));
  const b = fs.readFileSync(path.join(repoRoot, 'hosting/bodock/sdk/bodock-cli.mjs'));
  assert.ok(a.equals(b), 'bodock-cli.mjs mirror must be byte-identical');
  assert.doesNotMatch(a.toString('utf8'), /Bo-dock/i);

  // Functional identifiers MUST remain untouched
  const ps1 = fs.readFileSync(path.join(repoRoot, 'hosting/install/install.ps1'), 'utf8');
  assert.match(ps1, /InstallDir\s*=\s*'Bo-dock'/);
  assert.match(ps1, /Bo-dock\.exe/);
  assert.match(ps1, /Bo-dock-Installer/);

  const sh = fs.readFileSync(path.join(repoRoot, 'hosting/install/install.sh'), 'utf8');
  assert.match(sh, /bo-dock\.app/);

  const safePrefs = fs.readFileSync(
    path.join(repoRoot, 'packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart'),
    'utf8',
  );
  assert.match(safePrefs, /defaultProductDir\s*=\s*'Bo-dock'/);
});
