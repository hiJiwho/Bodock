import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const repoRoot = path.resolve(import.meta.dirname, '..', '..');
const installDir = path.join(repoRoot, 'hosting', 'install');

const Parser = require(path.join(installDir, 'parser.js'));
const App = require(path.join(installDir, 'app.js'));
const appsManifest = JSON.parse(fs.readFileSync(path.join(installDir, 'apps.json'), 'utf8'));

test('apps.json contains strictly bodock and codock (no bodock-tools) with valid OS support', () => {
  const ids = appsManifest.apps.map((a) => a.id);
  assert.deepEqual(ids, ['bodock', 'codock']);
  assert.ok(!ids.includes('bodock-tools'));

  const bodock = appsManifest.apps.find((a) => a.id === 'bodock');
  const codock = appsManifest.apps.find((a) => a.id === 'codock');

  assert.deepEqual(bodock.supportedOs, ['windows', 'macos', 'android']);
  assert.ok(bodock.platforms.windows.downloadUrl.endsWith('bodock-launcher-windows.zip'));
  assert.ok(bodock.platforms.macos.downloadUrl.endsWith('bodock-launcher-macos.zip'));
  assert.ok(bodock.platforms.android.downloadUrl.endsWith('bodock-launcher-android.apk'));

  assert.deepEqual(codock.supportedOs, ['windows', 'macos']);
  assert.equal(codock.platforms.android, undefined);
  assert.ok(codock.platforms.windows.downloadUrl.startsWith('https://github.com/hiJiwho/Codock/'));
  assert.ok(codock.platforms.macos.downloadUrl.startsWith('https://github.com/hiJiwho/Codock/'));
});

test('hostname parser handles all documented subdomain patterns', () => {
  const apps = appsManifest.apps;

  const r1 = Parser.resolveInstallContext({
    hostname: 'windows.bodock.install.753210.xyz',
    search: '',
    userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)',
    apps,
  });
  assert.equal(r1.os, 'windows');
  assert.equal(r1.osSource, 'subdomain');
  assert.deepEqual(r1.selectedApps, ['bodock']);
  assert.equal(r1.mode, 'command');

  const r2 = Parser.resolveInstallContext({
    hostname: 'macos.codock.install.753210.xyz',
    search: '',
    userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    apps,
  });
  assert.equal(r2.os, 'macos');
  assert.deepEqual(r2.selectedApps, ['codock']);
  assert.equal(r2.mode, 'command');

  const r3 = Parser.resolveInstallContext({
    hostname: 'android.bodock.install.753210.xyz',
    search: '',
    userAgent: 'Mozilla/5.0 (Windows NT 10.0)',
    apps,
  });
  assert.equal(r3.os, 'android');
  assert.deepEqual(r3.selectedApps, ['bodock']);
  assert.equal(r3.mode, 'apk-download');

  const r4 = Parser.resolveInstallContext({
    hostname: 'bodock.install.753210.xyz',
    search: '',
    userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)',
    apps,
  });
  assert.equal(r4.os, 'macos');
  assert.equal(r4.osSource, 'user-agent');
  assert.deepEqual(r4.selectedApps, ['bodock']);
  assert.equal(r4.mode, 'command');
});

test('hostname parser handles query params, unknown subdomains, invalid hosts, and codock+android unsupported', () => {
  const apps = appsManifest.apps;

  const q1 = Parser.resolveInstallContext({
    hostname: 'install.753210.xyz',
    search: '?app=bodock,codock&os=windows',
    userAgent: '',
    apps,
  });
  assert.equal(q1.os, 'windows');
  assert.equal(q1.osSource, 'query');
  assert.deepEqual(q1.selectedApps, ['bodock', 'codock']);

  const unknownSub = Parser.resolveInstallContext({
    hostname: 'foo.bar.install.753210.xyz',
    search: '?app=codock&os=macos',
    userAgent: '',
    apps,
  });
  assert.equal(unknownSub.os, 'macos');
  assert.deepEqual(unknownSub.selectedApps, ['codock']);
  assert.deepEqual(unknownSub.hostParsed.unknownLabels, ['bar', 'foo']);

  const invalidHost = Parser.resolveInstallContext({
    hostname: 'evil-install.753210.xyz',
    search: '?app=bodock',
    userAgent: 'Mozilla/5.0 (Linux; Android 14)',
    apps,
  });
  assert.equal(invalidHost.hostParsed.matchedBaseDomain, false);
  assert.equal(invalidHost.os, 'android');
  assert.equal(invalidHost.mode, 'apk-download');

  const codockAndroid = Parser.resolveInstallContext({
    hostname: 'android.codock.install.753210.xyz',
    search: '',
    userAgent: '',
    apps,
  });
  assert.equal(codockAndroid.os, 'android');
  assert.deepEqual(codockAndroid.selectedApps, ['codock']);
  assert.deepEqual(codockAndroid.unsupportedApps, ['codock']);
  assert.equal(codockAndroid.mode, 'unsupported');

  // iOS UA must not be misclassified as macOS
  assert.equal(
    Parser.detectOsFromUserAgent('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)'),
    null,
  );
  // bodock-tools query param must be ignored
  const qTools = Parser.parseQuery('?app=bodock-tools,bodock', apps);
  assert.deepEqual(qTools.apps, ['bodock']);
  assert.deepEqual(qTools.unknownApps, ['bodock-tools']);
});

