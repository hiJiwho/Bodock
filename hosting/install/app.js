(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    const parser = require('./parser.js');
    module.exports = factory(parser);
  } else {
    root.BodockInstallerApp = factory(root.BodockInstallerParser);
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function (Parser) {
  'use strict';

  const DEFAULT_BRIDGE_URL = 'http://127.0.0.1:54321';
  const PING_TIMEOUT_MS = 1500;
  const PING_INTERVAL_MS = 1800;

  const STATES = Object.freeze({
    BOOT: 'BOOT',
    MANIFEST_ERROR: 'MANIFEST_ERROR',
    UNSUPPORTED: 'UNSUPPORTED',
    ANDROID_DOWNLOAD: 'ANDROID_DOWNLOAD',
    WAITING_BRIDGE: 'WAITING_BRIDGE',
    PENDING_CONSENT: 'PENDING_CONSENT',
    BRIDGE_DENIED: 'BRIDGE_DENIED',
    OPTIONS_READY: 'OPTIONS_READY',
    INSTALLING: 'INSTALLING',
    DONE: 'DONE',
    INSTALL_ERROR: 'INSTALL_ERROR',
  });

  function createInitialState() {
    return {
      phase: STATES.BOOT,
      manifest: null,
      os: null,
      osSource: 'none',
      selectedApps: [],
      isLauncher: false,
      bridgeConnected: false,
      bridgeOs: null,
      bridgeVersion: null,
      options: {
        createDesktopShortcut: true,
        createStartMenuShortcut: true,
        launchAfterInstall: true,
      },
      progressLogs: [],
      results: [],
      errorMessage: null,
    };
  }

  function validateManifest(manifest) {
    if (!manifest || typeof manifest !== 'object') {
      throw new Error('apps.json 형식이 올바르지 않습니다.');
    }
    if (!Array.isArray(manifest.apps) || manifest.apps.length === 0) {
      throw new Error('apps.json에 설치 가능한 앱 목록이 없습니다.');
    }
    for (const app of manifest.apps) {
      if (!app || typeof app.id !== 'string' || !app.id.trim()) {
        throw new Error('apps.json의 앱 항목에 id가 누락되었습니다.');
      }
      if (!app.platforms || typeof app.platforms !== 'object') {
        throw new Error(`apps.json의 '${app.id}'에 platforms 정의가 없습니다.`);
      }
    }
    return manifest;
  }

  function formatOsLabel(os) {
    const key = String(os || '').trim().toLowerCase();
    if (key === 'windows') return 'Windows';
    if (key === 'macos') return 'macOS';
    if (key === 'android') return 'Android';
    return os ? String(os) : '알 수 없음';
  }

  function pickKoreanTopicParticle(text) {
    const trimmed = String(text || '').trim();
    if (!trimmed) return '는';
    const lastChar = trimmed[trimmed.length - 1];
    const code = lastChar.charCodeAt(0);
    // Hangul syllables: U+AC00..U+D7A3
    if (code >= 0xac00 && code <= 0xd7a3) {
      return (code - 0xac00) % 28 !== 0 ? '은' : '는';
    }
    // Common ASCII/English endings (e.g., Codock Studio -> 는, Bodock -> 은)
    const lower = lastChar.toLowerCase();
    if ('aeiouyrw'.includes(lower)) return '는';
    if (/[a-z0-9]/.test(lower)) return '은';
    return '는';
  }

  function formatUnsupportedAppMessage(appName, os) {
    const name = String(appName || '').trim();
    const osLabel = formatOsLabel(os);
    const particle = pickKoreanTopicParticle(name);
    return `${name}${particle} 현재 선택한 ${osLabel} 환경을 지원하지 않습니다.`;
  }

  function resolveInstallerTitle(selectedApps) {
    const isCodockOnly =
      Array.isArray(selectedApps) &&
      selectedApps.length === 1 &&
      String(selectedApps[0] || '').toLowerCase() === 'codock';
    return isCodockOnly ? 'Codock 통합 인스톨러' : 'Bodock 통합 인스톨러';
  }

  function safeHttpsUrl(rawUrl) {
    if (typeof rawUrl !== 'string') return '#';
    const trimmed = rawUrl.trim();
    try {
      const parsed = new URL(trimmed);
      return parsed.protocol === 'https:' ? parsed.href : '#';
    } catch {
      return '#';
    }
  }

  function getAppMeta(manifest, appId) {
    if (!manifest || !Array.isArray(manifest.apps)) return null;
    const key = String(appId || '').toLowerCase();
    return manifest.apps.find((a) => a.id.toLowerCase() === key) || null;
  }

  function getSupportedSelectedApps(manifest, os, selectedApps) {
    if (!manifest || !os) return [];
    return selectedApps.filter((id) => {
      const meta = getAppMeta(manifest, id);
      return meta && Parser.isAppSupportedOnOs(meta, os);
    });
  }

  function buildInstallPayload(manifest, os, selectedApps, options) {
    if (os !== 'windows' && os !== 'macos') {
      throw new Error(`로컬 에이전트 설치는 Windows/macOS만 지원합니다 (현재: ${os || '알 수 없음'}).`);
    }
    const items = [];
    for (const appId of selectedApps) {
      const meta = getAppMeta(manifest, appId);
      if (!meta || !Parser.isAppSupportedOnOs(meta, os)) continue;
      const plat = meta.platforms[os];
      if (!plat || !plat.downloadUrl) {
        throw new Error(`${meta.name}의 ${formatOsLabel(os)} 다운로드 URL이 설정되지 않았습니다.`);
      }
      const itemObj = {
        id: meta.id,
        name: meta.name,
        downloadUrl: plat.downloadUrl,
        fileName: plat.fileName || '',
        bundleName: plat.bundleName || '',
        installSubDir: plat.installSubDir || '',
        shortcutName: plat.shortcutName || meta.name,
      };
      if (typeof plat.sha256 === 'string' && /^[0-9a-fA-F]{64}$/.test(plat.sha256.trim())) {
        itemObj.sha256 = plat.sha256.trim().toLowerCase();
      }
      items.push(itemObj);
    }
    if (items.length === 0) {
      throw new Error('설치할 앱을 하나 이상 선택해 주세요.');
    }
    return {
      apps: items,
      options: {
        createDesktopShortcut: Boolean(options && options.createDesktopShortcut),
        createStartMenuShortcut: Boolean(options && options.createStartMenuShortcut),
        launchAfterInstall: Boolean(options && options.launchAfterInstall),
      },
    };
  }

  function getFallbackDownloads(manifest, os, selectedApps) {
    if (!manifest || !os) return [];
    const ids = selectedApps.length > 0 ? selectedApps : manifest.apps.map((a) => a.id);
    const out = [];
    for (const id of ids) {
      const meta = getAppMeta(manifest, id);
      if (!meta) continue;
      const plat = meta.platforms && meta.platforms[os];
      if (!plat || !plat.downloadUrl) continue;
      out.push({
        id: meta.id,
        name: meta.name,
        fileName: plat.fileName || '',
        downloadUrl: plat.downloadUrl,
        releasePageUrl: meta.releasePageUrl || '',
        intelDownloadUrl: plat.intelDownloadUrl || null,
        installerUrl: plat.installerUrl || null,
      });
    }
    return out;
  }

  function computeIdlePhase(state) {
    if (!state.manifest) return STATES.MANIFEST_ERROR;
    const os = state.os;
    const supported = getSupportedSelectedApps(state.manifest, os, state.selectedApps);

    if (os && state.selectedApps.length > 0 && supported.length === 0) {
      return STATES.UNSUPPORTED;
    }
    if (os === 'android') {
      return STATES.ANDROID_DOWNLOAD;
    }
    if (state.isLauncher && os === 'windows') {
      return STATES.OPTIONS_READY;
    }
    if (state.bridgeConnected && (os === 'windows' || os === 'macos')) {
      return STATES.OPTIONS_READY;
    }
    return STATES.WAITING_BRIDGE;
  }

  /**
   * Core controller (DOM-independent so it can be unit-tested in Node).
   */
  function createInstallerController(deps) {
    const fetchImpl = (deps && deps.fetch) || (typeof fetch === 'function' ? fetch.bind(globalThis) : null);
    const getLocation = (deps && deps.getLocation) || (() => ({
      hostname: typeof window !== 'undefined' ? window.location.hostname : 'install.753210.xyz',
      search: typeof window !== 'undefined' ? window.location.search : '',
    }));
    const getUserAgent = (deps && deps.getUserAgent) || (() => (typeof navigator !== 'undefined' ? navigator.userAgent : ''));
    const getWebViewBridge = (deps && deps.getWebViewBridge) || (() => (
      typeof window !== 'undefined' && window.chrome && window.chrome.webview ? window.chrome.webview : null
    ));
    const isDocumentHidden = (deps && deps.isDocumentHidden) || (() => (
      typeof document !== 'undefined' ? Boolean(document.hidden) : false
    ));
    const doc = (deps && deps.document) || (typeof document !== 'undefined' ? document : null);
    const setTimer = (deps && deps.setTimeout) || setTimeout;
    const clearTimer = (deps && deps.clearTimeout) || clearTimeout;
    const onStateChange = (deps && deps.onStateChange) || (() => {});
    const manifestUrl = (deps && deps.manifestUrl) || './apps.json';
    const pingTimeoutMs = (deps && deps.pingTimeoutMs) || PING_TIMEOUT_MS;
    const installTimeoutMs = (deps && deps.installTimeoutMs) || 180000;
    const pingIntervalMs = (deps && deps.pingIntervalMs) || PING_INTERVAL_MS;

    const state = createInitialState();
    let pollTimerId = null;
    let activeAbort = null;
    let pollingActive = false;
    let progressActive = false;
    let progressTimerId = null;
    let progressAbort = null;

    function stopProgressPolling() {
      progressActive = false;
      if (progressTimerId !== null) {
        clearTimer(progressTimerId);
        progressTimerId = null;
      }
      if (progressAbort) {
        try { progressAbort.abort(); } catch (err) { console.debug('[installer] progress abort failed:', err); }
        progressAbort = null;
      }
    }

    function formatProgressLine(p) {
      if (!p || typeof p !== 'object') return '';
      const msg = p.message || p.step || '';
      if (!msg) return '';
      const pct = typeof p.percent === 'number' ? ` (${Math.max(0, Math.min(100, Math.round(p.percent)))}%)` : '';
      return p.appId ? `[${p.appId}] ${msg}${pct}` : `${msg}${pct}`;
    }

    async function pollProgressOnce() {
      if (!progressActive || !fetchImpl) return;
      const controller = typeof AbortController === 'function' ? new AbortController() : null;
      progressAbort = controller;
      const timeoutId = controller
        ? setTimer(() => { try { controller.abort(); } catch (err) { console.debug('[installer] progress abort failed:', err); } }, pingTimeoutMs)
        : null;
      try {
        const res = await fetchImpl(`${bridgeBaseUrl()}/progress`, {
          method: 'GET',
          mode: 'cors',
          credentials: 'omit',
          cache: 'no-store',
          signal: controller ? controller.signal : undefined,
        });
        if (res && res.ok) {
          const data = await res.json().catch(() => null);
          const line = formatProgressLine(data && data.progress);
          if (line && state.phase === STATES.INSTALLING && state.progressLogs[state.progressLogs.length - 1] !== line) {
            state.progressLogs.push(line);
            notify();
          }
        }
      } catch (err) {
        console.debug('[installer] progress poll failed:', err);
      } finally {
        if (timeoutId !== null) clearTimer(timeoutId);
        if (progressAbort === controller) progressAbort = null;
      }
      if (progressActive) {
        progressTimerId = setTimer(() => {
          progressTimerId = null;
          pollProgressOnce();
        }, 500);
      }
    }

    function startProgressPolling() {
      if (progressActive) return;
      progressActive = true;
      pollProgressOnce();
    }

    function notify() {
      onStateChange(Object.assign({}, state, {
        selectedApps: state.selectedApps.slice(),
        options: Object.assign({}, state.options),
        progressLogs: state.progressLogs.slice(),
        results: state.results.slice(),
      }));
    }

    function bridgeBaseUrl() {
      return (state.manifest && state.manifest.site && state.manifest.site.bridgeUrl) || DEFAULT_BRIDGE_URL;
    }

    function stopPolling() {
      pollingActive = false;
      if (pollTimerId !== null) {
        clearTimer(pollTimerId);
        pollTimerId = null;
      }
      if (activeAbort) {
        try { activeAbort.abort(); } catch (err) { console.debug('[installer] activeAbort failed:', err); }
        activeAbort = null;
      }
    }

    async function pingOnce() {
      if (!fetchImpl) return null;
      const controller = typeof AbortController === 'function' ? new AbortController() : null;
      activeAbort = controller;
      const timeoutId = controller
        ? setTimer(() => { try { controller.abort(); } catch (err) { console.debug('[installer] ping abort failed:', err); } }, pingTimeoutMs)
        : null;

      try {
        const res = await fetchImpl(`${bridgeBaseUrl()}/ping`, {
          method: 'GET',
          mode: 'cors',
          credentials: 'omit',
          cache: 'no-store',
          signal: controller ? controller.signal : undefined,
        });
        if (!res) return null;
        if (res.status === 403) {
          try {
            const errData = await res.json();
            if (errData && errData.error === 'origin_denied') {
              return { denied: true, message: errData.message || '로컬 인스톨러 브리지 Origin 승인이 거부되었습니다.' };
            }
          } catch (err) {
            console.debug('[installer] failed to parse 403 bridge response:', err);
          }
          return null;
        }
        if (!res.ok) return null;
        const data = await res.json();
        if (data && data.status === 'ready' && (data.os === 'windows' || data.os === 'macos')) {
          return data;
        }
        return null;
      } catch (_) {
        return null;
      } finally {
        if (timeoutId !== null) clearTimer(timeoutId);
        if (activeAbort === controller) activeAbort = null;
      }
    }

    function shouldPoll() {
      if (state.phase !== STATES.WAITING_BRIDGE) return false;
      if (state.isLauncher) return false;
      if (state.os !== 'windows' && state.os !== 'macos') return false;
      if (isDocumentHidden()) return false;
      return true;
    }

    async function pollLoop() {
      if (!pollingActive || !shouldPoll()) {
        pollingActive = false;
        return;
      }
      const pong = await pingOnce();
      if (!pollingActive) return;

      if (pong && pong.denied) {
        pollingActive = false;
        state.bridgeConnected = false;
        state.phase = STATES.BRIDGE_DENIED;
        state.errorMessage = pong.message || '로컬 인스톨러 브리지 Origin 승인이 거부되었습니다. 에이전트를 다시 실행해 주세요.';
        notify();
        return;
      }
      if (pong) {
        state.bridgeConnected = true;
        state.bridgeOs = pong.os;
        state.bridgeVersion = pong.version || '1.0.0';
        state.os = pong.os;
        state.osSource = 'bridge';
        state.phase = computeIdlePhase(state);
        stopPolling();
        notify();
        return;
      }

      if (pollingActive && shouldPoll()) {
        pollTimerId = setTimer(() => {
          pollTimerId = null;
          pollLoop();
        }, pingIntervalMs);
      }
    }

    function startPolling() {
      if (pollingActive || !shouldPoll()) return;
      pollingActive = true;
      pollLoop();
    }

    function handleVisibilityChange() {
      if (isDocumentHidden()) {
        stopPolling();
      } else if (state.phase === STATES.WAITING_BRIDGE || state.phase === STATES.BRIDGE_DENIED) {
        startPolling();
      }
    }

    async function boot() {
      state.phase = STATES.BOOT;
      state.errorMessage = null;
      notify();

      try {
        if (!fetchImpl) throw new Error('fetch API를 사용할 수 없습니다.');
        const res = await fetchImpl(manifestUrl, { cache: 'no-store' });
        if (!res || !res.ok) {
          throw new Error(`apps.json 로드 실패 (HTTP ${res ? res.status : 'unknown'})`);
        }
        const json = validateManifest(await res.json());
        state.manifest = json;

        const loc = getLocation();
        const ua = getUserAgent();
        const resolved = Parser.resolveInstallContext({
          hostname: loc.hostname,
          search: loc.search,
          userAgent: ua,
          apps: json.apps,
          defaultApps: json.defaultApps || ['bodock'],
          baseDomain: (json.site && json.site.baseDomain) || Parser.DEFAULT_BASE_DOMAIN,
        });

        state.os = resolved.os || 'windows';
        state.osSource = resolved.osSource;
        state.selectedApps = resolved.selectedApps.slice();
        state.isLauncher = resolved.isLauncher;
        state.phase = computeIdlePhase(state);
        if (doc) {
          const installerTitle = resolveInstallerTitle(state.selectedApps);
          doc.title = installerTitle;
          if (typeof doc.querySelector === 'function') {
            const h1 = doc.querySelector('h1');
            if (h1) h1.textContent = installerTitle;
          }
        }
        notify();

        if (state.phase === STATES.WAITING_BRIDGE) {
          startPolling();
        }
      } catch (err) {
        state.phase = STATES.MANIFEST_ERROR;
        state.errorMessage = err && err.message ? err.message : String(err);
        stopPolling();
        notify();
      }
      return state;
    }

    function selectOs(nextOs) {
      const normalized = Parser.normalizeOs(nextOs);
      if (!normalized) return;
      stopPolling();
      state.os = normalized;
      state.osSource = 'user';
      state.errorMessage = null;
      if (state.bridgeOs && state.bridgeOs !== normalized) {
        state.bridgeConnected = false;
      }
      state.phase = computeIdlePhase(state);
      notify();
      if (state.phase === STATES.WAITING_BRIDGE) {
        startPolling();
      }
    }

    function toggleApp(appId, checked) {
      const key = String(appId || '').toLowerCase();
      const meta = getAppMeta(state.manifest, key);
      if (!meta) return;
      const exists = state.selectedApps.includes(key);
      const shouldInclude = typeof checked === 'boolean' ? checked : !exists;
      if (shouldInclude && !exists) {
        state.selectedApps.push(key);
      } else if (!shouldInclude && exists) {
        state.selectedApps = state.selectedApps.filter((id) => id !== key);
      }
      state.errorMessage = null;
      if (state.phase !== STATES.INSTALLING) {
        state.phase = computeIdlePhase(state);
      }
      notify();
      if (state.phase === STATES.WAITING_BRIDGE) {
        startPolling();
      }
    }

    function setOption(key, value) {
      if (Object.prototype.hasOwnProperty.call(state.options, key)) {
        state.options[key] = Boolean(value);
        notify();
      }
    }

    function handleLauncherMessage(rawMessage) {
      let msg = rawMessage;
      if (typeof rawMessage === 'string') {
        try { msg = JSON.parse(rawMessage); } catch (_) { return; }
      }
      if (!msg || typeof msg !== 'object') return;

      if (msg.type === 'progress') {
        const line = msg.app ? `[${msg.app}] ${msg.message || msg.stage || ''}` : (msg.message || '');
        if (line) state.progressLogs.push(line);
        notify();
      } else if (msg.type === 'complete') {
        state.phase = STATES.DONE;
        state.results = Array.isArray(msg.results) ? msg.results : [];
        state.progressLogs.push('설치가 완료되었습니다.');
        notify();
      } else if (msg.type === 'error') {
        state.phase = STATES.INSTALL_ERROR;
        state.errorMessage = msg.message || '설치 중 오류가 발생했습니다.';
        state.progressLogs.push(`[오류] ${state.errorMessage}`);
        notify();
      }
    }

    async function startInstall() {
      if (state.phase === STATES.INSTALLING) {
        return null;
      }
      let payload;
      try {
        payload = buildInstallPayload(state.manifest, state.os, state.selectedApps, state.options);
      } catch (err) {
        state.phase = STATES.INSTALL_ERROR;
        state.errorMessage = err.message;
        notify();
        return null;
      }

      stopPolling();
      state.phase = STATES.INSTALLING;
      state.errorMessage = null;
      state.results = [];
      state.progressLogs = [`설치 요청 전송: ${payload.apps.map((a) => a.name).join(', ')}`];
      notify();

      // Mode A: Native Windows WebView2 Install.exe launcher
      const webview = getWebViewBridge();
      if (state.isLauncher && webview && typeof webview.postMessage === 'function') {
        webview.postMessage({
          action: 'install',
          apps: payload.apps,
          options: payload.options,
        });
        return { transport: 'webview', payload };
      }

      // Mode B: Local HTTP agent bridge (127.0.0.1:54321)
      const controller = typeof AbortController === 'function' ? new AbortController() : null;
      let timedOut = false;
      const installTimer = controller
        ? setTimer(() => {
          timedOut = true;
          try { controller.abort(); } catch (err) { console.debug('[installer] install abort failed:', err); }
        }, installTimeoutMs)
        : null;
      try {
        startProgressPolling();
        const res = await fetchImpl(`${bridgeBaseUrl()}/install`, {
          method: 'POST',
          mode: 'cors',
          credentials: 'omit',
          cache: 'no-store',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload),
          signal: controller ? controller.signal : undefined,
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok || data.status === 'error') {
          throw new Error(data.message || data.error || `설치 실패 (HTTP ${res.status})`);
        }
        state.phase = STATES.DONE;
        state.results = Array.isArray(data.results) ? data.results : [];
        state.progressLogs.push('모든 앱 설치가 완료되었습니다. 로컬 에이전트가 자동 종료됩니다.');
        state.bridgeConnected = false;
        notify();
        return { transport: 'http', payload, response: data };
      } catch (err) {
        state.phase = STATES.INSTALL_ERROR;
        state.errorMessage = timedOut
          ? '로컬 에이전트 설치 응답 시간이 초과되었습니다.'
          : (err && err.message ? err.message : '로컬 에이전트와 통신하지 못했습니다.');
        state.progressLogs.push(`[오류] ${state.errorMessage}`);
        notify();
        return null;
      } finally {
        stopProgressPolling();
        if (installTimer !== null) clearTimer(installTimer);
      }
    }

    function retryAfterError() {
      state.errorMessage = null;
      state.phase = computeIdlePhase(state);
      notify();
      if (state.phase === STATES.WAITING_BRIDGE) {
        startPolling();
      }
    }

    return {
      STATES,
      getState: () => state,
      boot,
      selectOs,
      toggleApp,
      setOption,
      pingOnce,
      startPolling,
      stopPolling,
      handleVisibilityChange,
      handleLauncherMessage,
      startInstall,
      retryAfterError,
    };
  }

  function mountDom() {
    if (typeof document === 'undefined') return null;

    const el = {
      statusPill: document.getElementById('status-pill'),
      statusText: document.getElementById('status-text'),
      osTabs: document.querySelectorAll('[data-os-tab]'),
      appGrid: document.getElementById('app-grid'),
      panelError: document.getElementById('panel-error'),
      panelErrorText: document.getElementById('panel-error-text'),
      panelUnsupported: document.getElementById('panel-unsupported'),
      panelUnsupportedText: document.getElementById('panel-unsupported-text'),
      panelAndroid: document.getElementById('panel-android'),
      androidDownloadBtn: document.getElementById('android-download-btn'),
      androidReleaseLink: document.getElementById('android-release-link'),
      panelCommand: document.getElementById('panel-command'),
      cmdTitle: document.getElementById('cmd-title'),
      cmdCode: document.getElementById('cmd-code'),
      cmdCopyBtn: document.getElementById('cmd-copy-btn'),
      cmdSteps: document.getElementById('cmd-steps'),
      winExeWrap: document.getElementById('win-exe-wrap'),
      winExeBtn: document.getElementById('win-exe-btn'),
      guiModalBackdrop: document.getElementById('gui-modal-backdrop'),
      guiModalCloseBtn: document.getElementById('gui-modal-close-btn'),
      panelGui: document.getElementById('panel-gui'),
      guiHeading: document.getElementById('gui-heading'),
      optDesktopWrap: document.getElementById('opt-desktop-wrap'),
      optStartWrap: document.getElementById('opt-start-wrap'),
      optDesktop: document.getElementById('opt-desktop'),
      optStart: document.getElementById('opt-start'),
      optLaunch: document.getElementById('opt-launch'),
      installStartBtn: document.getElementById('install-start-btn'),
      installRetryBtn: document.getElementById('install-retry-btn'),
      installBanner: document.getElementById('install-banner'),
      progressLog: document.getElementById('progress-log'),
      fallbackList: document.getElementById('fallback-list'),
    };

    let modalDismissed = false;

    const controller = createInstallerController({
      onStateChange: render,
    });

    function render(state) {
      // Status pill
      if (state.phase === STATES.MANIFEST_ERROR || state.phase === STATES.INSTALL_ERROR) {
        el.statusPill.dataset.state = 'error';
        el.statusText.textContent = '오류 발생';
      } else if (state.isLauncher) {
        el.statusPill.dataset.state = 'ready';
        el.statusText.textContent = 'Install.exe 런처 연결됨';
      } else if (state.bridgeConnected) {
        el.statusPill.dataset.state = 'ready';
        el.statusText.textContent = `로컬 에이전트 연결됨 (${formatOsLabel(state.bridgeOs)})`;
      } else if (state.os === 'android') {
        el.statusPill.dataset.state = 'ready';
        el.statusText.textContent = 'Android APK 다운로드 모드';
      } else if (state.phase === STATES.INSTALLING) {
        el.statusPill.dataset.state = 'ready';
        el.statusText.textContent = '설치 진행 중...';
      } else if (state.phase === STATES.DONE) {
        el.statusPill.dataset.state = 'ready';
        el.statusText.textContent = '설치 완료';
      } else {
        el.statusPill.dataset.state = 'waiting';
        el.statusText.textContent = '로컬 에이전트 대기 중 (127.0.0.1:54321)';
      }

      // OS Tabs
      el.osTabs.forEach((btn) => {
        btn.classList.toggle('active', btn.dataset.osTab === state.os);
      });

      // App Cards
      el.appGrid.innerHTML = '';
      if (state.manifest && Array.isArray(state.manifest.apps)) {
        for (const app of state.manifest.apps) {
          const supported = Parser.isAppSupportedOnOs(app, state.os);
          const selected = state.selectedApps.includes(app.id);
          const card = document.createElement('label');
          card.className = 'app-card' + (selected ? ' selected' : '') + (!supported ? ' disabled' : '');

          const head = document.createElement('div');
          head.className = 'app-card-head';

          const nameWrap = document.createElement('span');
          nameWrap.className = 'app-card-name';
          const cb = document.createElement('input');
          cb.type = 'checkbox';
          cb.checked = selected;
          cb.disabled = state.phase === STATES.INSTALLING || (!supported && !selected);
          cb.addEventListener('change', () => controller.toggleApp(app.id, cb.checked));
          const titleSpan = document.createElement('span');
          titleSpan.textContent = app.name;
          nameWrap.append(cb, titleSpan);

          const badges = document.createElement('span');
          badges.className = 'os-badges';
          for (const osKey of app.supportedOs || []) {
            const b = document.createElement('span');
            b.className = 'badge';
            b.textContent = osKey === 'windows' ? 'Win' : osKey === 'macos' ? 'macOS' : 'Android';
            badges.appendChild(b);
          }

          head.append(nameWrap, badges);

          const desc = document.createElement('p');
          desc.className = 'app-card-desc';
          desc.textContent = supported
            ? app.tagline
            : formatUnsupportedAppMessage(app.name, state.os);

          card.append(head, desc);
          el.appGrid.appendChild(card);
        }
      }

      // Hide all mode panels first
      el.panelError.classList.add('hidden');
      el.panelUnsupported.classList.add('hidden');
      el.panelAndroid.classList.add('hidden');
      el.panelCommand.classList.add('hidden');
      el.panelGui.classList.add('hidden');
      if (el.guiModalBackdrop) {
        el.guiModalBackdrop.classList.add('hidden');
        el.guiModalBackdrop.classList.remove('is-modal');
      }
      if (el.guiModalCloseBtn) el.guiModalCloseBtn.classList.add('hidden');

      if (state.phase === STATES.MANIFEST_ERROR) {
        el.panelError.classList.remove('hidden');
        el.panelErrorText.textContent = state.errorMessage || '설치 메타데이터를 불러오지 못했습니다.';
      } else if (state.phase === STATES.UNSUPPORTED) {
        el.panelUnsupported.classList.remove('hidden');
        el.panelUnsupportedText.textContent =
          '선택한 앱은 현재 OS를 지원하지 않습니다. (Codock Studio는 Windows · macOS 전용이며, Android는 Bodock만 지원합니다.)';
      } else if (state.phase === STATES.ANDROID_DOWNLOAD) {
        el.panelAndroid.classList.remove('hidden');
        const bodock = getAppMeta(state.manifest, 'bodock');
        const apk = bodock && bodock.platforms && bodock.platforms.android;
        if (apk && apk.downloadUrl) {
          el.androidDownloadBtn.href = safeHttpsUrl(apk.downloadUrl);
          el.androidDownloadBtn.textContent = `Bodock Android APK 다운로드 (${apk.fileName})`;
        }
        if (bodock && bodock.releasePageUrl) {
          el.androidReleaseLink.href = safeHttpsUrl(bodock.releasePageUrl);
        }
      } else if (state.phase === STATES.WAITING_BRIDGE) {
        el.panelCommand.classList.remove('hidden');
        const site = (state.manifest && state.manifest.site) || {};
        if (state.os === 'macos') {
          el.cmdTitle.textContent = 'macOS 터미널에서 한 줄 명령어 실행';
          el.cmdCode.textContent = site.macosCommand || 'curl -fsSL https://install.753210.xyz/install.sh | bash';
          el.cmdSteps.innerHTML =
            '<li>Spotlight(⌘ + Space)에서 <strong>터미널(Terminal)</strong>을 엽니다.</li>' +
            '<li>위 명령어를 복사해 붙여넣고 Enter를 누르면 로컬 에이전트가 시작됩니다.</li>' +
            '<li>연결이 감지되면 이 페이지가 자동으로 설치 옵션 화면으로 전환됩니다.</li>';
          el.winExeWrap.classList.add('hidden');
        } else {
          el.cmdTitle.textContent = 'Windows PowerShell에서 한 줄 명령어 실행';
          el.cmdCode.textContent = site.windowsCommand || 'irm https://install.753210.xyz/install.ps1 | iex';
          el.cmdSteps.innerHTML =
            '<li>시작 메뉴에서 <strong>PowerShell</strong>을 엽니다. (관리자 권한 불필요)</li>' +
            '<li>위 명령어를 복사해 붙여넣고 Enter를 누르면 로컬 에이전트가 시작됩니다.</li>' +
            '<li>연결이 감지되면 이 페이지가 자동으로 설치 옵션 화면으로 전환됩니다.</li>';
          el.winExeWrap.classList.remove('hidden');
          const selectedWinApps = getSupportedSelectedApps(state.manifest, 'windows', state.selectedApps);
          const singleWinApp = selectedWinApps.length === 1 ? getAppMeta(state.manifest, selectedWinApps[0]) : null;
          const resolvedWinLauncherUrl =
            (singleWinApp && singleWinApp.platforms && singleWinApp.platforms.windows && singleWinApp.platforms.windows.launcherUrl) ||
            (singleWinApp && singleWinApp.id === 'codock' && site.windowsCodockLauncherUrl) ||
            site.windowsBodockLauncherUrl ||
            site.windowsLauncherUrl ||
            'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/BoDock-Install.exe';
          el.winExeBtn.href = safeHttpsUrl(resolvedWinLauncherUrl);
        }
      } else {
        // OPTIONS_READY, INSTALLING, DONE, INSTALL_ERROR
        el.panelGui.classList.remove('hidden');
        const showAsModal = !state.isLauncher && (state.bridgeConnected || state.phase === STATES.INSTALLING || state.phase === STATES.DONE || state.phase === STATES.INSTALL_ERROR);
        if (el.guiModalBackdrop) {
          el.guiModalBackdrop.classList.remove('hidden');
          el.guiModalBackdrop.classList.toggle('is-modal', showAsModal && !modalDismissed);
        }
        if (el.guiModalCloseBtn) {
          el.guiModalCloseBtn.classList.toggle('hidden', !showAsModal || modalDismissed);
        }
        el.guiHeading.textContent = state.isLauncher
          ? '설치 옵션 설정 (Windows Install.exe)'
          : `설치 옵션 설정 (${state.os === 'macos' ? 'macOS' : 'Windows'} 로컬 에이전트 연결됨)`;

        const isWin = state.os === 'windows';
        el.optDesktopWrap.classList.toggle('hidden', !isWin);
        el.optStartWrap.classList.toggle('hidden', !isWin);
        el.optDesktop.checked = state.options.createDesktopShortcut;
        el.optStart.checked = state.options.createStartMenuShortcut;
        el.optLaunch.checked = state.options.launchAfterInstall;

        const supportedCount = getSupportedSelectedApps(state.manifest, state.os, state.selectedApps).length;
        el.installStartBtn.disabled = state.phase === STATES.INSTALLING || supportedCount === 0;
        el.installStartBtn.textContent = state.phase === STATES.INSTALLING ? '설치 진행 중...' : '설치 시작';
        el.installRetryBtn.classList.toggle('hidden', state.phase !== STATES.INSTALL_ERROR);

        el.installBanner.classList.add('hidden');
        el.installBanner.className = 'notice hidden';
        if (state.phase === STATES.DONE) {
          el.installBanner.className = 'notice notice-success';
          el.installBanner.textContent = '설치가 완료되었습니다! 앱이 자동으로 실행됩니다.';
        } else if (state.phase === STATES.INSTALL_ERROR && state.errorMessage) {
          el.installBanner.className = 'notice notice-error';
          el.installBanner.textContent = state.errorMessage;
        }

        if (state.progressLogs.length > 0) {
          el.progressLog.classList.remove('hidden');
          el.progressLog.textContent = state.progressLogs.join('\n');
        } else {
          el.progressLog.classList.add('hidden');
        }
      }

      // Direct download fallback list
      el.fallbackList.innerHTML = '';
      const fallbacks = getFallbackDownloads(state.manifest, state.os, state.selectedApps);
      for (const item of fallbacks) {
        const row = document.createElement('div');
        row.className = 'fallback-item';

        const left = document.createElement('div');
        const strong = document.createElement('strong');
        strong.textContent = item.name;
        const meta = document.createElement('div');
        meta.className = 'fallback-meta';
        meta.textContent = item.fileName;
        left.append(strong, meta);

        const right = document.createElement('div');
        right.className = 'actions-row';
        const dl = document.createElement('a');
        dl.className = 'btn btn-ghost';
        dl.href = safeHttpsUrl(item.downloadUrl);
        dl.rel = 'noopener noreferrer';
        dl.textContent = '직접 다운로드';
        right.appendChild(dl);

        if (item.intelDownloadUrl) {
          const intel = document.createElement('a');
          intel.className = 'btn btn-ghost';
          intel.href = safeHttpsUrl(item.intelDownloadUrl);
          intel.rel = 'noopener noreferrer';
          intel.textContent = 'Intel Mac용';
          right.appendChild(intel);
        }

        if (item.releasePageUrl) {
          const rel = document.createElement('a');
          rel.className = 'btn btn-ghost';
          rel.href = safeHttpsUrl(item.releasePageUrl);
          rel.target = '_blank';
          rel.rel = 'noopener noreferrer';
          rel.textContent = '릴리스 페이지';
          right.appendChild(rel);
        }

        row.append(left, right);
        el.fallbackList.appendChild(row);
      }
    }

    // Bind static controls
    el.osTabs.forEach((btn) => {
      btn.addEventListener('click', () => controller.selectOs(btn.dataset.osTab));
    });

    el.cmdCopyBtn.addEventListener('click', async () => {
      const cmd = el.cmdCode.textContent || '';
      try {
        await navigator.clipboard.writeText(cmd);
        const orig = el.cmdCopyBtn.textContent;
        el.cmdCopyBtn.textContent = '복사됨 ✓';
        setTimeout(() => { el.cmdCopyBtn.textContent = orig; }, 1800);
      } catch (_) {
        el.cmdCopyBtn.textContent = '직접 복사해 주세요';
      }
    });

    el.optDesktop.addEventListener('change', () => controller.setOption('createDesktopShortcut', el.optDesktop.checked));
    el.optStart.addEventListener('change', () => controller.setOption('createStartMenuShortcut', el.optStart.checked));
    el.optLaunch.addEventListener('change', () => controller.setOption('launchAfterInstall', el.optLaunch.checked));
    el.installStartBtn.addEventListener('click', () => controller.startInstall());
    el.installRetryBtn.addEventListener('click', () => controller.retryAfterError());
    if (el.guiModalCloseBtn) {
      el.guiModalCloseBtn.addEventListener('click', () => {
        modalDismissed = true;
        if (el.guiModalBackdrop) el.guiModalBackdrop.classList.remove('is-modal');
        el.guiModalCloseBtn.classList.add('hidden');
      });
    }

    document.addEventListener('visibilitychange', () => controller.handleVisibilityChange());
    if (window.chrome && window.chrome.webview && typeof window.chrome.webview.addEventListener === 'function') {
      window.chrome.webview.addEventListener('message', (event) => {
        controller.handleLauncherMessage(event.data);
      });
    }

    controller.boot();
    return controller;
  }

  if (typeof document !== 'undefined') {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', mountDom);
    } else {
      mountDom();
    }
  }

  return {
    STATES,
    DEFAULT_BRIDGE_URL,
    formatOsLabel,
    formatUnsupportedAppMessage,
    resolveInstallerTitle,
    validateManifest,
    buildInstallPayload,
    getFallbackDownloads,
    createInstallerController,
    mountDom,
  };
});
