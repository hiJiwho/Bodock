#!/usr/bin/env node
/**
 * Bo-dock Developer CLI (bodock)
 * Commands:
 *   bodock init <id> [--type=sysmod|firstmod|secondmod] [--dir=<path>]
 *   bodock pack <moduleDir> [--out=<outDir>]
 *   bodock pack-all <modulesRootDir> [--out=<outDir>]
 *   bodock registry <distDir> --base-url=<url> [--out=<registry.json>]
 *   bodock dev <moduleDir> [--port=8787]
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const http = require('http');
const { execFileSync } = require('child_process');

function parseArgs(argv) {
  const args = [];
  const flags = {};
  for (const token of argv) {
    if (token.startsWith('--')) {
      const [k, ...rest] = token.slice(2).split('=');
      flags[k] = rest.length ? rest.join('=') : true;
    } else {
      args.push(token);
    }
  }
  return { args, flags };
}

function sha256File(filePath) {
  const hash = crypto.createHash('sha256');
  hash.update(fs.readFileSync(filePath));
  return hash.digest('hex');
}

function validateManifest(manifest, moduleDir) {
  const required = ['id', 'name', 'version', 'layer', 'entry'];
  for (const key of required) {
    if (!manifest[key]) {
      throw new Error(`Invalid manifest.json in ${moduleDir}: missing "${key}"`);
    }
  }
  const validLayers = ['sysmod', 'firstmod', 'secondmod'];
  if (!validLayers.includes(manifest.layer)) {
    throw new Error(`Invalid layer "${manifest.layer}". Expected one of: ${validLayers.join(', ')}`);
  }
  if (manifest.layer !== 'secondmod' || !manifest.entry.startsWith('http')) {
    const realRoot = fs.realpathSync(moduleDir);
    const entryPath = path.resolve(realRoot, manifest.entry);
    if (!fs.existsSync(entryPath)) {
      throw new Error(`Entry file not found: ${entryPath}`);
    }
    const realEntry = fs.realpathSync(entryPath);
    if (realEntry !== realRoot && !realEntry.startsWith(realRoot + path.sep)) {
      throw new Error(`Entry path escapes module directory: ${manifest.entry}`);
    }
    if (!fs.statSync(realEntry).isFile()) {
      throw new Error(`Entry path must be a regular file: ${manifest.entry}`);
    }
  }
}

function cmdInit(id, flags) {
  if (!id) {
    console.error('Usage: bodock init <module-id> [--type=sysmod|firstmod|secondmod]');
    process.exit(1);
  }
  if (!/^[a-z0-9][a-z0-9-]{1,63}$/.test(String(id))) {
    console.error(`Invalid module id "${id}". Must match /^[a-z0-9][a-z0-9-]{1,63}$/`);
    process.exit(1);
  }
  const type = flags.type || 'firstmod';
  const targetDir = path.resolve(flags.dir || path.join(process.cwd(), id));
  fs.mkdirSync(targetDir, { recursive: true });

  if (type === 'sysmod') {
    const manifest = {
      id,
      name: id,
      version: '1.0.0',
      layer: 'sysmod',
      description: `Bo-dock Layer 1A system service module (${id})`,
      entry: 'service.js',
      permissions: ['sys.net', 'sys.fs', 'sys.ipc'],
      provides: [id],
      autoStart: true,
    };
    fs.writeFileSync(path.join(targetDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
    fs.writeFileSync(
      path.join(targetDir, 'service.js'),
      `// Bo-dock Layer 1A System Service: ${id}\n` +
        `export function onIpc(method, params, sys) {\n` +
        `  if (method === 'ping') return { ok: true, service: '${id}', ts: Date.now() };\n` +
        `  throw new Error('Unknown method: ' + method);\n` +
        `}\n`
    );
  } else if (type === 'firstmod') {
    const manifest = {
      id,
      name: id,
      version: '1.0.0',
      layer: 'firstmod',
      category: 'tools',
      description: `Bo-dock Layer 1B first-party module (${id})`,
      entry: 'logic.js',
      ui: {
        widget: 'widget.rfwtxt',
        app: 'app.rfwtxt',
        defaultSpanX: 2,
        defaultSpanY: 2,
      },
      icon: 'widgets',
      accentColor: '#3B82F6',
      permissions: ['sys.fs', 'sys.ipc'],
    };
    fs.writeFileSync(path.join(targetDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
    fs.writeFileSync(
      path.join(targetDir, 'widget.rfwtxt'),
      `import core.widgets;\nimport core.material;\n\n` +
        `widget root = Card(\n` +
        `  child: Padding(\n` +
        `    padding: [12.0],\n` +
        `    child: Column(\n` +
        `      crossAxisAlignment: "start",\n` +
        `      children: [\n` +
        `        Text(text: data.title, style: { fontSize: 16.0, fontWeight: "bold" }),\n` +
        `        SizedBox(height: 6.0),\n` +
        `        Text(text: data.subtitle),\n` +
        `      ],\n` +
        `    ),\n` +
        `  ),\n` +
        `);\n`
    );
    fs.writeFileSync(
      path.join(targetDir, 'app.rfwtxt'),
      `import core.widgets;\nimport core.material;\n\n` +
        `widget root = Scaffold(\n` +
        `  appBar: AppBar(title: Text(text: data.title)),\n` +
        `  body: Center(child: Text(text: data.subtitle)),\n` +
        `);\n`
    );
    fs.writeFileSync(
      path.join(targetDir, 'logic.js'),
      `// Bo-dock Layer 1B First-Party Module: ${id}\n` +
        `export function getInitialState() {\n` +
        `  return { title: '${id}', subtitle: 'Ready on Bo-dock' };\n` +
        `}\n` +
        `export function onEvent(name, args, state, sys) {\n` +
        `  return state;\n` +
        `}\n`
    );
  } else {
    const manifest = {
      id,
      name: id,
      version: '1.0.0',
      layer: 'secondmod',
      category: 'web',
      description: `Bo-dock Layer 2 web module (${id})`,
      entry: 'index.html',
      icon: 'public',
      accentColor: '#10B981',
      permissions: ['storage', 'auth.profile'],
    };
    fs.writeFileSync(path.join(targetDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
    fs.writeFileSync(
      path.join(targetDir, 'index.html'),
      `<!doctype html>\n<html lang="ko">\n<head><meta charset="utf-8"><title>${id}</title></head>\n` +
        `<body style="font-family:sans-serif;padding:24px;background:#0f172a;color:#f8fafc;">\n` +
        `  <h1>${id}</h1><p>Running inside Bo-dock second-layer sandbox.</p>\n` +
        `</body>\n</html>\n`
    );
  }
  console.log(`Initialized ${type} module at ${targetDir}`);
}

function packModule(moduleDir, outDir) {
  const absDir = path.resolve(moduleDir);
  const manifestPath = path.join(absDir, 'manifest.json');
  if (!fs.existsSync(manifestPath)) {
    throw new Error(`No manifest.json found in ${absDir}`);
  }
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
  validateManifest(manifest, absDir);

  if (!/^[a-z0-9][a-z0-9._-]{0,63}$/i.test(String(manifest.id || '')) || String(manifest.id).includes('..')) {
    throw new Error(`Unsafe manifest.id: ${manifest.id}`);
  }
  if (!/^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$/.test(String(manifest.version || ''))) {
    throw new Error(`Unsafe manifest.version: ${manifest.version}`);
  }
  fs.mkdirSync(outDir, { recursive: true });
  const bundleName = `${manifest.id}-${manifest.version}.bodock`;
  const bundlePath = path.join(outDir, bundleName);
  if (fs.existsSync(bundlePath)) fs.unlinkSync(bundlePath);

  // Use Python's standard zipfile (always available on Linux/macOS/CI without extra npm deps)
  execFileSync('python3', [
    '-c',
    `import os, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
real_src = os.path.realpath(src)
with zipfile.ZipFile(dst, 'w', zipfile.ZIP_DEFLATED) as zf:
    for root, dirs, files in os.walk(src, followlinks=False):
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(root, d))]
        for f in sorted(files):
            if f.startswith('.') or f.endswith('.bodock'):
                continue
            full = os.path.join(root, f)
            if os.path.islink(full):
                continue
            real_full = os.path.realpath(full)
            if not (real_full == real_src or real_full.startswith(real_src + os.sep)):
                continue
            rel = os.path.relpath(full, src)
            zf.write(full, rel)
`,
    absDir,
    bundlePath,
  ]);

  const sha256 = sha256File(bundlePath);
  const size = fs.statSync(bundlePath).size;
  const metaPath = path.join(outDir, `${manifest.id}.meta.json`);
  const meta = {
    ...manifest,
    bundle: bundleName,
    sha256,
    size,
    updatedAt: new Date().toISOString(),
  };
  fs.writeFileSync(metaPath, JSON.stringify(meta, null, 2) + '\n');
  console.log(`Packed ${manifest.id}@${manifest.version} -> ${bundleName} (${size} bytes, sha256:${sha256.slice(0, 12)}...)`);
  return meta;
}

function cmdPackAll(rootDir, outDir) {
  const absRoot = path.resolve(rootDir);
  const entries = fs.readdirSync(absRoot, { withFileTypes: true });
  const results = [];
  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const modDir = path.join(absRoot, entry.name);
    if (fs.existsSync(path.join(modDir, 'manifest.json'))) {
      results.push(packModule(modDir, outDir));
    }
  }
  return results;
}

function cmdRegistry(distDirs, flags) {
  const baseUrl = (flags['base-url'] || 'https://bdo.web.app/modules').replace(/\/$/, '');
  const outPath = path.resolve(flags.out || 'registry.json');
  const modules = [];

  for (const dir of distDirs) {
    const absDir = path.resolve(dir);
    if (!fs.existsSync(absDir)) continue;
    for (const file of fs.readdirSync(absDir).sort()) {
      if (!file.endsWith('.meta.json')) continue;
      const meta = JSON.parse(fs.readFileSync(path.join(absDir, file), 'utf8'));
      modules.push({
        ...meta,
        downloadUrl: `${baseUrl}/${meta.bundle}`,
      });
    }
  }

  const registry = {
    schemaVersion: 1,
    platform: 'Bo-dock',
    generatedAt: new Date().toISOString(),
    portalUrl: 'https://bodock.web.app',
    cdnBaseUrl: baseUrl,
    presets: {
      class: {
        name: 'Bo-dock Class (교실 전자칠판)',
        modules: [
          'sys-store',
          'sys-auth',
          'sys-rtdb',
          'sys-drive',
          'sys-neis',
          'second-layer',
          'mod-clock',
          'mod-timetable',
          'mod-meal',
          'mod-assessment',
          'mod-cloud',
          'mod-board-tools',
        ],
      },
      teacher: {
        name: 'Bo-dock · 교사용',
        modules: [
          'sys-store',
          'sys-auth',
          'sys-rtdb',
          'sys-drive',
          'sys-neis',
          'second-layer',
          'mod-teacher',
          'mod-timetable',
          'mod-meal',
          'mod-assessment',
          'mod-cloud',
        ],
      },
      student: {
        name: 'Bo-dock · 학생용',
        modules: [
          'sys-store',
          'sys-rtdb',
          'sys-neis',
          'second-layer',
          'mod-student',
          'mod-clock',
          'mod-timetable',
          'mod-meal',
          'mod-assessment',
        ],
      },
    },
    modules,
  };

  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify(registry, null, 2) + '\n');
  console.log(`Generated registry with ${modules.length} modules -> ${outPath}`);
}

function cmdDev(moduleDir, flags) {
  const absDir = path.resolve(moduleDir || '.');
  const port = Number(flags.port || 8787);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error(`Invalid port: ${flags.port}`);
  }
  const realRoot = fs.realpathSync(absDir);
  const server = http.createServer((req, res) => {
    const hostHdr = String(req.headers.host || '').trim().toLowerCase();
    if (!hostHdr || (hostHdr !== `127.0.0.1:${port}` && hostHdr !== `localhost:${port}` && hostHdr !== `[::1]:${port}`)) {
      res.writeHead(403, { 'X-Content-Type-Options': 'nosniff' });
      res.end('Forbidden');
      return;
    }
    let reqPath;
    try {
      reqPath = decodeURIComponent((req.url || '/').split('?')[0]);
    } catch {
      res.writeHead(400);
      res.end('Bad Request');
      return;
    }
    if (reqPath.includes('\0') || reqPath.includes('\\') || reqPath.includes(':')) {
      res.writeHead(400);
      res.end('Bad Request');
      return;
    }
    const target = path.resolve(absDir, '.' + (reqPath === '/' ? '/manifest.json' : reqPath));
    const rel = path.relative(absDir, target);
    let targetStat;
    try {
      targetStat = fs.statSync(target);
    } catch {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    if (rel === '..' || rel.startsWith('..' + path.sep) || path.isAbsolute(rel) || !targetStat.isFile()) {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    let realTarget;
    try {
      realTarget = fs.realpathSync(target);
    } catch {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    const realRel = path.relative(realRoot, realTarget);
    if (realRel === '..' || realRel.startsWith('..' + path.sep) || path.isAbsolute(realRel)) {
      res.writeHead(404);
      res.end('Not found');
      return;
    }
    const ext = path.extname(target).toLowerCase();
    const mime =
      ext === '.json'
        ? 'application/json'
        : ext === '.js'
          ? 'application/javascript'
          : ext === '.html'
            ? 'text/html; charset=utf-8'
            : 'text/plain; charset=utf-8';
    res.writeHead(200, {
      'Content-Type': mime,
      'X-Content-Type-Options': 'nosniff',
      'Cache-Control': 'no-store',
    });
    const stream = fs.createReadStream(target);
    stream.on('error', () => {
      if (!res.headersSent) res.writeHead(500);
      res.end('Internal Server Error');
    });
    stream.pipe(res);
  });
  server.listen(port, '127.0.0.1', () => {
    console.log(`Bo-dock dev server running at http://127.0.0.1:${port} (${absDir})`);
  });
}

const { args, flags } = parseArgs(process.argv.slice(2));
const cmd = args[0];

try {
  if (cmd === 'init') {
    cmdInit(args[1], flags);
  } else if (cmd === 'pack') {
    packModule(args[1] || '.', path.resolve(flags.out || 'dist'));
  } else if (cmd === 'pack-all') {
    cmdPackAll(args[1] || 'modules', path.resolve(flags.out || 'dist'));
  } else if (cmd === 'registry') {
    cmdRegistry(args.slice(1), flags);
  } else if (cmd === 'dev') {
    cmdDev(args[1], flags);
  } else {
    console.log(
      'Bo-dock CLI v1.0.0\n' +
        'Usage:\n' +
        '  bodock init <id> [--type=sysmod|firstmod|secondmod]\n' +
        '  bodock pack <moduleDir> [--out=dist]\n' +
        '  bodock pack-all <modulesDir> [--out=dist]\n' +
        '  bodock registry <distDir...> [--base-url=https://bdo.web.app/modules] [--out=registry.json]\n' +
        '  bodock dev <moduleDir> [--port=8787]'
    );
  }
} catch (err) {
  console.error('Error:', err.message);
  process.exit(1);
}
