import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const installDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const Parser = require(path.join(installDir, 'parser.js'));
const App = require(path.join(installDir, 'app.js'));

const sampleManifest = JSON.parse(fs.readFileSync(path.join(installDir, 'apps.json'), 'utf8'));

test('parser supports ?tab=uninstall, ?tab=install, and defaults invalid tabs to install', () => {
  assert.equal(Parser.normalizeTab('uninstall'), 'uninstall');
  assert.equal(Parser.normalizeTab('REMOVE'), 'uninstall');
  assert.equal(Parser.normalizeTab('install'), 'install');
  assert.equal(Parser.normalizeTab('unknown'), 'install');
  assert.equal(Parser.normalizeTab(null), 'install');

  const ctx = Parser.resolveInstallContext({
    hostname: 'windows.bodock.install.753210.xyz',
    search: '?tab=uninstall',
    userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    apps: sampleManifest.apps,
  });
  assert.equal(ctx.os, 'windows');
  assert.deepEqual(ctx.selectedApps, ['bodock']);
  assert.equal(ctx.tab, 'uninstall');
});

test('uninstall initial state defaults to step 1 and purgeData=false (preserve user data)', () => {
  const st = App.createInitialState();
  assert.equal(st.activeTab, 'install');
  assert.equal(st.uninstall.step, 1);
  assert.equal(st.uninstall.purgeData, false);
  assert.equal(st.uninstall.confirmChecked, false);
  assert.equal(st.uninstall.confirmText, '');
  assert.equal(st.uninstall.busy, false);
});

test('buildUninstallTargets excludes user data by default and adds data paths only when purgeData=true', () => {
  const winPreserve = App.buildUninstallTargets('windows', ['bodock'], false);
  assert.ok(winPreserve.some((t) => t.path.includes('Programs\\Bo-dock')));
  assert.ok(!winPreserve.some((t) => t.isData), 'Windows default must not include user data paths');

  const winPurge = App.buildUninstallTargets('windows', ['bodock'], true);
  assert.ok(winPurge.some((t) => t.isData && t.path.includes('%LOCALAPPDATA%\\Bodock')));
  assert.ok(winPurge.some((t) => t.path.includes('Bo-dock-Installer')));

  const macPreserve = App.buildUninstallTargets('macos', ['bodock', 'codock'], false);
  assert.ok(macPreserve.some((t) => t.path.includes('Bo-dock.app')));
  assert.ok(macPreserve.some((t) => t.path.includes('Codock Studio.app')));
  assert.ok(!macPreserve.some((t) => t.isData), 'macOS default must not include user data paths');

  const macPurge = App.buildUninstallTargets('macos', ['bodock'], true);
  assert.ok(macPurge.some((t) => t.isData && t.path.includes('Application Support/Bodock')));
  assert.ok(macPurge.some((t) => t.path.includes('.config/bodock-installer')));
});

test('2-step confirmation gate blocks execution until step 2 + checkbox + confirmation text', () => {
  assert.equal(
    App.canExecuteUninstall({ step: 1, confirmChecked: true, confirmText: '삭제', busy: false }, ['bodock']),
    false,
  );
  assert.equal(
    App.canExecuteUninstall({ step: 2, confirmChecked: false, confirmText: '삭제', busy: false }, ['bodock']),
    false,
  );
  assert.equal(
    App.canExecuteUninstall({ step: 2, confirmChecked: true, confirmText: 'nope', busy: false }, ['bodock']),
    false,
  );
  assert.equal(
    App.canExecuteUninstall({ step: 2, confirmChecked: true, confirmText: '삭제', busy: false }, []),
    false,
  );
  assert.equal(
    App.canExecuteUninstall({ step: 2, confirmChecked: true, confirmText: '삭제', busy: false }, ['bodock']),
    true,
  );
  assert.equal(
    App.canExecuteUninstall({ step: 2, confirmChecked: true, confirmText: 'DELETE', busy: false }, ['bodock']),
    true,
  );
});