test('controller boots, polls /ping, transitions to OPTIONS_READY, and posts /install payload', async () => {
  let pingCalls = 0;
  let capturedInstallBody = null;
  const phases = [];

  const mockFetch = async (url, init) => {
    if (url === './apps.json') {
      return { ok: true, status: 200, json: async () => appsManifest };
    }
    if (url === 'http://127.0.0.1:54321/ping') {
      pingCalls += 1;
      if (pingCalls === 1) {
        throw new Error('ECONNREFUSED');
      }
      return {
        ok: true,
        status: 200,
        json: async () => ({ status: 'ready', os: 'windows', version: '1.0.0' }),
      };
    }
    if (url === 'http://127.0.0.1:54321/install') {
      capturedInstallBody = JSON.parse(init.body);
      return {
        ok: true,
        status: 200,
        json: async () => ({
          status: 'ok',
          os: 'windows',
          results: [{ id: 'bodock', status: 'installed', launched: true }],
        }),
      };
    }
    throw new Error(`Unexpected URL: ${url}`);
  };

  const ctrl = App.createInstallerController({
    fetch: mockFetch,
    getLocation: () => ({ hostname: 'install.753210.xyz', search: '?app=bodock,codock' }),
    getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    pingIntervalMs: 10,
    pingTimeoutMs: 500,
    onStateChange: (s) => phases.push(s.phase),
  });

  await ctrl.boot();
  assert.equal(ctrl.getState().phase, App.STATES.WAITING_BRIDGE);

  // Wait for second ping to connect
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.equal(ctrl.getState().phase, App.STATES.OPTIONS_READY);
  assert.equal(ctrl.getState().bridgeConnected, true);

  ctrl.setOption('createDesktopShortcut', false);
  const res = await ctrl.startInstall();
  assert.equal(res.transport, 'http');
  assert.equal(ctrl.getState().phase, App.STATES.DONE);
  assert.deepEqual(
    capturedInstallBody.apps.map((a) => a.id),
    ['bodock', 'codock'],
  );
  assert.equal(capturedInstallBody.options.createDesktopShortcut, false);
  assert.equal(capturedInstallBody.options.createStartMenuShortcut, true);
  assert.equal(capturedInstallBody.options.launchAfterInstall, true);
});

test('controller pauses polling when document is hidden and resumes when visible', async () => {
  let hidden = true;
  let pingCount = 0;

  const ctrl = App.createInstallerController({
    fetch: async (url) => {
      if (url === './apps.json') return { ok: true, status: 200, json: async () => appsManifest };
      pingCount += 1;
      return { ok: false, status: 503, json: async () => ({}) };
    },
    getLocation: () => ({ hostname: 'install.753210.xyz', search: '' }),
    getUserAgent: () => 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)',
    isDocumentHidden: () => hidden,
    pingIntervalMs: 15,
  });

  await ctrl.boot();
  await new Promise((r) => setTimeout(r, 40));
  assert.equal(pingCount, 0, 'must not poll while hidden');

  hidden = false;
  ctrl.handleVisibilityChange();
  await new Promise((r) => setTimeout(r, 35));
  assert.ok(pingCount >= 1, 'must resume polling when visible');
  ctrl.stopPolling();
});

