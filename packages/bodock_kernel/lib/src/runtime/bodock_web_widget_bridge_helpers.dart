import 'dart:convert';

import '../services/bodock_url_policy.dart';
import '../standalone/bodock_host_api.dart';

/// Allowed `postMessage` payload types accepted by web widget hosts.
const Set<String> kBodockAllowedHostBridgeMessageTypes = <String>{
  'bodock:widget-resize',
  'codock-preview-log',
  'bodock-ipc',
};

/// Maximum permitted serialized character length for a host bridge message.
const int kBodockMaxHostBridgeMessageChars = 2000;

/// Injects Bo-dock widget globals (`__BODOCK_WIDGET_MODE__`,
/// `__BODOCK_MODULE_ID__`, `__BODOCK_WIDGET_ID__`, `__BODOCK_WIDGET_SPAN_X__`,
/// `__BODOCK_WIDGET_SPAN_Y__`), safe storage fallback, and a Codock Track CB
/// compatible `window.BodockSDK` bridge prelude into [html] for `srcdoc` / web
/// widget execution.
String bodockInjectWebWidgetHtmlPrelude({
  required String html,
  required String moduleId,
  String widgetId = 'default',
  int spanX = 2,
  int spanY = 2,
  bool isWidgetMode = true,
  BodockHostMode hostMode = BodockHostMode.bodockHost,
  Map<String, bool>? capabilities,
}) {
  // Idempotency guard: do not inject duplicate prelude <script> tags.
  if (html.contains('data-bodock-bridge-prelude=')) {
    return html;
  }
  final safeModuleId = jsonEncode(moduleId.trim().isEmpty ? 'web-widget' : moduleId.trim());
  final safeWidgetId = jsonEncode(widgetId.trim().isEmpty ? 'default' : widgetId.trim());
  final safeSpanX = spanX < 1 ? 1 : spanX;
  final safeSpanY = spanY < 1 ? 1 : spanY;
  final safeHostMode = jsonEncode(hostMode.id);
  final effectiveCaps = capabilities ?? hostMode.defaultCapabilities;
  final safeCapabilitiesJson = jsonEncode(effectiveCaps);

  final prelude = '''<script data-bodock-bridge-prelude="1">
(function(){
  window.__BODOCK_WIDGET_MODE__ = ${isWidgetMode ? 'true' : 'false'};
  window.__BODOCK_MODULE_ID__ = $safeModuleId;
  window.__BODOCK_WIDGET_ID__ = $safeWidgetId;
  window.__BODOCK_WIDGET_SPAN_X__ = $safeSpanX;
  window.__BODOCK_WIDGET_SPAN_Y__ = $safeSpanY;
  window.__BODOCK_HOST_MODE__ = $safeHostMode;
  window.__BODOCK_CAPABILITIES__ = $safeCapabilitiesJson;

  // Idempotency guard: do not clobber an active native bridge or double-register listeners.
  if (window.__bodockDesktopWidgetBridgeReady || window.__bodockBridgePreludeInstalled) return;
  window.__bodockBridgePreludeInstalled = true;

  var memStore = {};
  var safeStorage = (function(){
    try {
      var probe = '__bodock_probe__';
      window.localStorage.setItem(probe, '1');
      window.localStorage.removeItem(probe);
      return window.localStorage;
    } catch (_) {
      return {
        getItem: function(k){ return Object.prototype.hasOwnProperty.call(memStore, k) ? memStore[k] : null; },
        setItem: function(k, v){ memStore[k] = String(v); },
        removeItem: function(k){ delete memStore[k]; },
        clear: function(){ memStore = {}; }
      };
    }
  })();
  window.__bodockSafeStorage = safeStorage;

  var ALLOWED_SCHEMES = { 'https:': 1, 'http:': 1, 'mailto:': 1, 'bodock:': 1, 'boardest:': 1 };
  function isAllowedUrl(raw){
    try {
      var s = String(raw || '').trim();
      if (!s) return false;
      var u = new URL(s, window.location && window.location.href && window.location.href !== 'about:srcdoc' ? window.location.href : 'https://bodock.invalid/');
      return !!ALLOWED_SCHEMES[String(u.protocol || '').toLowerCase()];
    } catch (_) {
      return /^(https?|mailto|bodock|boardest):/i.test(String(raw || '').trim());
    }
  }

  function postToHost(method, params){
    try {
      if (window.parent && window.parent !== window) {
        window.parent.postMessage({
          type: 'bodock-ipc',
          moduleId: window.__BODOCK_MODULE_ID__,
          widgetId: window.__BODOCK_WIDGET_ID__,
          method: method,
          params: params || {}
        }, '*');
      }
    } catch (err) {
      console.debug('[bodock-bridge] postToHost failed:', err);
    }
  }

  var resizeListeners = [];
  var currentSize = { spanX: $safeSpanX, spanY: $safeSpanY, width: window.innerWidth || 0, height: window.innerHeight || 0 };
  window.addEventListener('message', function(ev){
    if (window.parent && ev.source && ev.source !== window.parent) return;
    var d = ev && ev.data;
    if (!d || typeof d !== 'object') return;
    if (d.type === 'bodock:widget-resize') {
      currentSize = {
        spanX: Number(d.spanX || currentSize.spanX || 2),
        spanY: Number(d.spanY || currentSize.spanY || 2),
        width: Number(d.width || window.innerWidth || 0),
        height: Number(d.height || window.innerHeight || 0)
      };
      for (var i = 0; i < resizeListeners.length; i++) {
        try { resizeListeners[i](currentSize); } catch (err) { console.debug('[bodock-bridge] resize listener error:', err); }
      }
    }
  });

  var prefix = 'bodock_kv_' + String(window.__BODOCK_MODULE_ID__) + '_';
  var sdk = (window.BodockSDK && typeof window.BodockSDK === 'object') ? window.BodockSDK : {};
  sdk.hostMode = $safeHostMode;
  sdk.capabilities = Object.assign({}, $safeCapabilitiesJson, sdk.capabilities || {});
  sdk.can = function(feature){
    var f = String(feature || '').trim();
    if (!f) return false;
    var caps = sdk.capabilities || {};
    if (Object.prototype.hasOwnProperty.call(caps, f)) return !!caps[f];
    var lower = f.toLowerCase();
    if (Object.prototype.hasOwnProperty.call(caps, lower)) return !!caps[lower];
    var dot = lower.indexOf('.');
    if (dot > 0) {
      var ns = lower.substring(0, dot);
      if (Object.prototype.hasOwnProperty.call(caps, ns)) return !!caps[ns];
    }
    return sdk.hostMode === 'full';
  };
  function hostUnavailable(feature){
    return Promise.resolve({
      ok: false,
      code: 'E_HOST_API_UNAVAILABLE',
      error: 'E_HOST_API_UNAVAILABLE',
      feature: feature,
      hostMode: sdk.hostMode,
      message: '이 기능은 Standalone 앱에서 사용할 수 없습니다.'
    });
  }
  if (typeof sdk.toast !== 'function') {
    var toastFn = function(msg, opts){ postToHost('toast', { message: String(msg || ''), options: opts || {} }); return Promise.resolve(true); };
    toastFn.show = toastFn;
    sdk.toast = toastFn;
  } else if (typeof sdk.toast.show !== 'function') {
    sdk.toast.show = sdk.toast;
  }
  sdk.kv = Object.assign({
    get: function(k){ try { var v = safeStorage.getItem(prefix + k); return Promise.resolve(v == null ? null : JSON.parse(v)); } catch (_) { return Promise.resolve(null); } },
    set: function(k, v){ try { safeStorage.setItem(prefix + k, JSON.stringify(v)); } catch (err) { console.debug('[bodock-bridge] kv.set failed:', err); } return Promise.resolve(true); },
    remove: function(k){ try { safeStorage.removeItem(prefix + k); } catch (err) { console.debug('[bodock-bridge] kv.remove failed:', err); } return Promise.resolve(true); }
  }, sdk.kv || {});
  sdk.storage = Object.assign({
    get: function(k){ return sdk.kv.get(k); },
    set: function(k, v){ return sdk.kv.set(k, v); },
    remove: function(k){ return sdk.kv.remove(k); },
    clear: function(){
      try {
        if (typeof safeStorage.length === 'number' && typeof safeStorage.key === 'function') {
          var toRemove = [];
          for (var i = 0; i < safeStorage.length; i++) {
            var key = safeStorage.key(i);
            if (key && key.indexOf(prefix) === 0) toRemove.push(key);
          }
          for (var j = 0; j < toRemove.length; j++) safeStorage.removeItem(toRemove[j]);
        } else {
          var memKeys = Object.keys(memStore);
          for (var m = 0; m < memKeys.length; m++) {
            if (memKeys[m].indexOf(prefix) === 0) delete memStore[memKeys[m]];
          }
        }
      } catch (err) {
        console.debug('[bodock-bridge] storage.clear failed:', err);
      }
      return Promise.resolve(true);
    }
  }, sdk.storage || {});
  sdk.theme = Object.assign({
    get: function(){ return Promise.resolve({ mode: 'dark' }); }
  }, sdk.theme || {});
  sdk.ui = Object.assign({
    close: function(){ postToHost('ui.close', {}); return Promise.resolve(true); }
  }, sdk.ui || {});
  sdk.school = Object.assign({
    getProfile: function(){ if (!sdk.can('school')) return hostUnavailable('school.getProfile'); postToHost('school.getProfile', {}); return Promise.resolve({}); }
  }, sdk.school || {});
  sdk.neis = Object.assign({
    getMeal: function(p){ if (!sdk.can('neis')) return hostUnavailable('neis.getMeal'); postToHost('neis.getMeal', p || {}); return Promise.resolve({}); },
    getMonthMeals: function(p){ if (!sdk.can('neis')) return hostUnavailable('neis.getMonthMeals'); postToHost('neis.getMonthMeals', p || {}); return Promise.resolve({}); },
    getSchedule: function(p){ if (!sdk.can('neis')) return hostUnavailable('neis.getSchedule'); postToHost('neis.getSchedule', p || {}); return Promise.resolve({}); }
  }, sdk.neis || {});
  sdk.timetable = Object.assign({
    getToday: function(p){ if (!sdk.can('timetable')) return hostUnavailable('timetable.getToday'); postToHost('timetable.getToday', p || {}); return Promise.resolve({}); },
    getWeek: function(p){ if (!sdk.can('timetable')) return hostUnavailable('timetable.getWeek'); postToHost('timetable.getWeek', p || {}); return Promise.resolve({}); }
  }, sdk.timetable || {});
  sdk.widget = Object.assign({
    id: window.__BODOCK_WIDGET_ID__,
    isWidgetMode: !!window.__BODOCK_WIDGET_MODE__,
    getSize: function(){ return Object.assign({}, currentSize); },
    onResize: function(cb){ if (typeof cb === 'function') resizeListeners.push(cb); return function(){ var idx = resizeListeners.indexOf(cb); if (idx >= 0) resizeListeners.splice(idx, 1); }; },
    openApp: function(params){ postToHost('widget.openApp', params || {}); return Promise.resolve(true); },
    requestRefresh: function(){ postToHost('widget.requestRefresh', {}); return Promise.resolve(true); }
  }, sdk.widget || {});
  sdk.os = Object.assign({
    openUrl: function(url){
      if (!isAllowedUrl(url)) return Promise.resolve(false);
      postToHost('os.openUrl', { url: String(url).trim() });
      return Promise.resolve(true);
    },
    openDeepLink: function(url, fallbackUrl){
      var target = isAllowedUrl(url) ? String(url).trim() : (isAllowedUrl(fallbackUrl) ? String(fallbackUrl).trim() : '');
      if (!target) return Promise.resolve(false);
      postToHost('os.openDeepLink', { url: target, fallbackUrl: isAllowedUrl(fallbackUrl) ? String(fallbackUrl).trim() : '' });
      return Promise.resolve(true);
    }
  }, sdk.os || {});
  window.BodockSDK = sdk;
})();
</script>''';

  final headMatch = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (headMatch != null) {
    return '${html.substring(0, headMatch.end)}\n$prelude\n${html.substring(headMatch.end)}';
  }
  final htmlMatch = RegExp(r'<html\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (htmlMatch != null) {
    return '${html.substring(0, htmlMatch.end)}\n<head>$prelude</head>\n${html.substring(htmlMatch.end)}';
  }
  return '$prelude\n$html';
}

