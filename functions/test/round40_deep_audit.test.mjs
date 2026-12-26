import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

test('BDK-R40-04b: functions/src/comcigan.js respects offset in /by-teacher, maps NEIS office codes, and guards empty cache poisoning', () => {
  const src = fs.readFileSync(path.join(repoRoot, 'functions/src/comcigan.js'), 'utf8');

  // 1. /api/comcigan/by-teacher parses offset and passes it to fetchComciganRawTimetable
  assert.match(
    src,
    /if\s*\(path === '\/api\/comcigan\/by-teacher'\)[\s\S]{0,600}const offset = parseWeekOffsetParam\(url\.searchParams\.get\('offset'\)\);/,
    '/by-teacher must parse offset via parseWeekOffsetParam',
  );
  assert.match(
    src,
    /fetchComciganRawTimetable\(matched\.code,\s*offset\)/,
    '/by-teacher must forward offset to fetchComciganRawTimetable',
  );

  // 2. NEIS office code -> region name map exists for B10..T10
  assert.match(src, /NEIS_OFFICE_REGION_MAP/);
  assert.match(src, /B10:\s*'서울'/);
  assert.match(src, /J10:\s*'경기'/);
  assert.match(src, /T10:\s*'제주'/);

  // 3. fetchComciganRawTimetable only caches payloads containing a valid primaryGrid
  assert.match(
    src,
    /const structure = resolveComciganStructure\(json,[\s\S]{0,120}if \(structure && structure\.primaryGrid\)\s*\{\s*writeTtlCache\(timetableCache, cacheKey, result\);/,
    'fetchComciganRawTimetable must not cache empty/invalid payloads',
  );

  // 4. Transient AbortError/TimeoutError does not flush global cachedSession
  assert.match(
    src,
    /isTransientTimeout[\s\S]{0,120}AbortError[\s\S]{0,120}TimeoutError/,
    'postComciJson must preserve cachedSession on transient timeouts',
  );
});

test('BDK-R40-06: CLI package.json and installer build scripts unify user-visible Bodock branding while preserving functional identifiers', () => {
  const cliPkg = fs.readFileSync(path.join(repoRoot, 'tools/bodock_cli/package.json'), 'utf8');
  assert.match(cliPkg, /"description":\s*"Bodock Module Developer CLI/);
  assert.doesNotMatch(cliPkg, /Bo-dock/);

  const winBuild = fs.readFileSync(path.join(repoRoot, 'tools/installer/build_installer.ps1'), 'utf8');
  assert.match(winBuild, /Building Bodock Windows Online Installer/);

  const macBuild = fs.readFileSync(path.join(repoRoot, 'tools/installer_macos/build_mac_installer.sh'), 'utf8');
  assert.match(macBuild, /Building Bodock macOS Online Installer/);
  // Functional macOS bundle APP_NAME preserved
  assert.match(macBuild, /APP_NAME="Bo-dock Installer\.app"/);

  // Functional Windows identifiers preserved
  const installPs1 = fs.readFileSync(path.join(repoRoot, 'hosting/install/install.ps1'), 'utf8');
  assert.match(installPs1, /InstallDir\s*=\s*'Bo-dock'/);
  assert.match(installPs1, /'Bo-dock\.exe'/);
});