test('controller enters WebView2 launcher mode on bodock-inst UA and handles progress/complete messages', async () => {
  const posted = [];
  const ctrl = App.createInstallerController({
    fetch: async () => ({ ok: true, status: 200, json: async () => appsManifest }),
    getLocation: () => ({ hostname: 'install.753210.xyz', search: '?app=bodock' }),
    getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Edg/131.0 bodock-inst',
    getWebViewBridge: () => ({ postMessage: (msg) => posted.push(msg) }),
  });

  await ctrl.boot();
  assert.equal(ctrl.getState().isLauncher, true);
  assert.equal(ctrl.getState().phase, App.STATES.OPTIONS_READY);

  const res = await ctrl.startInstall();
  assert.equal(res.transport, 'webview');
  assert.equal(posted.length, 1);
  assert.equal(posted[0].action, 'install');
  assert.equal(ctrl.getState().phase, App.STATES.INSTALLING);

  ctrl.handleLauncherMessage({ type: 'progress', app: 'bodock', message: '압축 해제 중...' });
  assert.ok(ctrl.getState().progressLogs.some((l) => l.includes('압축 해제 중')));

  ctrl.handleLauncherMessage({ type: 'complete', results: [{ id: 'bodock', status: 'installed' }] });
  assert.equal(ctrl.getState().phase, App.STATES.DONE);
});

test('controller handles manifest load error, install error, and fallback downloads', async () => {
  const ctrlErr = App.createInstallerController({
    fetch: async () => ({ ok: false, status: 500, json: async () => ({}) }),
    getLocation: () => ({ hostname: 'install.753210.xyz', search: '' }),
    getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0)',
  });
  await ctrlErr.boot();
  assert.equal(ctrlErr.getState().phase, App.STATES.MANIFEST_ERROR);

  const fallbacksWin = App.getFallbackDownloads(appsManifest, 'windows', ['bodock', 'codock']);
  assert.equal(fallbacksWin.length, 2);
  assert.ok(fallbacksWin[0].downloadUrl.endsWith('.zip'));

  const fallbacksAndroid = App.getFallbackDownloads(appsManifest, 'android', ['bodock', 'codock']);
  assert.equal(fallbacksAndroid.length, 1);
  assert.equal(fallbacksAndroid[0].id, 'bodock');
  assert.ok(fallbacksAndroid[0].downloadUrl.endsWith('.apk'));
});

test('panel-unsupported includes Codock Web Studio and Bo-dock Android APK fallback links, and app.js uses natural Korean/OS casing', () => {
  const indexHtml = fs.readFileSync(path.join(installDir, 'index.html'), 'utf8');
  const panelMatch = indexHtml.match(/<section id="panel-unsupported"[\s\S]*?<\/section>/);
  assert.ok(panelMatch, 'hosting/install/index.html must contain #panel-unsupported');
  const panelHtml = panelMatch[0];
  assert.ok(panelHtml.includes('https://codock.753210.xyz'), '#panel-unsupported must link to https://codock.753210.xyz');
  assert.ok(panelHtml.includes('https://android.bodock.install.753210.xyz'), '#panel-unsupported must link to https://android.bodock.install.753210.xyz');

  const appSource = fs.readFileSync(path.join(installDir, 'app.js'), 'utf8');
  assert.ok(!appSource.includes('은(는)'), 'hosting/install/app.js must not use awkward 은(는) particle');

  assert.equal(App.formatOsLabel('android'), 'Android');
  assert.equal(App.formatOsLabel('windows'), 'Windows');
  assert.equal(App.formatOsLabel('macos'), 'macOS');
  assert.equal(
    App.formatUnsupportedAppMessage('Codock Studio', 'android'),
    'Codock Studio는 현재 선택한 Android 환경을 지원하지 않습니다.',
  );
  assert.equal(
    App.formatUnsupportedAppMessage('Bo-dock', 'android'),
    'Bo-dock은 현재 선택한 Android 환경을 지원하지 않습니다.',
  );
});

test('hosting/install includes compact modal wrapper for connected local bridge progress UI', () => {
  const indexHtml = fs.readFileSync(path.join(installDir, 'index.html'), 'utf8');
  const stylesCss = fs.readFileSync(path.join(installDir, 'styles.css'), 'utf8');
  const appSource = fs.readFileSync(path.join(installDir, 'app.js'), 'utf8');

  assert.ok(indexHtml.includes('id="gui-modal-backdrop"'), 'index.html must include #gui-modal-backdrop');
  assert.ok(indexHtml.includes('id="gui-modal-close-btn"'), 'index.html must include #gui-modal-close-btn');
  assert.ok(stylesCss.includes('.gui-modal-backdrop.is-modal'), 'styles.css must style .gui-modal-backdrop.is-modal');
  assert.ok(stylesCss.includes('max-width: 520px;'), 'modal width should be compact (~520px)');
  assert.ok(appSource.includes("classList.toggle('is-modal'"), 'app.js must toggle modal mode when bridge connects');
});

