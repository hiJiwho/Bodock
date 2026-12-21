(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.BodockInstallerParser = factory();
  }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  const ALLOWED_OS = new Set(['windows', 'macos', 'android']);
  const DEFAULT_BASE_DOMAIN = 'install.753210.xyz';
  const LAUNCHER_UA_RE = /(?:^|[\s;/()])bodock-inst(?:$|[\s;/(),])/i;

  function normalizeOs(raw) {
    if (typeof raw !== 'string') return null;
    const v = raw.trim().toLowerCase();
    if (v === 'win' || v === 'win32' || v === 'windows') return 'windows';
    if (v === 'mac' || v === 'darwin' || v === 'osx' || v === 'macos') return 'macos';
    if (v === 'android' || v === 'apk') return 'android';
    return ALLOWED_OS.has(v) ? v : null;
  }

  function detectOsFromUserAgent(ua) {
    if (typeof ua !== 'string' || !ua.trim()) return null;
    const s = ua.toLowerCase();
    if (s.includes('android')) return 'android';
    if (s.includes('iphone') || s.includes('ipad') || s.includes('ipod')) return null;
    if (s.includes('windows') || s.includes('win32') || s.includes('win64') || s.includes('wow64')) {
      return 'windows';
    }
    if (s.includes('macintosh') || s.includes('mac os x') || s.includes('darwin')) {
      return 'macos';
    }
    return null;
  }

  function isWebViewLauncherUa(ua) {
    if (typeof ua !== 'string') return false;
    return LAUNCHER_UA_RE.test(ua);
  }

  function buildAllowedAppsSet(appsCatalog) {
    const set = new Set();
    if (Array.isArray(appsCatalog)) {
      for (const item of appsCatalog) {
        if (typeof item === 'string' && item.trim()) {
          set.add(item.trim().toLowerCase());
        } else if (item && typeof item.id === 'string' && item.id.trim()) {
          set.add(item.id.trim().toLowerCase());
        }
      }
    }
    return set;
  }

  /**
   * Parse hostname labels preceding the base domain (default: install.753210.xyz).
   * Examples:
   *   windows.bodock.install.753210.xyz -> { os: 'windows', app: 'bodock' }
   *   macos.codock.install.753210.xyz   -> { os: 'macos',   app: 'codock' }
   *   android.bodock.install.753210.xyz -> { os: 'android', app: 'bodock' }
   *   bodock.install.753210.xyz         -> { os: null,      app: 'bodock' }
   *   install.753210.xyz                -> { os: null,      app: null }
   *   foo.bar.install.753210.xyz        -> { os: null,      app: null } (unknown labels ignored)
   */
  function parseHostname(hostname, appsCatalog, baseDomain) {
    const base = (baseDomain || DEFAULT_BASE_DOMAIN).toLowerCase().replace(/^\.+|\.+$/g, '');
    const allowedApps = buildAllowedAppsSet(appsCatalog);
    const result = {
      os: null,
      app: null,
      matchedBaseDomain: false,
      unknownLabels: [],
    };

    if (typeof hostname !== 'string' || !hostname.trim()) {
      return result;
    }

    const host = hostname.trim().toLowerCase().replace(/\.+$/, '');
    if (host === base) {
      result.matchedBaseDomain = true;
      return result;
    }

    const suffix = '.' + base;
    if (!host.endsWith(suffix)) {
      return result;
    }

    result.matchedBaseDomain = true;
    const prefix = host.slice(0, -suffix.length);
    if (!prefix) {
      return result;
    }

    const labels = prefix.split('.').filter(Boolean);
    // Scan right-to-left (closest to base domain first: <os>.<app>.install.753210.xyz)
    for (let i = labels.length - 1; i >= 0; i -= 1) {
      const label = labels[i];
      if (!result.app && allowedApps.has(label)) {
        result.app = label;
      } else if (!result.os && ALLOWED_OS.has(label)) {
        result.os = label;
      } else {
        result.unknownLabels.push(label);
      }
    }

    return result;
  }

  function parseQuery(search, appsCatalog) {
    const allowedApps = buildAllowedAppsSet(appsCatalog);
    const params = new URLSearchParams(typeof search === 'string' ? search : '');
    const os = normalizeOs(params.get('os'));

    const rawApp = params.get('app') || params.get('apps') || '';
    const apps = [];
    const unknownApps = [];
    if (rawApp.trim()) {
      for (const token of rawApp.split(',')) {
        const clean = token.trim().toLowerCase();
        if (!clean) continue;
        if (allowedApps.has(clean)) {
          if (!apps.includes(clean)) apps.push(clean);
        } else {
          unknownApps.push(clean);
        }
      }
    }

    return { os, apps, unknownApps };
  }

  function getAppById(appsCatalog, id) {
    if (!Array.isArray(appsCatalog) || !id) return null;
    const key = String(id).toLowerCase();
    return appsCatalog.find((a) => a && String(a.id).toLowerCase() === key) || null;
  }

  function isAppSupportedOnOs(appMeta, os) {
    if (!appMeta || !os) return false;
    if (Array.isArray(appMeta.supportedOs)) {
      return appMeta.supportedOs.map((x) => String(x).toLowerCase()).includes(os);
    }
    return Boolean(appMeta.platforms && appMeta.platforms[os]);
  }

  /**
   * Resolve complete initial context from hostname, query string, User-Agent, and apps catalog.
   * Precedence:
   *   OS:   subdomain > query (?os=) > User-Agent > null
   *   Apps: subdomain > query (?app=) > defaultApps (filtered by valid catalog ids)
   */
  function resolveInstallContext(input) {
    const opts = input || {};
    const appsCatalog = Array.isArray(opts.apps) ? opts.apps : [];
    const defaultApps = Array.isArray(opts.defaultApps) ? opts.defaultApps : ['bodock'];
    const baseDomain = opts.baseDomain || DEFAULT_BASE_DOMAIN;
    const ua = typeof opts.userAgent === 'string' ? opts.userAgent : '';

    const hostParsed = parseHostname(opts.hostname || '', appsCatalog, baseDomain);
    const queryParsed = parseQuery(opts.search || '', appsCatalog);
    const uaOs = detectOsFromUserAgent(ua);
    const isLauncher = isWebViewLauncherUa(ua);

    let os = null;
    let osSource = 'none';
    if (hostParsed.os) {
      os = hostParsed.os;
      osSource = 'subdomain';
    } else if (queryParsed.os) {
      os = queryParsed.os;
      osSource = 'query';
    } else if (isLauncher) {
      os = 'windows';
      osSource = 'launcher';
    } else if (uaOs) {
      os = uaOs;
      osSource = 'user-agent';
    }

    let selectedApps = [];
    let appSource = 'default';
    if (hostParsed.app) {
      selectedApps = [hostParsed.app];
      appSource = 'subdomain';
    } else if (queryParsed.apps.length > 0) {
      selectedApps = queryParsed.apps.slice();
      appSource = 'query';
    } else {
      const allowed = buildAllowedAppsSet(appsCatalog);
      selectedApps = defaultApps
        .map((id) => String(id).toLowerCase())
        .filter((id) => allowed.has(id));
      appSource = 'default';
    }

    // Check unsupported combinations (e.g., codock on android)
    const unsupportedApps = [];
    const supportedSelectedApps = [];
    if (os) {
      for (const appId of selectedApps) {
        const meta = getAppById(appsCatalog, appId);
        if (meta && isAppSupportedOnOs(meta, os)) {
          supportedSelectedApps.push(appId);
        } else {
          unsupportedApps.push(appId);
        }
      }
    } else {
      supportedSelectedApps.push(...selectedApps);
    }

    let mode = 'selector';
    if (os && selectedApps.length > 0 && supportedSelectedApps.length === 0) {
      mode = 'unsupported';
    } else if (isLauncher && os === 'windows') {
      mode = 'launcher';
    } else if (os === 'android' && supportedSelectedApps.includes('bodock')) {
      mode = 'apk-download';
    } else if (os === 'windows' || os === 'macos') {
      mode = 'command';
    }

    return {
      os,
      osSource,
      selectedApps,
      supportedSelectedApps,
      unsupportedApps,
      appSource,
      isLauncher,
      mode,
      hostParsed,
      queryParsed,
    };
  }

  return {
    ALLOWED_OS,
    DEFAULT_BASE_DOMAIN,
    normalizeOs,
    detectOsFromUserAgent,
    isWebViewLauncherUa,
    parseHostname,
    parseQuery,
    isAppSupportedOnOs,
    resolveInstallContext,
  };
});