/// Validates and sanitizes an incoming `postMessage` payload received from a
/// web widget iframe on the host side.
///
/// Enforces:
/// 1. Payload must be a Map with a whitelisted `type` in
///    [kBodockAllowedHostBridgeMessageTypes].
/// 2. Serialized payload size must not exceed [kBodockMaxHostBridgeMessageChars].
/// 3. Any `os.openUrl` / `os.openDeepLink` IPC call must pass [BodockUrlPolicy].
Map<String, dynamic>? bodockValidateHostBridgeMessage(Object? rawData) {
  if (rawData is! Map) return null;
  final map = <String, dynamic>{};
  rawData.forEach((key, value) {
    if (key != null) {
      map[key.toString()] = value;
    }
  });

  final type = (map['type'] ?? '').toString().trim();
  if (!kBodockAllowedHostBridgeMessageTypes.contains(type)) {
    return null;
  }

  try {
    final encoded = jsonEncode(map);
    if (encoded.length > kBodockMaxHostBridgeMessageChars) {
      return null;
    }
  } catch (_) {
    return null;
  }

  if (type == 'bodock-ipc') {
    final method = (map['method'] ?? '').toString().trim();
    if (method == 'os.openUrl' || method == 'os.openDeepLink') {
      final params = map['params'];
      if (params is! Map) return null;
      final url = (params['url'] ?? '').toString().trim();
      final fallback = (params['fallbackUrl'] ?? '').toString().trim();
      final resolved = BodockUrlPolicy.resolveDeepLinkUrl(
        url,
        fallbackUrl: fallback.isEmpty ? null : fallback,
      );
      if (resolved == null) return null;
    }
  }

  return map;
}