test('QA-D: boot() sets h1 textContent and document.title based on codock-only vs default selection', async () => {
  assert.equal(App.resolveInstallerTitle(['codock']), 'Codock 통합 인스톨러');
  assert.equal(App.resolveInstallerTitle(['bodock']), 'Bo-dock 통합 인스톨러');
  assert.equal(App.resolveInstallerTitle(['bodock', 'codock']), 'Bo-dock 통합 인스톨러');
  assert.equal(App.resolveInstallerTitle([]), 'Bo-dock 통합 인스톨러');

  const cases = [
    {
      hostname: 'windows.codock.install.753210.xyz',
      search: '',
      expected: 'Codock 통합 인스톨러',
    },
    {
      hostname: 'install.753210.xyz',
      search: '?app=codock',
      expected: 'Codock 통합 인스톨러',
    },
    {
      hostname: 'windows.bodock.install.753210.xyz',
      search: '',
      expected: 'Bo-dock 통합 인스톨러',
    },
    {
      hostname: 'install.753210.xyz',
      search: '?app=bodock,codock',
      expected: 'Bo-dock 통합 인스톨러',
    },
  ];

  for (const tc of cases) {
    const h1 = { textContent: 'initial' };
    const mockDoc = {
      title: 'initial',
      querySelector: (sel) => (sel === 'h1' ? h1 : null),
    };
    const ctrl = App.createInstallerController({
      fetch: async (url) => {
        if (url === './apps.json') return { ok: true, status: 200, json: async () => appsManifest };
        throw new Error('ECONNREFUSED');
      },
      getLocation: () => ({ hostname: tc.hostname, search: tc.search }),
      getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
      document: mockDoc,
      pingIntervalMs: 10000,
    });
    await ctrl.boot();
    ctrl.stopPolling();
    assert.equal(h1.textContent, tc.expected, `h1 mismatch for ${tc.hostname}${tc.search}`);
    assert.equal(mockDoc.title, tc.expected, `document.title mismatch for ${tc.hostname}${tc.search}`);
  }
});


test('origin_denied notifies listeners without ReferenceError (emit->notify) and startInstall guards double-submit/timeout', async () => {
  const manifest = appsManifest;
  const observed = [];
  let installCalls = 0;

  const ctrlDenied = App.createInstallerController({
    manifestUrl: '/apps.json',
    pingIntervalMs: 1000,
    getLocation: () => ({ hostname: 'windows.bodock.install.753210.xyz', search: '' }),
    getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    isDocumentHidden: () => false,
    document: { title: '', querySelector: () => null },
    fetch: async (url) => {
      if (url === '/apps.json') return { ok: true, status: 200, json: async () => manifest };
      if (url.endsWith('/ping')) {
        return { ok: false, status: 403, json: async () => ({ error: 'origin_denied', message: 'denied' }) };
      }
      return { ok: false, status: 404, json: async () => ({}) };
    },
    onStateChange: (s) => observed.push(s.phase),
  });

  await ctrlDenied.boot();
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(ctrlDenied.getState().phase, App.STATES.BRIDGE_DENIED);
  assert.ok(observed.includes(App.STATES.BRIDGE_DENIED));

  const ctrlTimeout = App.createInstallerController({
    manifestUrl: '/apps.json',
    pingIntervalMs: 1000,
    installTimeoutMs: 30,
    getLocation: () => ({ hostname: 'windows.bodock.install.753210.xyz', search: '' }),
    getUserAgent: () => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    isDocumentHidden: () => false,
    document: { title: '', querySelector: () => null },
    fetch: async (url, init) => {
      if (url === '/apps.json') return { ok: true, status: 200, json: async () => manifest };
      if (url.endsWith('/ping')) {
        return { ok: true, status: 200, json: async () => ({ status: 'ready', os: 'windows', version: '1.0.0' }) };
      }
      if (url.endsWith('/install')) {
        installCalls += 1;
        return new Promise((_resolve, reject) => {
          init.signal.addEventListener('abort', () => reject(new Error('aborted')));
        });
      }
      return { ok: false, status: 404, json: async () => ({}) };
    },
  });

  await ctrlTimeout.boot();
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(ctrlTimeout.getState().phase, App.STATES.OPTIONS_READY);

  const p1 = ctrlTimeout.startInstall();
  const p2 = ctrlTimeout.startInstall();
  assert.equal(await p2, null);
  assert.equal(installCalls, 1);
  assert.equal(await p1, null);
  assert.equal(ctrlTimeout.getState().phase, App.STATES.INSTALL_ERROR);
  assert.ok(ctrlTimeout.getState().errorMessage.includes('초과'));
});
