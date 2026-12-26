import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

function sha256B64(text) {
  return crypto.createHash('sha256').update(text, 'utf8').digest('base64');
}

test('BDK-R39-02: hosting/bdm/index.html uses cloud_notes envelope + 64-char roomKey & CSP SHA-256 stays synced', () => {
  const html = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/index.html'), 'utf8');
  const headers = fs.readFileSync(path.join(repoRoot, 'hosting/bdm/_headers'), 'utf8');

  assert.match(html, /\.replace\(\/\[\^a-zA-Z0-9_-\]\/g,\s*'_'\)\.slice\(0,\s*64\)/);
  assert.match(html, /items:\s*cloudNoteItems/);
  assert.match(html, /cloudNoteItems\.length === 0 && Object\.keys\(cleanTombstones\)\.length === 0/);

  const scriptRe = /<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi;
  let m;
  let count = 0;
  while ((m = scriptRe.exec(html)) !== null) {
    count++;
    const hash = `'sha256-${sha256B64(m[1])}'`;
    assert.ok(headers.includes(hash), `hosting/bdm/_headers missing inline script CSP hash ${hash}`);
  }
  assert.ok(count >= 1, 'Expected at least 1 inline script in hosting/bdm/index.html');
});

test('BDK-R39-04: installer, CLI & build.yml user-visible branding unified to Bodock while preserving functional identifiers', () => {
  const legacyCs = fs.readFileSync(path.join(repoRoot, 'tools/installer/BoDockInstaller.cs'), 'utf8');
  assert.match(legacyCs, /AssemblyTitle\("Bodock Online Installer"\)/);
  assert.match(legacyCs, /"Bodock 온라인 설치 마법사"/);
  assert.match(legacyCs, /LegacyShortcutName = "Bo-dock \(Legacy\)\.lnk"/);

  const macSwift = fs.readFileSync(path.join(repoRoot, 'tools/installer_macos/BoDockMacInstaller.swift'), 'utf8');
  assert.match(macSwift, /window\.title = "Bodock 온라인 설치 마법사"/);
  assert.match(macSwift, /"\/Applications\/Bo-dock\.app"/);

  const macPlist = fs.readFileSync(path.join(repoRoot, 'tools/installer_macos/Info.plist'), 'utf8');
  assert.doesNotMatch(macPlist, /Bo-dock/);

  const appCatalog = fs.readFileSync(path.join(repoRoot, 'tools/windows_installer/AppCatalog.cs'), 'utf8');
  assert.match(appCatalog, /DisplayName: "Bodock"/);
  assert.match(appCatalog, /InstallSubDir: "Bo-dock"/);
  assert.match(appCatalog, /"Bo-dock\.exe"/);

  const mainForm = fs.readFileSync(path.join(repoRoot, 'tools/windows_installer/MainForm.cs'), 'utf8');
  assert.match(mainForm, /WindowTitle = "Bodock 인스톨러"/);
  assert.match(mainForm, /"Bo-dock-Installer"/);

  const cli = fs.readFileSync(path.join(repoRoot, 'tools/bodock_cli/bin/bodock.js'), 'utf8');
  assert.match(cli, /'Bodock CLI v1\.0\.0\\n'/);
  assert.match(cli, /platform: 'Bodock'/);

  const buildYml = fs.readFileSync(path.join(repoRoot, '.github/workflows/build.yml'), 'utf8');
  assert.doesNotMatch(buildYml, /RELEASE_TITLE:.*Bo-dock/);
  assert.doesNotMatch(buildYml, /RELEASE_NOTES:.*Bo-dock/);
});

test('BDK-R39-04: sdk/bodock-sdk <-> hosting/bodock/sdk mirror parity maintained', () => {
  const sdkDir = path.join(repoRoot, 'sdk/bodock-sdk');
  const mirrorDir = path.join(repoRoot, 'hosting/bodock/sdk');
  const walk = (base, rel = '') => {
    const out = [];
    for (const ent of fs.readdirSync(path.join(base, rel), { withFileTypes: true })) {
      const p = rel ? `${rel}/${ent.name}` : ent.name;
      if (ent.isDirectory()) out.push(...walk(base, p));
      else out.push(p);
    }
    return out.sort();
  };
  const sdkFiles = walk(sdkDir);
  const mirrorFiles = walk(mirrorDir).filter((f) => !f.endsWith('.zip'));
  assert.deepEqual(sdkFiles, mirrorFiles);
  for (const rel of sdkFiles) {
    const a = fs.readFileSync(path.join(sdkDir, rel));
    const b = fs.readFileSync(path.join(mirrorDir, rel));
    assert.equal(Buffer.compare(a, b), 0, `SDK mirror mismatch: ${rel}`);
  }
});