test('controller posts POST /uninstall and polls GET /progress when bridge is connected', async () => {
  const calls = [];
  const fakeFetch = async (url, init) => {
    calls.push({ url, method: (init && init.method) || 'GET', body: init && init.body });
    if (url.endsWith('/apps.json')) {
      return { ok: true, status: 200, json: async () => sampleManifest };
    }
    if (url.endsWith('/ping')) {
      return { ok: true, status: 200, json: async () => ({ status: 'ready', os: 'macos', version: '1.0.0' }) };
    }
    if (url.endsWith('/progress')) {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          status: 'ok',
          progress: { phase: 'uninstalling', appId: 'bodock', step: 'removing-app', percent: 65, message: '앱 번들 제거 중' },
        }),
      };
    }
    if (url.endsWith('/uninstall')) {
      await new Promise((r) => setTimeout(r, 20));
      return {
        ok: true,
        status: 200,
        json: async () => ({
          status: 'ok',
          os: 'macos',
          purgeData: false,
          dryRun: false,
          results: [{ id: 'bodock', status: 'uninstalled', removed: [], skipped: [], failed: [] }],
        }),
      };
    }
    return { ok: false, status: 404, json: async () => ({}) };
  };

  const ctrl = App.createInstallerController({
    fetch: fakeFetch,
    getLocation: () => ({ hostname: 'install.753210.xyz', search: '?tab=uninstall&os=macos&app=bodock' }),
    getUserAgent: () => 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)',
    isDocumentHidden: () => false,
    pingIntervalMs: 10,
  });

  await ctrl.boot();
  await new Promise((r) => setTimeout(r, 30));
  assert.equal(ctrl.getState().activeTab, 'uninstall');
  assert.equal(ctrl.getState().bridgeConnected, true);

  // Blocked at step 1
  const blocked = await ctrl.startUninstall({ dryRun: false });
  assert.equal(blocked, null);

  // Pass 2-step confirmation gate
  ctrl.setUninstallStep(2);
  ctrl.setUninstallConfirmChecked(true);
  ctrl.setUninstallConfirmText('삭제');
  const res = await ctrl.startUninstall({ dryRun: false });
  assert.ok(res && res.response && res.response.status === 'ok');

  const uninstallCall = calls.find((c) => c.url.endsWith('/uninstall'));
  assert.ok(uninstallCall, 'POST /uninstall must be called');
  assert.deepEqual(JSON.parse(uninstallCall.body), { apps: ['bodock'], purgeData: false, dryRun: false });
  assert.ok(calls.some((c) => c.url.endsWith('/progress')), 'GET /progress must be polled during uninstall');
});

test('static security check: no innerHTML/insertAdjacentHTML in installer JS and no inline scripts/handlers in HTML', () => {
  const appJs = fs.readFileSync(path.join(installDir, 'app.js'), 'utf8');
  const parserJs = fs.readFileSync(path.join(installDir, 'parser.js'), 'utf8');
  const indexHtml = fs.readFileSync(path.join(installDir, 'index.html'), 'utf8');

  assert.equal(appJs.includes('innerHTML'), false, 'app.js must not use innerHTML');
  assert.equal(appJs.includes('insertAdjacentHTML'), false, 'app.js must not use insertAdjacentHTML');
  assert.equal(parserJs.includes('innerHTML'), false, 'parser.js must not use innerHTML');
  assert.equal(parserJs.includes('insertAdjacentHTML'), false, 'parser.js must not use insertAdjacentHTML');

  // Every <script> tag in index.html must have src= and empty body
  const scripts = [...indexHtml.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
  assert.ok(scripts.length >= 2, 'index.html should load parser.js and app.js');
  for (const [, attrs, body] of scripts) {
    assert.match(attrs, /\bsrc=/i, 'inline <script> without src is forbidden');
    assert.equal(body.trim(), '', 'script tag must not have inline body');
  }
  assert.doesNotMatch(indexHtml, /\son[a-z]+\s*=/i, 'inline event handlers (on*=) are forbidden');
});
