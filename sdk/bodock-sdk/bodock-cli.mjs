#!/usr/bin/env node
/**
 * Bo-dock Third-Party Module CLI (v0.8.0.0)
 * Zero-dependency Node.js 18+ CLI for scaffolding, validating, and packing .bodock modules.
 *
 * Commands:
 *   node bodock-cli.mjs init <module-id> [--type=web|rfw] [--name="My Module"]
 *   node bodock-cli.mjs validate <module-dir>
 *   node bodock-cli.mjs pack <module-dir> [--out=<output.bodock>]
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const SDK_VERSION = '0.8.0.0';
const VALID_LAYERS = new Set(['sysmod', 'firstmod', 'secondmod']);
const VALID_PRESENTATIONS = new Set(['modal', 'fullScreen', 'fullscreen']);
const ID_REGEX = /^[a-z0-9][a-z0-9-_]{1,63}$/;
const SEMVER_REGEX = /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*))?(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/;

function printUsage() {
  console.log(`
Bo-dock Module CLI v${SDK_VERSION}

Usage:
  node bodock-cli.mjs init <module-id> [--type=web|rfw] [--name="My Module"]
  node bodock-cli.mjs validate <module-dir>
  node bodock-cli.mjs pack <module-dir> [--out=<file.bodock>]

Examples:
  node bodock-cli.mjs init ext-demo --type=web --name="교실 메모장"
  node bodock-cli.mjs init ext-popup --type=rfw --name="빠른 알림판"
  node bodock-cli.mjs validate ./ext-demo
  node bodock-cli.mjs pack ./ext-demo
`.trim());
}

function parseArgs(argv) {
  const positionals = [];
  const flags = {};
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i];
    if (token.startsWith('--')) {
      const eqIdx = token.indexOf('=');
      if (eqIdx !== -1) {
        flags[token.slice(2, eqIdx)] = token.slice(eqIdx + 1);
      } else {
        const key = token.slice(2);
        const next = argv[i + 1];
        if (next && !next.startsWith('--')) {
          flags[key] = next;
          i++;
        } else {
          flags[key] = true;
        }
      }
    } else {
      positionals.push(token);
    }
  }
  return { positionals, flags };
}

function toDisplayName(moduleId) {
  return moduleId
    .split(/[-_]+/)
    .filter(Boolean)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(' ');
}

function copyDirRecursive(srcDir, destDir) {
  fs.mkdirSync(destDir, { recursive: true });
  for (const entry of fs.readdirSync(srcDir, { withFileTypes: true })) {
    const srcPath = path.join(srcDir, entry.name);
    const destPath = path.join(destDir, entry.name);
    if (entry.isDirectory()) {
      copyDirRecursive(srcPath, destPath);
    } else {
      fs.copyFileSync(srcPath, destPath);
    }
  }
}

function cmdInit(positionals, flags) {
  const moduleId = positionals[0];
  if (!moduleId) {
    console.error('Error: <module-id> is required.');
    printUsage();
    process.exit(1);
  }
  if (!ID_REGEX.test(moduleId)) {
    console.error(
      `Error: Invalid module id "${moduleId}". Use lowercase letters, digits, hyphens, or underscores (2-64 chars).`
    );
    process.exit(1);
  }

  const type = String(flags.type || 'web').toLowerCase();
  if (type !== 'web' && type !== 'rfw') {
    console.error(`Error: Unsupported --type="${type}". Expected "web" or "rfw".`);
    process.exit(1);
  }

  const displayName =
    typeof flags.name === 'string' && flags.name.trim().length > 0
      ? flags.name.trim()
      : toDisplayName(moduleId);

  const templateDir = path.join(
    __dirname,
    'templates',
    type === 'rfw' ? 'rfw-module' : 'web-module'
  );
  if (!fs.existsSync(templateDir)) {
    console.error(`Error: Template directory not found: ${templateDir}`);
    process.exit(1);
  }

  const targetDir = path.resolve(process.cwd(), moduleId);
  if (fs.existsSync(targetDir) && fs.readdirSync(targetDir).length > 0) {
    console.error(`Error: Target directory already exists and is not empty: ${targetDir}`);
    process.exit(1);
  }

  copyDirRecursive(templateDir, targetDir);

  // Patch manifest.json with requested moduleId and displayName
  const manifestPath = path.join(targetDir, 'manifest.json');
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  manifest.id = moduleId;
  manifest.name = displayName;
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + '\n', 'utf8');

  // For web modules, bundle local bodock-sdk.js so it works offline immediately
  if (type === 'web') {
    const sdkSrc = path.join(__dirname, 'bodock-sdk.js');
    if (fs.existsSync(sdkSrc)) {
      fs.copyFileSync(sdkSrc, path.join(targetDir, 'bodock-sdk.js'));
    }
    const indexPath = path.join(targetDir, 'index.html');
    if (fs.existsSync(indexPath)) {
      let html = fs.readFileSync(indexPath, 'utf8');
      html = html
        .replace(/__MODULE_ID__/g, moduleId)
        .replace(/__MODULE_NAME__/g, displayName)
        .replace(/<title>.*?<\/title>/, `<title>${displayName} · Bo-dock Module</title>`);
      fs.writeFileSync(indexPath, html, 'utf8');
    }
  } else {
    const rfwPath = path.join(targetDir, 'main.rfwtxt');
    if (fs.existsSync(rfwPath)) {
      let rfw = fs.readFileSync(rfwPath, 'utf8');
      rfw = rfw.replace(/__MODULE_NAME__/g, displayName);
      fs.writeFileSync(rfwPath, rfw, 'utf8');
    }
  }

  console.log(`\n[OK] Created Bo-dock ${type.toUpperCase()} module at: ${targetDir}`);
  console.log(`     id:   ${moduleId}`);
  console.log(`     name: ${displayName}`);
  console.log(`\nNext steps:`);
  console.log(`  1. Edit files inside ${moduleId}/`);
  console.log(`  2. Validate: node "${__filename}" validate "${moduleId}"`);
  console.log(`  3. Package:  node "${__filename}" pack "${moduleId}"\n`);
}

function validateModuleDir(moduleDir) {
  const absDir = path.resolve(process.cwd(), moduleDir);
  const errors = [];
  const warnings = [];
  let manifest = null;

  if (!fs.existsSync(absDir) || !fs.statSync(absDir).isDirectory()) {
    errors.push(`Module directory does not exist: ${absDir}`);
    return { ok: false, absDir, manifest: null, errors, warnings };
  }

  const manifestPath = path.join(absDir, 'manifest.json');
  if (!fs.existsSync(manifestPath)) {
    errors.push('Missing required file: manifest.json');
    return { ok: false, absDir, manifest: null, errors, warnings };
  }

  try {
    manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  } catch (err) {
    errors.push(`Invalid JSON in manifest.json: ${err.message}`);
    return { ok: false, absDir, manifest: null, errors, warnings };
  }

  if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) {
    errors.push('manifest.json root must be a JSON object.');
    return { ok: false, absDir, manifest: null, errors, warnings };
  }

  // Required fields: id, name, version, layer, permissions, developer, presentation
  if (typeof manifest.id !== 'string' || !ID_REGEX.test(manifest.id)) {
    errors.push('Field "id" must be a kebab-case string (2-64 chars, e.g. "ext-demo").');
  }

  if (typeof manifest.name !== 'string' || manifest.name.trim().length === 0) {
    errors.push('Field "name" must be a non-empty string.');
  }

  if (typeof manifest.version !== 'string' || !SEMVER_REGEX.test(manifest.version)) {
    errors.push('Field "version" must be a valid 3-part or 4-part SemVer string (e.g. "0.8.0.0").');
  }

  if (typeof manifest.layer !== 'string' || !VALID_LAYERS.has(manifest.layer)) {
    errors.push('Field "layer" must be one of: "secondmod", "firstmod", "sysmod".');
  }

  if (
    !Array.isArray(manifest.permissions) ||
    !manifest.permissions.every((p) => typeof p === 'string')
  ) {
    errors.push('Field "permissions" must be an array of strings (e.g. [] or ["sys.fs"]).');
  }

  const dev = manifest.developer;
  const validDev =
    (typeof dev === 'string' && dev.trim().length > 0) ||
    (dev &&
      typeof dev === 'object' &&
      !Array.isArray(dev) &&
      typeof dev.name === 'string' &&
      dev.name.trim().length > 0);
  if (!validDev) {
    errors.push(
      'Field "developer" is required (non-empty string or object with non-empty "name").'
    );
  }

  if (
    typeof manifest.presentation !== 'string' ||
    !VALID_PRESENTATIONS.has(manifest.presentation)
  ) {
    errors.push('Field "presentation" must be "modal" or "fullScreen".');
  }

  // Entry / URL / UI checks
  const hasUrl = typeof manifest.url === 'string' && manifest.url.trim().length > 0;
  const hasEntry = typeof manifest.entry === 'string' && manifest.entry.trim().length > 0;
  if (!hasUrl && !hasEntry) {
    errors.push('Either "entry" (e.g. "index.html" or "logic.js") or "url" must be specified.');
  }

  if (hasEntry) {
    const entryPath = path.join(absDir, manifest.entry);
    if (!fs.existsSync(entryPath)) {
      errors.push(`Entry file not found: ${manifest.entry}`);
    }
  }

  if (manifest.ui && typeof manifest.ui === 'object') {
    if (manifest.ui.app) {
      const appPath = path.join(absDir, manifest.ui.app);
      if (!fs.existsSync(appPath)) {
        errors.push(`RFW app file not found: ${manifest.ui.app}`);
      }
    }
    if (manifest.ui.widget) {
      const widgetPath = path.join(absDir, manifest.ui.widget);
      if (!fs.existsSync(widgetPath)) {
        errors.push(`RFW widget file not found: ${manifest.ui.widget}`);
      }
    }
  }

  // Check JS syntax if logic.js exists
  const logicPath = path.join(absDir, 'logic.js');
  if (fs.existsSync(logicPath)) {
    try {
      execFileSync(process.execPath, ['--check', logicPath], {
        stdio: ['ignore', 'pipe', 'pipe']
      });
    } catch (err) {
      const stderr = err.stderr ? err.stderr.toString('utf8').trim() : err.message;
      errors.push(`Syntax error in logic.js:\n${stderr}`);
    }
  }

  // Helpful non-fatal warnings
  const dirBase = path.basename(absDir);
  if (manifest.id && dirBase !== manifest.id) {
    warnings.push(
      `Directory name "${dirBase}" differs from manifest id "${manifest.id}" (Bodock-store PR requires matching folder name).`
    );
  }
  if (!manifest.description) {
    warnings.push('Optional field "description" is empty.');
  }

  return {
    ok: errors.length === 0,
    absDir,
    manifest,
    errors,
    warnings
  };
}

function cmdValidate(positionals) {
  const moduleDir = positionals[0];
  if (!moduleDir) {
    console.error('Error: <module-dir> is required.');
    printUsage();
    process.exit(1);
  }

  const result = validateModuleDir(moduleDir);
  if (result.warnings.length > 0) {
    for (const w of result.warnings) {
      console.warn(`[WARN] ${w}`);
    }
  }
  if (!result.ok) {
    console.error(`\n[FAIL] Validation failed for ${result.absDir}:`);
    for (const e of result.errors) {
      console.error(`  - ${e}`);
    }
    process.exit(1);
  }

  console.log(
    `[PASS] ${result.manifest.id}@${result.manifest.version} (${result.manifest.layer}, ${result.manifest.presentation}) is valid.`
  );
}

// --- Pure JS Zero-Dependency ZIP (Store-0) Writer ---
const CRC32_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) !== 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC32_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function toDosTimeDate(date) {
  const year = Math.max(1980, Math.min(2107, date.getFullYear()));
  const dosDate = ((year - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
  const dosTime =
    (date.getHours() << 11) | (date.getMinutes() << 5) | Math.floor(date.getSeconds() / 2);
  return { dosTime, dosDate };
}

function collectFiles(rootDir, relBase = '') {
  const out = [];
  const entries = fs
    .readdirSync(path.join(rootDir, relBase), { withFileTypes: true })
    .sort((a, b) => a.name.localeCompare(b.name));

  for (const entry of entries) {
    if (entry.name === '.DS_Store' || entry.name === 'Thumbs.db' || entry.name === '.git') {
      continue;
    }
    if (entry.name.endsWith('.bodock')) {
      continue;
    }
    const relPath = relBase ? `${relBase}/${entry.name}` : entry.name;
    const fullPath = path.join(rootDir, relPath);
    if (entry.isDirectory()) {
      out.push(...collectFiles(rootDir, relPath));
    } else if (entry.isFile()) {
      out.push({
        zipName: relPath.split(path.sep).join('/'),
        fullPath
      });
    }
  }
  return out;
}

function buildStoreZip(files) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;

  for (const file of files) {
    const nameBuf = Buffer.from(file.zipName, 'utf8');
    const dataBuf = fs.readFileSync(file.fullPath);
    const stat = fs.statSync(file.fullPath);
    const checksum = crc32(dataBuf);
    const { dosTime, dosDate } = toDosTimeDate(stat.mtime);

    // Local File Header (30 bytes + filename)
    const localHeader = Buffer.alloc(30);
    localHeader.writeUInt32LE(0x04034b50, 0); // signature
    localHeader.writeUInt16LE(20, 4); // version needed (2.0)
    localHeader.writeUInt16LE(0x0800, 6); // UTF-8 flag
    localHeader.writeUInt16LE(0, 8); // compression method: 0 (store)
    localHeader.writeUInt16LE(dosTime, 10);
    localHeader.writeUInt16LE(dosDate, 12);
    localHeader.writeUInt32LE(checksum, 14);
    localHeader.writeUInt32LE(dataBuf.length, 18);
    localHeader.writeUInt32LE(dataBuf.length, 22);
    localHeader.writeUInt16LE(nameBuf.length, 26);
    localHeader.writeUInt16LE(0, 28); // extra len

    localParts.push(localHeader, nameBuf, dataBuf);

    // Central Directory Header (46 bytes + filename)
    const centralHeader = Buffer.alloc(46);
    centralHeader.writeUInt32LE(0x02014b50, 0); // signature
    centralHeader.writeUInt16LE(20, 4); // version made by
    centralHeader.writeUInt16LE(20, 6); // version needed
    centralHeader.writeUInt16LE(0x0800, 8); // UTF-8 flag
    centralHeader.writeUInt16LE(0, 10); // compression method: 0 (store)
    centralHeader.writeUInt16LE(dosTime, 12);
    centralHeader.writeUInt16LE(dosDate, 14);
    centralHeader.writeUInt32LE(checksum, 16);
    centralHeader.writeUInt32LE(dataBuf.length, 20);
    centralHeader.writeUInt32LE(dataBuf.length, 24);
    centralHeader.writeUInt16LE(nameBuf.length, 28);
    centralHeader.writeUInt16LE(0, 30); // extra len
    centralHeader.writeUInt16LE(0, 32); // comment len
    centralHeader.writeUInt16LE(0, 34); // disk number
    centralHeader.writeUInt16LE(0, 36); // internal attrs
    centralHeader.writeUInt32LE(0, 38); // external attrs
    centralHeader.writeUInt32LE(offset, 42); // relative offset

    centralParts.push(centralHeader, nameBuf);
    offset += localHeader.length + nameBuf.length + dataBuf.length;
  }

  const centralDirBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0); // EOCD signature
  eocd.writeUInt16LE(0, 4); // disk number
  eocd.writeUInt16LE(0, 6); // central dir disk
  eocd.writeUInt16LE(files.length, 8); // entries on this disk
  eocd.writeUInt16LE(files.length, 10); // total entries
  eocd.writeUInt32LE(centralDirBuf.length, 12); // central dir size
  eocd.writeUInt32LE(offset, 16); // central dir offset
  eocd.writeUInt16LE(0, 20); // comment length

  return Buffer.concat([...localParts, centralDirBuf, eocd]);
}

function cmdPack(positionals, flags) {
  const moduleDir = positionals[0];
  if (!moduleDir) {
    console.error('Error: <module-dir> is required.');
    printUsage();
    process.exit(1);
  }

  const validation = validateModuleDir(moduleDir);
  if (!validation.ok) {
    console.error(`\n[FAIL] Cannot pack invalid module (${validation.absDir}):`);
    for (const e of validation.errors) {
      console.error(`  - ${e}`);
    }
    process.exit(1);
  }

  const m = validation.manifest;
  const archiveName = `${m.id}-${m.version}.bodock`;
  const outPath =
    typeof flags.out === 'string' && flags.out.trim().length > 0
      ? path.resolve(process.cwd(), flags.out.trim())
      : path.resolve(process.cwd(), archiveName);

  const files = collectFiles(validation.absDir);
  if (files.length === 0) {
    console.error('Error: No files found to package.');
    process.exit(1);
  }

  const zipBuf = buildStoreZip(files);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, zipBuf);

  const sha256 = crypto.createHash('sha256').update(zipBuf).digest('hex');
  const size = zipBuf.length;

  const registryEntry = {
    id: m.id,
    name: m.name,
    version: m.version,
    layer: m.layer,
    category: m.category || 'tools',
    roles: Array.isArray(m.roles) ? m.roles : ['class', 'teacher', 'student'],
    description: m.description || '',
    ...(m.entry ? { entry: m.entry } : {}),
    ...(m.ui ? { ui: m.ui } : {}),
    ...(m.url ? { url: m.url } : {}),
    icon: m.icon || 'widgets',
    accentColor: m.accentColor || '#3B82F6',
    permissions: m.permissions,
    developer: m.developer,
    presentation: m.presentation,
    downloadUrl: `https://bdo.web.app/modules/${archiveName}`,
    sha256,
    size
  };

  console.log(`\n[PACKED] ${outPath}`);
  console.log(`  files:  ${files.length}`);
  console.log(`  size:   ${size} bytes`);
  console.log(`  sha256: ${sha256}`);
  console.log(`\nReady-to-paste Bodock-store/docs/registry.json snippet:\n`);
  console.log(JSON.stringify(registryEntry, null, 2));
  console.log('');
}

// --- Main Dispatch ---
const rawArgs = process.argv.slice(2);
const command = rawArgs[0];
const { positionals, flags } = parseArgs(rawArgs.slice(1));

if (!command || command === '--help' || command === '-h' || command === 'help') {
  printUsage();
  process.exit(0);
}

switch (command) {
  case 'init':
    cmdInit(positionals, flags);
    break;
  case 'validate':
    cmdValidate(positionals);
    break;
  case 'pack':
    cmdPack(positionals, flags);
    break;
  default:
    console.error(`Unknown command: "${command}"`);
    printUsage();
    process.exit(1);
}
