#!/usr/bin/env node
/**
 * Bo-dock Third-Party Module CLI (v2.0.0)
 * Zero-dependency Node.js 18+ CLI for scaffolding, validating, developing, and packing .web.BDM modules.
 *
 * Commands:
 *   npx bodock-sdk init <id> [--type=html|url] [--name="My Module"] [--url="https://..."]
 *   npx bodock-sdk validate <dir>
 *   npx bodock-sdk dev <dir> [--port=4173]
 *   npx bodock-sdk pack <dir> [--out=<id.web.BDM>]
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export const SDK_VERSION = '2.0.0';
const ID_REGEX = /^[a-z0-9][a-z0-9-]{1,63}$/;
const RESERVED_PREFIXES = ['sys-', 'mod-'];
const SEMVER_REGEX = /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*))?(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/;
const VALID_PRESENTATIONS = new Set(['modal', 'fullScreen', 'fullscreen', 'panel']);
const VALID_MODES = new Set(['classroom', 'teacher', 'student', 'class']);

export const SAFE_LOCAL_PERMISSIONS = new Set(['storage', 'theme', 'toast']);
export const PUBLIC_API_PERMISSIONS = new Set(['school', 'neis', 'timetable', 'kv']);

const FORBIDDEN_EXACT_PERMISSIONS = new Set([
  'auth',
  'cloud-core',
  'class-messaging',
  'store.ab',
  'pen.engine',
  'webview',
  'fs',
  'net',
  'zip',
  'crypto',
  'ipc'
]);

const FORBIDDEN_PERMISSION_PREFIXES = ['os.', 'sys.', 'sys-'];

export function isForbiddenPermission(perm) {
  const p = String(perm || '').trim().toLowerCase();
  if (!p) return false;
  if (FORBIDDEN_EXACT_PERMISSIONS.has(p)) return true;
  return FORBIDDEN_PERMISSION_PREFIXES.some((prefix) => p.startsWith(prefix));
}

function printUsage() {
  console.log(`
Bo-dock Module CLI v${SDK_VERSION} (4-Tier Third-Party Web SDK)

Usage:
  npx bodock-sdk init <id> [--type=html|url] [--name="My Module"] [--url="https://..."]
  npx bodock-sdk validate <dir>
  npx bodock-sdk dev <dir> [--port=4173]
  npx bodock-sdk pack <dir> [--out=<file.web.BDM>]

Examples:
  npx bodock-sdk init classroom-poll --type=html --name="실시간 학급 투표"
  npx bodock-sdk init school-wiki --type=url --url="https://example.com"
  npx bodock-sdk validate ./classroom-poll
  npx bodock-sdk dev ./classroom-poll --port=4173
  npx bodock-sdk pack ./classroom-poll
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

export function cmdInit(positionals, flags) {
  const moduleId = positionals[0];
  if (!moduleId) {
    console.error('Error: <id> is required.');
    printUsage();
    process.exit(1);
  }
  if (!ID_REGEX.test(moduleId)) {
    console.error(
      `Error: Invalid module id "${moduleId}". Use prefix-free lowercase kebab-case (2-64 chars, e.g. "classroom-poll").`
    );
    process.exit(1);
  }
  if (RESERVED_PREFIXES.some((p) => moduleId.startsWith(p))) {
    console.error(
      `Error: Module id "${moduleId}" uses a reserved prefix (${RESERVED_PREFIXES.join(', ')}). Use a prefix-free ID (e.g. "${moduleId.replace(/^(sys|mod)-/, '')}").`
    );
    process.exit(1);
  }

  let type = String(flags.type || 'html').toLowerCase();
  if (type === 'web') type = 'html';
  if (type !== 'html' && type !== 'url') {
    console.error(`Error: Unsupported --type="${type}". Expected "html" or "url".`);
    process.exit(1);
  }

  const displayName =
    typeof flags.name === 'string' && flags.name.trim().length > 0
      ? flags.name.trim()
      : toDisplayName(moduleId);

  const templateDir = path.join(
    __dirname,
    'templates',
    type === 'url' ? 'url-module' : 'web-module'
  );
  if (!fs.existsSync(templateDir)) {
    console.error(`Error: Template directory not found: ${templateDir}`);
    process.exit(1);
  }

  const targetDir =
    typeof flags.dir === 'string' && flags.dir.trim().length > 0
      ? path.resolve(process.cwd(), flags.dir.trim())
      : path.resolve(process.cwd(), moduleId);

  if (fs.existsSync(targetDir) && fs.readdirSync(targetDir).length > 0) {
    console.error(`Error: Target directory already exists and is not empty: ${targetDir}`);
    process.exit(1);
  }

  copyDirRecursive(templateDir, targetDir);

  const manifestPath = path.join(targetDir, 'manifest.json');
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  manifest.id = moduleId;
  manifest.name = displayName;
  manifest.tier = 'third';
  manifest.format = 'web.BDM';
  if (type === 'url' && typeof flags.url === 'string' && flags.url.trim().length > 0) {
    manifest.url = flags.url.trim();
  }
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + '\n', 'utf8');

  if (type === 'html') {
    const sdkSrc = path.join(__dirname, 'bodock-sdk.js');
    if (fs.existsSync(sdkSrc)) {
      fs.copyFileSync(sdkSrc, path.join(targetDir, 'bodock-sdk.js'));
    }
    const escapeHtml = (str) =>
      String(str)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
    const safeDisplayName = escapeHtml(displayName);
    const indexPath = path.join(targetDir, 'index.html');
    if (fs.existsSync(indexPath)) {
      let html = fs.readFileSync(indexPath, 'utf8');
      html = html
        .replace(/__MODULE_ID__/g, () => moduleId)
        .replace(/__MODULE_NAME__/g, () => safeDisplayName)
        .replace(/<title>.*?<\/title>/, () => `<title>${safeDisplayName} · Bo-dock Module</title>`);
      fs.writeFileSync(indexPath, html, 'utf8');
    }
    const widgetPath = path.join(targetDir, 'widget.html');
    if (fs.existsSync(widgetPath)) {
      let whtml = fs.readFileSync(widgetPath, 'utf8');
      whtml = whtml
        .replace(/__MODULE_ID__/g, () => moduleId)
        .replace(/__MODULE_NAME__/g, () => safeDisplayName);
      fs.writeFileSync(widgetPath, whtml, 'utf8');
    }
  }

  console.log(`\n[OK] Created Bo-dock Tier-3 (${type.toUpperCase()}) module at: ${targetDir}`);
  console.log(`     id:   ${moduleId}`);
  console.log(`     name: ${displayName}`);
  console.log(`     tier: third (web.BDM)`);
  console.log(`\nNext steps:`);
  console.log(`  1. Develop:  npx bodock-sdk dev "${moduleId}"`);
  console.log(`  2. Validate: npx bodock-sdk validate "${moduleId}"`);
  console.log(`  3. Package:  npx bodock-sdk pack "${moduleId}"\n`);
}

export function validateModuleDir(moduleDir) {
  const absDir = path.resolve(process.cwd(), moduleDir);
  const errors = [];
  const warnings = [];
  const apiPermissions = [];
  let manifest = null;

  if (!fs.existsSync(absDir) || !fs.statSync(absDir).isDirectory()) {
    errors.push(`Module directory does not exist: ${absDir}`);
    return { ok: false, absDir, manifest: null, errors, warnings, autoMergeEligible: false, apiPermissions };
  }

  const manifestPath = path.join(absDir, 'manifest.json');
  if (!fs.existsSync(manifestPath)) {
    errors.push('Missing required file: manifest.json');
    return { ok: false, absDir, manifest: null, errors, warnings, autoMergeEligible: false, apiPermissions };
  }

  try {
    manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  } catch (err) {
    errors.push(`Invalid JSON in manifest.json: ${err.message}`);
    return { ok: false, absDir, manifest: null, errors, warnings, autoMergeEligible: false, apiPermissions };
  }

  if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) {
    errors.push('manifest.json root must be a JSON object.');
    return { ok: false, absDir, manifest: null, errors, warnings, autoMergeEligible: false, apiPermissions };
  }

  // 1. Prefix-free ID
  if (typeof manifest.id !== 'string' || !ID_REGEX.test(manifest.id)) {
    errors.push('Field "id" must be a prefix-free lowercase kebab-case string (2-64 chars, e.g. "classroom-poll").');
  } else if (RESERVED_PREFIXES.some((p) => manifest.id.startsWith(p))) {
    errors.push(
      `Field "id" ("${manifest.id}") must not use reserved prefixes (${RESERVED_PREFIXES.join(', ')}).`
    );
  }

  // 2. Name & SemVer
  if (typeof manifest.name !== 'string' || manifest.name.trim().length === 0) {
    errors.push('Field "name" must be a non-empty string.');
  }
  if (typeof manifest.version !== 'string' || !SEMVER_REGEX.test(manifest.version)) {
    errors.push('Field "version" must be a valid SemVer string (e.g. "1.0.0").');
  }

  // 3. Tier must be "third"
  if (manifest.tier !== 'third') {
    errors.push(
      `Field "tier" must be "third" for third-party web modules (got: ${JSON.stringify(manifest.tier)}).`
    );
  }
  if (manifest.required === true) {
    errors.push('Third-party modules cannot set "required": true.');
  }

  // 4. Permissions check (reject forbidden privileged permissions)
  if (
    !Array.isArray(manifest.permissions) ||
    !manifest.permissions.every((p) => typeof p === 'string')
  ) {
    errors.push('Field "permissions" must be an array of strings (e.g. [] or ["storage", "theme", "toast"]).');
  } else {
    for (const perm of manifest.permissions) {
      if (isForbiddenPermission(perm)) {
        errors.push(
          `Forbidden privileged permission "${perm}" is not allowed in third-party modules (auth, cloud-core, class-messaging, os.*, sys.* are restricted).`
        );
      } else if (!SAFE_LOCAL_PERMISSIONS.has(perm)) {
        apiPermissions.push(perm);
        if (!PUBLIC_API_PERMISSIONS.has(perm)) {
          warnings.push(`Unknown API permission "${perm}" — will require maintainer review.`);
        }
      }
    }
  }

  // 5. Modes / roles check
  const modes = Array.isArray(manifest.modes) ? manifest.modes : manifest.roles;
  if (modes !== undefined) {
    if (!Array.isArray(modes) || modes.length === 0 || !modes.every((m) => VALID_MODES.has(m))) {
      errors.push('Field "modes" must be a non-empty array of valid modes ("classroom", "teacher", "student").');
    }
  } else {
    warnings.push('Recommended field "modes" is omitted (defaults to ["classroom", "teacher"]).');
  }

  // 6. Developer check
  const dev = manifest.developer;
  const validDev =
    (typeof dev === 'string' && dev.trim().length > 0) ||
    (dev &&
      typeof dev === 'object' &&
      !Array.isArray(dev) &&
      typeof dev.name === 'string' &&
      dev.name.trim().length > 0);
  if (!validDev) {
    errors.push('Field "developer" is required (non-empty string or object with non-empty "name").');
  }

  // 7. Presentation (optional, validated if present)
  if (
    manifest.presentation !== undefined &&
    (typeof manifest.presentation !== 'string' || !VALID_PRESENTATIONS.has(manifest.presentation))
  ) {
    errors.push('Field "presentation" must be "modal", "fullScreen", or "panel".');
  }

  // 8. Entry or URL check
  const hasUrl = typeof manifest.url === 'string' && manifest.url.trim().length > 0;
  const hasEntry = typeof manifest.entry === 'string' && manifest.entry.trim().length > 0;
  if (!hasUrl && !hasEntry) {
    errors.push('Either "entry" (e.g. "index.html") or "url" ("https://...") must be specified.');
  }
  if (hasUrl) {
    let validHttps = false;
    try {
      const trimmedUrl = manifest.url.trim();
      if (!/[\x00-\x1F\x7F]/.test(trimmedUrl)) {
        const parsed = new URL(trimmedUrl);
        validHttps = parsed.protocol === 'https:' && Boolean(parsed.hostname) && !parsed.username && !parsed.password;
      }
    } catch {
      validHttps = false;
    }
    if (!validHttps) {
      errors.push(`Field "url" must be a valid HTTPS URL (got: "${manifest.url}").`);
    }
  }
  if (hasEntry) {
    const entryResolved = path.resolve(absDir, String(manifest.entry).replace(/^[/\\]+/, ''));
    if (
      String(manifest.entry).includes('\0') ||
      path.isAbsolute(manifest.entry) ||
      !(entryResolved === absDir || entryResolved.startsWith(absDir + path.sep))
    ) {
      errors.push(`Entry path escapes module directory: ${manifest.entry}`);
    } else if (!fs.existsSync(entryResolved)) {
      errors.push(`Entry file not found: ${manifest.entry}`);
    } else {
      const realBase = fs.realpathSync(absDir);
      const realEntry = fs.realpathSync(entryResolved);
      if (!(realEntry === realBase || realEntry.startsWith(realBase + path.sep))) {
        errors.push(`Entry symlink escapes module directory: ${manifest.entry}`);
      } else if (!fs.statSync(realEntry).isFile()) {
        errors.push(`Entry path must be a regular file: ${manifest.entry}`);
      }
    }
  }

  // 9. Widget spec validation (allowed for first/second/third; FORBIDDEN for system)
  if (manifest.widget !== undefined) {
    const w = manifest.widget;
    if (!w || typeof w !== 'object' || Array.isArray(w)) {
      errors.push('Field "widget" must be an object.');
    } else {
      if (typeof w.enabled !== 'boolean') {
        errors.push('Field "widget.enabled" must be a boolean.');
      }
      if (manifest.tier === 'system' && w.enabled === true) {
        errors.push('System tier modules cannot enable Home Screen Widgets ("widget.enabled" must be false).');
      }
      const spanFields = ['defaultSpanX', 'defaultSpanY', 'minSpanX', 'minSpanY', 'maxSpanX', 'maxSpanY'];
      for (const sf of spanFields) {
        if (w[sf] !== undefined) {
          if (!Number.isInteger(w[sf]) || w[sf] < 1 || w[sf] > 6) {
            errors.push(`Field "widget.${sf}" must be an integer between 1 and 6.`);
          }
        }
      }
      if (w.minSpanX && w.maxSpanX && w.minSpanX > w.maxSpanX) {
        errors.push('Field "widget.minSpanX" cannot exceed "widget.maxSpanX".');
      }
      if (w.minSpanY && w.maxSpanY && w.minSpanY > w.maxSpanY) {
        errors.push('Field "widget.minSpanY" cannot exceed "widget.maxSpanY".');
      }
      if (w.refreshSec !== undefined && (typeof w.refreshSec !== 'number' || w.refreshSec < 0)) {
        errors.push('Field "widget.refreshSec" must be a non-negative number.');
      }
      if (w.enabled === true && typeof w.entry === 'string' && w.entry.trim().length > 0) {
        const wFileOnly = w.entry.split('?')[0].split('#')[0];
        if (wFileOnly.includes('\0') || path.isAbsolute(wFileOnly)) {
          errors.push(`Widget entry path is unsafe: ${wFileOnly}`);
        } else {
          const wEntryPath = path.resolve(absDir, wFileOnly);
          const relCheck = path.relative(absDir, wEntryPath);
          if (relCheck.startsWith('..') || path.isAbsolute(relCheck)) {
            errors.push(`Widget entry escapes module directory: ${wFileOnly}`);
          } else if (!fs.existsSync(wEntryPath)) {
            errors.push(`Widget entry file not found: ${wFileOnly}`);
          } else {
            const realRoot = fs.realpathSync(absDir);
            const realEntry = fs.realpathSync(wEntryPath);
            const realRel = path.relative(realRoot, realEntry);
            if (realRel.startsWith('..') || path.isAbsolute(realRel) || !fs.statSync(realEntry).isFile()) {
              errors.push(`Widget entry must be a regular file inside module directory: ${wFileOnly}`);
            }
          }
        }
      }
    }
  }

  if (manifest.widgets !== undefined) {
    if (!Array.isArray(manifest.widgets)) {
      errors.push('Field "widgets" must be an array of widget objects.');
    } else {
      if (manifest.tier === 'system' && manifest.widgets.length > 0) {
        errors.push('System tier modules cannot define Home Screen Widgets ("widgets" must be empty).');
      }
      const seenWidgetIds = new Set();
      for (const item of manifest.widgets) {
        if (!item || typeof item !== 'object' || Array.isArray(item)) {
          errors.push('Each item in "widgets" must be an object.');
          continue;
        }
        if (typeof item.id !== 'string' || !ID_REGEX.test(item.id)) {
          errors.push(`Widget item "id" must be a valid kebab-case string (got: ${JSON.stringify(item.id)}).`);
        } else if (seenWidgetIds.has(item.id)) {
          errors.push(`Duplicate widget id "${item.id}" in "widgets".`);
        } else {
          seenWidgetIds.add(item.id);
        }
        if (typeof item.name !== 'string' || item.name.trim().length === 0) {
          errors.push(`Widget "${item.id || '?'}": "name" must be a non-empty string.`);
        }
        for (const sf of ['defaultSpanX', 'defaultSpanY', 'minSpanX', 'minSpanY', 'maxSpanX', 'maxSpanY']) {
          if (item[sf] !== undefined && (!Number.isInteger(item[sf]) || item[sf] < 1 || item[sf] > 6)) {
            errors.push(`Widget "${item.id || '?'}": "${sf}" must be an integer between 1 and 6.`);
          }
        }
        if (typeof item.entry === 'string' && item.entry.trim().length > 0) {
          const wFileOnly = item.entry.split('?')[0].split('#')[0];
          if (wFileOnly.includes('\0') || path.isAbsolute(wFileOnly)) {
            errors.push(`Widget "${item.id || '?'}": entry path is unsafe: ${wFileOnly}`);
          } else {
            const wEntryPath = path.resolve(absDir, wFileOnly);
            const relCheck = path.relative(absDir, wEntryPath);
            if (relCheck.startsWith('..') || path.isAbsolute(relCheck)) {
              errors.push(`Widget "${item.id || '?'}": entry escapes module directory: ${wFileOnly}`);
            } else if (!fs.existsSync(wEntryPath)) {
              errors.push(`Widget "${item.id || '?'}": entry file not found: ${wFileOnly}`);
            } else {
              const realRoot = fs.realpathSync(absDir);
              const realEntry = fs.realpathSync(wEntryPath);
              const realRel = path.relative(realRoot, realEntry);
              if (realRel.startsWith('..') || path.isAbsolute(realRel) || !fs.statSync(realEntry).isFile()) {
                errors.push(`Widget "${item.id || '?'}": entry must be a regular file inside module directory: ${wFileOnly}`);
              }
            }
          }
        }
      }
    }
  }

  // Helpful warnings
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
    warnings,
    autoMergeEligible: errors.length === 0 && apiPermissions.length === 0,
    apiPermissions
  };
}

function cmdValidate(positionals) {
  const moduleDir = positionals[0];
  if (!moduleDir) {
    console.error('Error: <dir> is required.');
    printUsage();
    process.exit(1);
  }

  const result = validateModuleDir(moduleDir);
  for (const w of result.warnings) {
    console.warn(`[WARN] ${w}`);
  }
  if (!result.ok) {
    console.error(`\n[FAIL] Validation failed for ${result.absDir}:`);
    for (const e of result.errors) {
      console.error(`  - ${e}`);
    }
    process.exit(1);
  }

  const reviewBadge = result.autoMergeEligible
    ? 'auto-merge eligible (safe local permissions only)'
    : `needs-maintainer-review (API permissions: ${result.apiPermissions.join(', ')})`;

  console.log(
    `[PASS] ${result.manifest.id}@${result.manifest.version} (tier: ${result.manifest.tier}, web.BDM) — ${reviewBadge}`
  );
}

// --- Local Dev Server with SSE Hot Reload ---
const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.htm': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.woff2': 'font/woff2'
};

const HOT_RELOAD_SNIPPET = `
<script>
(function(){
  if (typeof EventSource !== 'undefined') {
    var es = new EventSource('/__bodock_reload');
    es.onmessage = function(e) { if (e.data === 'reload') location.reload(); };
  }
  if (!window.__BODOCK_DEV_BAR_MOUNTED__) {
    window.__BODOCK_DEV_BAR_MOUNTED__ = true;
    window.addEventListener('DOMContentLoaded', function() {
      if (window.self !== window.top) return;
      var bar = document.createElement('div');
      bar.style.cssText = 'position:fixed;right:12px;bottom:12px;z-index:2147483646;display:flex;gap:6px;padding:6px 10px;border-radius:999px;background:rgba(15,23,42,0.92);border:1px solid rgba(59,130,246,0.5);font:600 11px system-ui,sans-serif;color:#e2e8f0;box-shadow:0 8px 24px rgba(0,0,0,0.4);';
      bar.innerHTML = '<span style="opacity:.75;align-self:center;">Dev Preview:</span>' +
        '<a href="/" style="color:#93c5fd;text-decoration:none;padding:2px 6px;">Full App</a>' +
        '<a href="/__bodock_widget?spanX=1&spanY=1" style="color:#93c5fd;text-decoration:none;padding:2px 6px;">1x1</a>' +
        '<a href="/__bodock_widget?spanX=2&spanY=1" style="color:#93c5fd;text-decoration:none;padding:2px 6px;">2x1</a>' +
        '<a href="/__bodock_widget?spanX=2&spanY=2" style="color:#93c5fd;text-decoration:none;padding:2px 6px;">2x2</a>' +
        '<a href="/__bodock_widget?spanX=4&spanY=2" style="color:#93c5fd;text-decoration:none;padding:2px 6px;">4x2</a>';
      document.body.appendChild(bar);
    });
  }
})();
</script>
`;

function cmdDev(positionals, flags) {
  const moduleDir = positionals[0] || '.';
  const absDir = path.resolve(process.cwd(), moduleDir);
  if (!fs.existsSync(absDir) || !fs.statSync(absDir).isDirectory()) {
    console.error(`Error: Directory does not exist: ${absDir}`);
    process.exit(1);
  }

  const port = Number(flags.port || 4173);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    console.error(`Error: Invalid port: ${flags.port}`);
    process.exit(1);
  }
  const host = typeof flags.host === 'string' ? flags.host : '127.0.0.1';
  const urlHost = host.includes(':') && !host.startsWith('[') ? `[${host}]` : host;
  const clients = new Set();

  let entryFile = 'index.html';
  let widgetEntryFile = null;
  let widgetList = [];
  const manifestPath = path.join(absDir, 'manifest.json');
  if (fs.existsSync(manifestPath)) {
    try {
      const m = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
      if (m.entry) entryFile = m.entry;
      if (m.widget && m.widget.enabled && m.widget.entry) widgetEntryFile = m.widget.entry;
      if (Array.isArray(m.widgets)) widgetList = m.widgets;
    } catch (err) {
      console.debug('[bodock-cli] Failed to parse manifest:', err && err.message ? err.message : err);
    }
  }

  function buildWidgetPreviewSrc(rawEntry, widgetId, sx, sy, themeMode) {
    const base = rawEntry && rawEntry.trim() ? rawEntry.trim() : entryFile;
    const u = new URL(base.startsWith('/') ? base : '/' + base, 'http://bodock.local');
    u.searchParams.set('bodock_mode', 'widget');
    if (!u.searchParams.has('widget')) {
      u.searchParams.set('widget', widgetId || 'default');
    }
    u.searchParams.set('spanX', String(sx));
    u.searchParams.set('spanY', String(sy));
    u.searchParams.set('theme', themeMode === 'light' ? 'light' : 'dark');
    return u.pathname + u.search;
  }

  const server = http.createServer((req, res) => {
    const hostHdr = String(req.headers.host || '').trim().toLowerCase();
    const expectedHost = `${String(urlHost).toLowerCase()}:${port}`;
    if (!hostHdr || (hostHdr !== expectedHost && hostHdr !== `127.0.0.1:${port}` && hostHdr !== `localhost:${port}` && hostHdr !== `[::1]:${port}`)) {
      res.writeHead(403, { 'X-Content-Type-Options': 'nosniff' });
      res.end('Forbidden');
      return;
    }
    let reqUrl;
    try {
      reqUrl = new URL(req.url || '/', `http://${urlHost}:${port}`);
    } catch {
      res.writeHead(400, { 'X-Content-Type-Options': 'nosniff' });
      res.end('Bad Request');
      return;
    }
    if (reqUrl.pathname === '/__bodock_reload') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
        Connection: 'keep-alive'
      });
      res.write(': connected\n\n');
      clients.add(res);
      res.on('error', () => clients.delete(res));
      req.on('close', () => clients.delete(res));
      return;
    }

    if (reqUrl.pathname === '/__bodock_widget') {
      const rawSx = Number(reqUrl.searchParams.get('spanX') || 2);
      const rawSy = Number(reqUrl.searchParams.get('spanY') || 2);
      const sx = Number.isFinite(rawSx) ? Math.max(1, Math.min(6, Math.trunc(rawSx))) : 2;
      const sy = Number.isFinite(rawSy) ? Math.max(1, Math.min(6, Math.trunc(rawSy))) : 2;
      const themeMode = reqUrl.searchParams.get('theme') === 'light' ? 'light' : 'dark';
      const requestedWidgetId = reqUrl.searchParams.get('widget') || (widgetList[0]?.id || 'default');
      const matchedWidget = widgetList.find((w) => w.id === requestedWidgetId);
      const selectedEntry = (matchedWidget && matchedWidget.entry) || widgetEntryFile || entryFile;
      const frameSrc = buildWidgetPreviewSrc(selectedEntry, requestedWidgetId, sx, sy, themeMode);
      const wPx = sx * 160;
      const hPx = sy * 160;
      const nextTheme = themeMode === 'dark' ? 'light' : 'dark';
      const escHtml = (v) => String(v ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
      const widgetPicker = widgetList.length > 1
        ? widgetList.map((w) => `<a href="/__bodock_widget?widget=${encodeURIComponent(w.id)}&spanX=${w.defaultSpanX || sx}&spanY=${w.defaultSpanY || sy}&theme=${themeMode}">${escHtml(w.name || w.id)}</a>`).join('')
        : '';
      const previewHtml = `<!doctype html><html lang="ko"><head><meta charset="utf-8"/><title>Widget Preview ${escHtml(requestedWidgetId)} (${sx}x${sy})</title>
<style>body{margin:0;min-height:100vh;background:#0A0D14;color:#F8FAFC;font-family:system-ui,sans-serif;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;}
.bar{display:flex;gap:8px;flex-wrap:wrap;} .bar a{color:#93C5FD;text-decoration:none;padding:6px 12px;border-radius:8px;border:1px solid #26334D;background:#111726;font-size:12px;font-weight:600;}
iframe{width:${wPx}px;height:${hPx}px;border:1px solid #3B82F6;border-radius:18px;box-shadow:0 16px 40px rgba(0,0,0,0.5);background:#111726;}</style></head>
<body><div class="bar"><a href="/">Full App</a>${widgetPicker}<a href="/__bodock_widget?widget=${encodeURIComponent(requestedWidgetId)}&spanX=1&spanY=1&theme=${themeMode}">1x1</a><a href="/__bodock_widget?widget=${encodeURIComponent(requestedWidgetId)}&spanX=2&spanY=1&theme=${themeMode}">2x1</a><a href="/__bodock_widget?widget=${encodeURIComponent(requestedWidgetId)}&spanX=2&spanY=2&theme=${themeMode}">2x2</a><a href="/__bodock_widget?widget=${encodeURIComponent(requestedWidgetId)}&spanX=4&spanY=2&theme=${themeMode}">4x2</a><a href="/__bodock_widget?widget=${encodeURIComponent(requestedWidgetId)}&spanX=${sx}&spanY=${sy}&theme=${nextTheme}">Theme: ${themeMode}</a></div>
<iframe src="${escHtml(frameSrc)}"></iframe>${HOT_RELOAD_SNIPPET}</body></html>`;
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
      res.end(previewHtml);
      return;
    }

    let relPath;
    try {
      relPath = decodeURIComponent(reqUrl.pathname);
    } catch {
      res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8', 'X-Content-Type-Options': 'nosniff' });
      res.end('400 Bad Request');
      return;
    }
    if (relPath.includes('\0') || relPath.includes('\\') || relPath.includes(':')) {
      res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8', 'X-Content-Type-Options': 'nosniff' });
      res.end('400 Bad Request');
      return;
    }
    if (relPath === '/' || relPath === '') {
      relPath = '/' + entryFile;
    }

    const resolvedBase = fs.realpathSync(absDir);
    const trimmedRel = relPath.replace(/^[/\\]+/, '');
    let filePath = path.resolve(absDir, trimmedRel);
    let isSdkFallback = false;
    if (!(filePath === absDir || filePath.startsWith(absDir + path.sep))) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8', 'X-Content-Type-Options': 'nosniff' });
      res.end('403 Forbidden');
      return;
    }

    // Fallback: serve packaged bodock-sdk.js if requested and missing in module dir
    if (!fs.existsSync(filePath) && path.basename(trimmedRel) === 'bodock-sdk.js') {
      filePath = path.join(__dirname, 'bodock-sdk.js');
      isSdkFallback = true;
    }
    if (!isSdkFallback && fs.existsSync(filePath)) {
      const realFile = fs.realpathSync(filePath);
      if (!(realFile === resolvedBase || realFile.startsWith(resolvedBase + path.sep))) {
        res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8', 'X-Content-Type-Options': 'nosniff' });
        res.end('403 Forbidden');
        return;
      }
    }

    if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8', 'X-Content-Type-Options': 'nosniff' });
      res.end(`404 Not Found: ${relPath}`);
      return;
    }

    const ext = path.extname(filePath).toLowerCase();
    const mime = MIME_TYPES[ext] || 'application/octet-stream';
    const raw = fs.readFileSync(filePath);

    if (ext === '.html' || ext === '.htm') {
      let html = raw.toString('utf8');
      if (html.includes('</body>')) {
        html = html.replace('</body>', `${HOT_RELOAD_SNIPPET}</body>`);
      } else {
        html += HOT_RELOAD_SNIPPET;
      }
      res.writeHead(200, { 'Content-Type': mime, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
      res.end(html);
      return;
    }

    res.writeHead(200, { 'Content-Type': mime, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
    res.end(raw);
  });

  let debounceTimer = null;
  let watcher = null;
  try {
    watcher = fs.watch(absDir, { recursive: true }, (_event, filename) => {
      if (!filename || filename.endsWith('.web.BDM')) return;
      clearTimeout(debounceTimer);
      debounceTimer = setTimeout(() => {
        console.log(`[dev] Changed: ${filename} -> reloading ${clients.size} browser(s)`);
        for (const client of clients) {
          client.write('data: reload\n\n');
        }
      }, 120);
    });
  } catch (_) {
    // Non-recursive fallback for platforms where recursive watch is unavailable
    watcher = fs.watch(absDir, (_event, filename) => {
      if (!filename || filename.endsWith('.web.BDM')) return;
      clearTimeout(debounceTimer);
      debounceTimer = setTimeout(() => {
        for (const client of clients) {
          client.write('data: reload\n\n');
        }
      }, 120);
    });
  }

  server.listen(port, host, () => {
    console.log(`\n[Bo-dock Dev Server] v${SDK_VERSION} (Local Mock Mode + Hot Reload)`);
    console.log(`  Serving: ${absDir}`);
    console.log(`  URL:     http://${host}:${port}/`);
    console.log(`  Press Ctrl+C to stop.\n`);
  });

  const shutdown = () => {
    if (watcher) watcher.close();
    for (const client of clients) client.end();
    server.close(() => process.exit(0));
  };
  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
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
    if (
      entry.name === '.DS_Store' ||
      entry.name === 'Thumbs.db' ||
      entry.name === '.git' ||
      entry.name === 'node_modules'
    ) {
      continue;
    }
    if (entry.name.endsWith('.web.BDM') || entry.name.endsWith('.bodock') || entry.name.endsWith('.bdec')) {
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

    const localHeader = Buffer.alloc(30);
    localHeader.writeUInt32LE(0x04034b50, 0);
    localHeader.writeUInt16LE(20, 4);
    localHeader.writeUInt16LE(0x0800, 6);
    localHeader.writeUInt16LE(0, 8);
    localHeader.writeUInt16LE(dosTime, 10);
    localHeader.writeUInt16LE(dosDate, 12);
    localHeader.writeUInt32LE(checksum, 14);
    localHeader.writeUInt32LE(dataBuf.length, 18);
    localHeader.writeUInt32LE(dataBuf.length, 22);
    localHeader.writeUInt16LE(nameBuf.length, 26);
    localHeader.writeUInt16LE(0, 28);

    localParts.push(localHeader, nameBuf, dataBuf);

    const centralHeader = Buffer.alloc(46);
    centralHeader.writeUInt32LE(0x02014b50, 0);
    centralHeader.writeUInt16LE(20, 4);
    centralHeader.writeUInt16LE(20, 6);
    centralHeader.writeUInt16LE(0x0800, 8);
    centralHeader.writeUInt16LE(0, 10);
    centralHeader.writeUInt16LE(dosTime, 12);
    centralHeader.writeUInt16LE(dosDate, 14);
    centralHeader.writeUInt32LE(checksum, 16);
    centralHeader.writeUInt32LE(dataBuf.length, 20);
    centralHeader.writeUInt32LE(dataBuf.length, 24);
    centralHeader.writeUInt16LE(nameBuf.length, 28);
    centralHeader.writeUInt16LE(0, 30);
    centralHeader.writeUInt16LE(0, 32);
    centralHeader.writeUInt16LE(0, 34);
    centralHeader.writeUInt16LE(0, 36);
    centralHeader.writeUInt32LE(0, 38);
    centralHeader.writeUInt32LE(offset, 42);

    centralParts.push(centralHeader, nameBuf);
    offset += localHeader.length + nameBuf.length + dataBuf.length;
  }

  const centralDirBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(files.length, 8);
  eocd.writeUInt16LE(files.length, 10);
  eocd.writeUInt32LE(centralDirBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);

  return Buffer.concat([...localParts, centralDirBuf, eocd]);
}

export function cmdPack(positionals, flags) {
  const moduleDir = positionals[0];
  if (!moduleDir) {
    console.error('Error: <dir> is required.');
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
  const archiveName = `${m.id}.web.BDM`;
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
  try {
    if (fs.lstatSync(outPath).isSymbolicLink()) {
      console.error(`Error: Refusing to overwrite symbolic link: ${outPath}`);
      process.exit(1);
    }
  } catch (err) {
    if (!err || err.code !== 'ENOENT') throw err;
  }
  fs.writeFileSync(outPath, zipBuf);

  const sha256 = crypto.createHash('sha256').update(zipBuf).digest('hex');
  const sizeBytes = zipBuf.length;

  const registryEntry = {
    id: m.id,
    name: m.name,
    description: m.description || '',
    version: m.version,
    tier: 'third',
    format: 'web.BDM',
    encrypted: false,
    required: false,
    modes: Array.isArray(m.modes) ? m.modes : ['classroom', 'teacher'],
    category: m.category || 'tools',
    ...(m.entry ? { entry: m.entry } : {}),
    ...(m.url ? { launchUrl: m.url } : {}),
    icon: m.icon || 'widgets',
    accentColor: m.accentColor || '#3B82F6',
    permissions: m.permissions,
    developer: m.developer,
    presentation: m.presentation || 'fullScreen',
    hasWidget: Boolean((m.widget && m.widget.enabled === true) || (Array.isArray(m.widgets) && m.widgets.length > 0)),
    ...(m.widget ? { widget: m.widget } : {}),
    ...(Array.isArray(m.widgets) && m.widgets.length > 0 ? { widgets: m.widgets } : {}),
    url: `https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/third/${archiveName}`,
    sha256,
    sizeBytes
  };

  console.log(`\n[PACKED] ${outPath}`);
  console.log(`  files:     ${files.length}`);
  console.log(`  sizeBytes: ${sizeBytes}`);
  console.log(`  sha256:    ${sha256}`);
  console.log(`\nSchema v3 registry.json entry:\n`);
  console.log(JSON.stringify(registryEntry, null, 2));
  console.log('');

  return { outPath, sha256, sizeBytes, registryEntry };
}

// --- Main Dispatch (only when invoked directly as CLI) ---
const isMain = process.argv[1] && path.resolve(process.argv[1]) === __filename;
if (isMain) {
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
    case 'dev':
      cmdDev(positionals, flags);
      break;
    case 'pack':
      cmdPack(positionals, flags);
      break;
    default:
      console.error(`Unknown command: "${command}"`);
      printUsage();
      process.exit(1);
  }
}
