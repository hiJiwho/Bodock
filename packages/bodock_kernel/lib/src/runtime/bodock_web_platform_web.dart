// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart';

import '../models/bodock_module.dart';
import '../models/bodock_native_modules.dart';
import 'bodock_domains.dart';
import '../standalone/bodock_bdm_package_reader.dart';
import 'bodock_picked_file.dart';
import 'bodock_web_widget_bridge_helpers.dart';
import '../services/bodock_url_policy.dart';
import '../standalone/bodock_host_api.dart';

export 'bodock_picked_file.dart';

final Set<String> _registeredViews = <String>{};
final Map<String, html.IFrameElement> _registeredSrcdocIframes =
    <String, html.IFrameElement>{};
const String _kWebModStoragePrefix = 'bodock_web_bdm_pkg_v1:';
const String _kWebModIndexKey = 'bodock_web_bdm_index_v1';
const String _kWebOAuthSessionKey = 'bodock_web_oauth_session_v1';

/// Navigates the current browser tab to [url] (used for real Web Google OAuth redirect).
void bodockWebNavigate(String url) {
  final sanitized = BodockUrlPolicy.sanitizeExternalUrl(url);
  if (sanitized == null) return;
  html.window.location.assign(sanitized);
}

final Map<String, Timer> _popupPollTimers = <String, Timer>{};

/// Returns `true` when running inside a mobile browser user agent.
bool bodockWebIsMobileBrowser() {
  try {
    final ua = html.window.navigator.userAgent.toLowerCase();
    return RegExp(r'android|iphone|ipad|ipod|mobile').hasMatch(ua);
  } catch (_) {
    return false;
  }
}

/// Returns `true` when the current web page was opened with `?popup=1`.
bool bodockWebIsPopupMode() {
  try {
    final uri = Uri.parse(html.window.location.href);
    return uri.queryParameters['popup'] == '1';
  } catch (_) {
    return false;
  }
}

/// Returns `true` when the current web page was opened with `?chrome=0`
/// (suppresses the 56px shell header in popup windows).
bool bodockWebIsChromeHidden() {
  try {
    final uri = Uri.parse(html.window.location.href);
    return uri.queryParameters['chrome'] == '0';
  } catch (_) {
    return false;
  }
}

/// Returns the `module` query parameter when opened in popup mode, or `null`.
String? bodockWebPopupModuleId() {
  try {
    final uri = Uri.parse(html.window.location.href);
    final raw = uri.queryParameters['module']?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  } catch (_) {
    return null;
  }
}

/// Closes the current browser popup window.
void bodockWebCloseWindow() {
  try {
    html.window.close();
  } catch (e) {
    debugPrint('[BodockWebPlatform] window.close failed: $e');
  }
}

/// Returns `true` when the browser Fullscreen API is available.
bool bodockWebSupportsFullscreen() {
  try {
    return html.document.fullscreenEnabled == true;
  } catch (_) {
    return false;
  }
}

/// Returns `true` when the document is currently in browser fullscreen mode.
bool bodockWebIsFullscreen() {
  try {
    return html.document.fullscreenElement != null;
  } catch (_) {
    return false;
  }
}

/// Toggles browser fullscreen mode on `document.documentElement`.
/// Returns the resulting fullscreen state (`false` if unsupported or failed).
Future<bool> bodockWebToggleFullscreen() async {
  try {
    if (html.document.fullscreenElement != null) {
      html.document.exitFullscreen();
      return false;
    }
    if (html.document.fullscreenEnabled != true) {
      return false;
    }
    final root = html.document.documentElement;
    if (root == null) return false;
    root.requestFullscreen();
    return true;
  } catch (_) {
    return false;
  }
}

/// Resolves the popup target URL for [moduleId] on web.
String bodockWebModulePopupUrl(
  String moduleId, {
  bool isSystemModule = false,
}) {
  final trimmed = moduleId.trim();
  if (trimmed.isEmpty) return '';
  if (bodockIsNativeIntegratedModule(trimmed)) {
    return '?module=${Uri.encodeComponent(trimmed)}&popup=1&chrome=0';
  }
  if (bodockIsSystemApiOnlyModule(trimmed) || isSystemModule) {
    return '';
  }
  return '?module=${Uri.encodeComponent(trimmed)}&popup=1&chrome=0';
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

/// Synchronously opens an `about:blank` popup window before any `await`,
/// injects a dark loading spinner HTML page, and navigates via
/// `popup.location.replace(url)`. Returns `false` if blocked by the browser.
bool bodockWebOpenModulePopup({
  required String moduleId,
  required String title,
  required bool isSystemModule,
  VoidCallback? onClosed,
}) {
  final safeId = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  final width = 1280;
  final height = 860;
  int left = 80;
  int top = 60;
  try {
    final screenW = html.window.screen?.width ?? 1440;
    final screenH = html.window.screen?.height ?? 900;
    left = ((screenW - width) ~/ 2).clamp(0, screenW);
    top = ((screenH - height) ~/ 2).clamp(0, screenH);
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to compute popup bounds: $e');
  }

  html.WindowBase? popup;
  try {
    popup = html.window.open(
      'about:blank',
      'bodock_mod_$safeId',
      'popup=yes,width=$width,height=$height,left=$left,top=$top,resizable=yes,scrollbars=yes',
    );
  } catch (_) {
    popup = null;
  }
  if (popup == null) {
    return false;
  }

  final activePopup = popup;
  final safeTitle = _escapeHtml(title.isNotEmpty ? title : moduleId);
  try {
    if (activePopup is html.Window) {
      final doc = activePopup.document;
      if (doc is html.HtmlDocument) {
        doc.title = 'Bodock · $title';
        final styleEl = html.StyleElement()
          ..text =
              'html,body{margin:0;height:100%;background:#0b1020;color:#f8fafc;'
              'font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;'
              'display:flex;align-items:center;justify-content:center;flex-direction:column;gap:14px}'
              '.spinner{width:36px;height:36px;border:3px solid rgba(34,211,238,.25);'
              'border-top-color:#22d3ee;border-radius:50%;animation:s .8s linear infinite}'
              '@keyframes s{to{transform:rotate(360deg)}}'
              'p{font-size:14px;color:#94a3b8;margin:0}';
        doc.head?.append(styleEl);
        final body = doc.body;
        if (body != null) {
          body.children.clear();
          body.append(html.DivElement()..classes.add('spinner'));
          body.append(
            html.ParagraphElement()..text = 'Bodock · $safeTitle 여는 중…',
          );
        }
      }
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to render popup splash: $e');
  }

  final targetUrl = bodockWebModulePopupUrl(
    moduleId,
    isSystemModule: isSystemModule,
  );
  try {
    final loc = activePopup.location;
    if (loc is html.Location) {
      loc.replace(targetUrl);
    } else {
      loc.href = targetUrl;
    }
  } catch (_) {
    try {
      activePopup.location.href = targetUrl;
    } catch (e) {
      debugPrint('[BodockWebPlatform] popup navigation fallback failed: $e');
    }
  }

  _popupPollTimers.remove(safeId)?.cancel();
  _popupPollTimers[safeId] = Timer.periodic(
    const Duration(milliseconds: 500),
    (timer) {
      var closed = false;
      try {
        closed = activePopup.closed == true;
      } catch (_) {
        closed = true;
      }
      if (closed) {
        timer.cancel();
        _popupPollTimers.remove(safeId);
        onClosed?.call();
      }
    },
  );
  return true;
}

/// Starts real Web Google OAuth at [loginUrl].
///
/// Always opens Google OAuth in a popup (`usePopup: true` by default) so
/// in-progress signup or classroom state is never lost to a full-page redirect.
Future<Map<String, String>?> bodockWebStartGoogleOAuth(
  String loginUrl, {
  Duration timeout = const Duration(minutes: 3),
  bool usePopup = true,
}) async {
  // R35 (BDK-R35-10): Always open Google OAuth in a popup so in-progress
  // signup/classroom state is never lost to a full-page redirect.
  final parsedLogin = Uri.tryParse(loginUrl.trim());
  if (parsedLogin == null ||
      !BodockDomains.isTrustedLoginOrigin(parsedLogin.origin)) {
    return const {'error': '허용되지 않은 로그인 URL입니다.'};
  }
  html.WindowBase? popup;
  try {
    popup = html.window.open(
      parsedLogin.toString(),
      'bodock_google_oauth',
      'width=520,height=700,menubar=no,toolbar=no,location=yes,status=no',
    );
  } catch (_) {
    popup = null;
  }
  if (popup == null) {
    return const {
      'error': '팝업이 차단되었습니다. 브라우저에서 팝업 허용 후 다시 눌러 주세요.',
    };
  }

  final activePopup = popup;
  final completer = Completer<Map<String, String>?>();
  late final StreamSubscription<html.MessageEvent> sub;
  Timer? pollTimer;

  void finish(Map<String, String>? value) {
    if (!completer.isCompleted) {
      completer.complete(value);
    }
    sub.cancel();
    pollTimer?.cancel();
  }

  sub = html.window.onMessage.listen((html.MessageEvent event) {
    if (!BodockDomains.isTrustedLoginOrigin(event.origin)) return;
    if (event.source != activePopup) return;
    final data = event.data;
    if (data is Map) {
      final type = data['type']?.toString() ?? '';
      if (type == 'bodock-oauth-result') {
        final result = <String, String>{};
        data.forEach((k, v) {
          if (k != null && v != null) {
            result[k.toString()] = v.toString();
          }
        });
        try {
          activePopup.close();
        } catch (e) {
          debugPrint('[BodockWebPlatform] OAuth popup close failed: $e');
        }
        finish(result);
      }
    }
  });

  pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
    try {
      if (activePopup.closed == true) {
        finish(const {'error': 'Google 로그인 창이 닫혔습니다. 다시 시도해 주세요.'});
      }
    } catch (e) {
      debugPrint('[BodockWebPlatform] OAuth popup poll error: $e');
    }
  });

  try {
    return await completer.future.timeout(
      timeout,
      onTimeout: () {
        finish(const {'error': 'Google 로그인 응답 시간이 초과되었습니다.'});
        return const {'error': 'Google 로그인 응답 시간이 초과되었습니다.'};
      },
    );
  } finally {
    sub.cancel();
    pollTimer.cancel();
  }
}

Map<String, String> _parseFragmentParams(String fragment) {
  if (fragment.isEmpty) return const <String, String>{};
  var raw = fragment;
  final qIdx = raw.indexOf('?');
  if (qIdx >= 0) {
    raw = raw.substring(qIdx + 1);
  } else if (raw.startsWith('/')) {
    raw = raw.substring(1);
  }
  if (!raw.contains('=')) return const <String, String>{};
  try {
    return Uri.splitQueryString(raw);
  } catch (_) {
    return const <String, String>{};
  }
}

/// Reads OAuth callback parameters from the current browser URL (query string
/// or hash fragment) when returning from a full-page redirect, persists them in
/// `localStorage`, and strips sensitive tokens from the address bar via
/// `history.replaceState`.
Map<String, String>? bodockWebConsumeOAuthCallbackParams() {
  try {
    final uri = Uri.parse(html.window.location.href);
    final queryParams = uri.queryParameters;
    final hashParams = _parseFragmentParams(uri.fragment);
    final merged = <String, String>{
      ...queryParams,
      ...hashParams,
    };

    final token = (merged['token'] ??
            merged['accessToken'] ??
            merged['access_token'] ??
            '')
        .trim();
    final idToken =
        (merged['idToken'] ?? merged['id_token'] ?? '').trim();
    final email = (merged['email'] ?? '').trim();
    final auth = (merged['auth'] ?? '').trim().toLowerCase();

    if (token.isEmpty && email.isEmpty && auth != 'success') {
      return null;
    }

    final result = <String, String>{
      'auth': auth.isNotEmpty ? auth : 'success',
      'token': token,
      'accessToken': token,
      'access_token': token,
      if (idToken.isNotEmpty) 'idToken': idToken,
      'email': email,
      'name': (merged['name'] ?? merged['teacherName'] ?? '').trim(),
      'teacherId': (merged['teacherId'] ?? '').trim(),
      'schoolId': (merged['schoolId'] ?? '').trim(),
      'schoolName': (merged['schoolName'] ?? '').trim(),
      'schoolCode': (merged['schoolCode'] ?? '').trim(),
      'grade': (merged['grade'] ?? '').trim(),
      'classNum': (merged['classNum'] ?? merged['classNo'] ?? '').trim(),
      'cafeteriaNum': (merged['cafeteriaNum'] ?? '').trim(),
      'roomId': (merged['roomId'] ?? '').trim(),
      'role': (merged['role'] ?? 'teacher').trim(),
    };

    try {
      html.window.localStorage[_kWebOAuthSessionKey] = jsonEncode({
        ...result,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (e) {
      debugPrint('[BodockWebPlatform] failed to persist OAuth session: $e');
    }

    const oauthKeys = <String>{
      'token',
      'accessToken',
      'access_token',
      'idToken',
      'id_token',
      'email',
      'name',
      'teacherName',
      'teacherId',
      'schoolId',
      'schoolName',
      'schoolCode',
      'grade',
      'classNum',
      'classNo',
      'cafeteriaNum',
      'roomId',
      'role',
      'isHomeroom',
      'auth',
    };

    final cleanedQuery = Map<String, String>.from(queryParams)
      ..removeWhere((k, _) => oauthKeys.contains(k));

    String? cleanedFragment = uri.fragment.isEmpty ? null : uri.fragment;
    if (hashParams.isNotEmpty) {
      final remainingHash = Map<String, String>.from(hashParams)
        ..removeWhere((k, _) => oauthKeys.contains(k));
      if (remainingHash.isEmpty) {
        final qIdx = uri.fragment.indexOf('?');
        cleanedFragment = qIdx > 0 ? uri.fragment.substring(0, qIdx) : null;
      } else {
        final encoded = Uri(queryParameters: remainingHash).query;
        final qIdx = uri.fragment.indexOf('?');
        cleanedFragment = qIdx > 0
            ? '${uri.fragment.substring(0, qIdx)}?$encoded'
            : encoded;
      }
    }

    final nextUri = Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      queryParameters: cleanedQuery.isEmpty ? null : cleanedQuery,
      fragment: (cleanedFragment == null || cleanedFragment.isEmpty)
          ? null
          : cleanedFragment,
    );
    html.window.history.replaceState(null, '', nextUri.toString());
    return result;
  } catch (_) {
    return null;
  }
}

final Map<String, String> _memModPackages = <String, String>{};
const int _kMaxSingleModLocalStorageBytes = 48 * 1024;
const int _kMaxTotalModLocalStorageBytes = 1200 * 1024;
const String _kWebModMemMarker = '{"memOnly":true}';
const String _kIdbDbName = 'bodock_bdm_cache_v1';
const String _kIdbStoreName = 'packages';

Future<JSObject?>? _idbFuture;

Future<JSAny?> _idbRequestToFuture(JSObject req) {
  final completer = Completer<JSAny?>();
  req['onsuccess'] = ((JSAny? _) {
    if (!completer.isCompleted) {
      completer.complete(req['result']);
    }
  }).toJS;
  req['onerror'] = ((JSAny? _) {
    if (!completer.isCompleted) {
      completer.completeError(req['error'] ?? 'IndexedDB request failed');
    }
  }).toJS;
  return completer.future;
}

Future<JSObject?> _openBdmCacheDb() {
  return _idbFuture ??= () async {
    try {
      final factory = globalContext['indexedDB'];
      if (factory == null || !factory.isA<JSObject>()) return null;
      final req = (factory as JSObject).callMethod<JSObject>(
        'open'.toJS,
        _kIdbDbName.toJS,
        1.toJS,
      );
      req['onupgradeneeded'] = ((JSAny? event) {
        try {
          JSObject target = req;
          if (event != null && event.isA<JSObject>()) {
            final t = (event as JSObject)['target'];
            if (t != null && t.isA<JSObject>()) {
              target = t as JSObject;
            }
          }
          final dbAny = target['result'];
          if (dbAny == null || !dbAny.isA<JSObject>()) return;
          final db = dbAny as JSObject;
          final names = db['objectStoreNames'];
          final hasStore = names != null &&
              names.isA<JSObject>() &&
              (names as JSObject)
                  .callMethod<JSBoolean>('contains'.toJS, _kIdbStoreName.toJS)
                  .toDart;
          if (!hasStore) {
            db.callMethod<JSAny?>(
              'createObjectStore'.toJS,
              _kIdbStoreName.toJS,
            );
          }
        } catch (e) {
          debugPrint('[BodockWebPlatform] IDB upgrade failed: $e');
        }
      }).toJS;
      final db = await _idbRequestToFuture(req);
      return (db != null && db.isA<JSObject>()) ? db as JSObject : null;
    } catch (_) {
      return null;
    }
  }();
}

/// Waits for an IndexedDB readwrite transaction to durably commit (`oncomplete`).
/// Returns `false` if the request fails or the transaction aborts/errors after
/// request success.
Future<bool> _idbWaitForTransaction(JSObject txn, JSObject req) {
  final completer = Completer<bool>();
  void finish(bool ok) {
    if (!completer.isCompleted) {
      completer.complete(ok);
    }
  }
  txn['oncomplete'] = ((JSAny? _) {
    finish(true);
  }).toJS;
  txn['onabort'] = ((JSAny? _) {
    finish(false);
  }).toJS;
  txn['onerror'] = ((JSAny? _) {
    finish(false);
  }).toJS;
  req['onerror'] = ((JSAny? _) {
    finish(false);
  }).toJS;
  return completer.future;
}

Future<bool> _idbPut(String key, String value) async {
  try {
    final db = await _openBdmCacheDb();
    if (db == null) return false;
    final txn = db.callMethod<JSObject>(
      'transaction'.toJS,
      _kIdbStoreName.toJS,
      'readwrite'.toJS,
    );
    final store = txn.callMethod<JSObject>(
      'objectStore'.toJS,
      _kIdbStoreName.toJS,
    );
    final req = store.callMethod<JSObject>('put'.toJS, value.toJS, key.toJS);
    return await _idbWaitForTransaction(txn, req);
  } catch (_) {
    return false;
  }
}

Future<String?> _idbGet(String key) async {
  try {
    final db = await _openBdmCacheDb();
    if (db == null) return null;
    final txn = db.callMethod<JSObject>(
      'transaction'.toJS,
      _kIdbStoreName.toJS,
      'readonly'.toJS,
    );
    final store = txn.callMethod<JSObject>(
      'objectStore'.toJS,
      _kIdbStoreName.toJS,
    );
    final req = store.callMethod<JSObject>('get'.toJS, key.toJS);
    final res = await _idbRequestToFuture(req);
    if (res != null && res.isA<JSString>()) {
      return (res as JSString).toDart;
    }
    return null;
  } catch (_) {
    return null;
  }
}

Future<bool> _idbDelete(String key) async {
  try {
    final db = await _openBdmCacheDb();
    if (db == null) return false;
    final txn = db.callMethod<JSObject>(
      'transaction'.toJS,
      _kIdbStoreName.toJS,
      'readwrite'.toJS,
    );
    final store = txn.callMethod<JSObject>(
      'objectStore'.toJS,
      _kIdbStoreName.toJS,
    );
    final req = store.callMethod<JSObject>('delete'.toJS, key.toJS);
    return await _idbWaitForTransaction(txn, req);
  } catch (e) {
    debugPrint('[BodockWebPlatform] IDB delete failed for $key: $e');
    return false;
  }
}

Future<List<String>> _idbListKeys() async {
  try {
    final db = await _openBdmCacheDb();
    if (db == null) return const [];
    final txn = db.callMethod<JSObject>(
      'transaction'.toJS,
      _kIdbStoreName.toJS,
      'readonly'.toJS,
    );
    final store = txn.callMethod<JSObject>(
      'objectStore'.toJS,
      _kIdbStoreName.toJS,
    );
    final req = store.callMethod<JSObject>('getAllKeys'.toJS);
    final res = await _idbRequestToFuture(req);
    if (res != null && res.isA<JSArray>()) {
      final arr = (res as JSArray).toDart;
      return arr
          .where((e) => e != null && e.isA<JSString>())
          .map((e) => (e! as JSString).toDart)
          .toList();
    }
    return const [];
  } catch (_) {
    return const [];
  }
}

int _estimateModLocalStorageBytes() {
  var total = 0;
  try {
    for (final key in html.window.localStorage.keys) {
      if (key.startsWith(_kWebModStoragePrefix)) {
        total += (html.window.localStorage[key] ?? '').length;
      }
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to estimate localStorage size: $e');
  }
  return total;
}

/// Persists module package payload in L1 memory cache + L2 IndexedDB
/// (`bodock_bdm_cache_v1`), with quota-safe `localStorage` fallback so large
/// `.BDM` binaries persist across reloads without exhausting `localStorage`.
Future<bool> bodockWebSaveModulePackage(String moduleId, String payload) async {
  final savedIdb = await _idbPut(moduleId, payload);
  var persistedDurably = savedIdb;
  var savedToLocalStorageFallback = false;
  final existingKey = '$_kWebModStoragePrefix$moduleId';
  try {
    final existingSize = (html.window.localStorage[existingKey] ?? '').length;
    final projectedTotal =
        _estimateModLocalStorageBytes() - existingSize + payload.length;
    if (!savedIdb &&
        payload.length <= _kMaxSingleModLocalStorageBytes &&
        projectedTotal <= _kMaxTotalModLocalStorageBytes) {
      html.window.localStorage[existingKey] = payload;
      persistedDurably = true;
      savedToLocalStorageFallback = true;
    } else if (savedIdb) {
      html.window.localStorage[existingKey] = _kWebModMemMarker;
    }
    if (persistedDurably) {
      final existing = (html.window.localStorage[_kWebModIndexKey] ?? '')
          .split(',')
          .where((e) => e.isNotEmpty)
          .toSet();
      existing.add(moduleId);
      html.window.localStorage[_kWebModIndexKey] = existing.join(',');
    }
  } catch (e) {
    debugPrint(
      '[BodockWebPlatform] localStorage persistence failed for $moduleId (idb=$savedIdb): $e',
    );
    if (savedIdb) {
      // Ensure no stale localStorage fallback payload shadows the newly committed IDB copy.
      try {
        html.window.localStorage.remove(existingKey);
      } catch (rmErr) {
        debugPrint('[BodockWebPlatform] failed to clear stale localStorage fallback for $moduleId: $rmErr');
      }
    }
  }
  if (savedToLocalStorageFallback) {
    // Best-effort clear any older IndexedDB copy so stale IDB data cannot linger.
    await _idbDelete(moduleId);
  }
  if (persistedDurably) {
    _memModPackages[moduleId] = payload;
  }
  return persistedDurably;
}

/// Loads a previously persisted module package payload from memory, `localStorage`
/// fallback (when authoritative after an IDB write failure), or IndexedDB.
Future<String?> bodockWebLoadModulePackage(String moduleId) async {
  final mem = _memModPackages[moduleId];
  if (mem != null && mem.isNotEmpty) {
    return mem;
  }
  try {
    final ls = html.window.localStorage['$_kWebModStoragePrefix$moduleId'];
    // When IDB succeeded, localStorage holds _kWebModMemMarker (or is absent).
    // A non-marker payload in localStorage means localStorage fallback succeeded
    // after an IDB write failure and is strictly newer than any stale IDB entry.
    if (ls != null && ls.isNotEmpty && ls != _kWebModMemMarker) {
      _memModPackages[moduleId] = ls;
      return ls;
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to load localStorage module package $moduleId: $e');
  }
  final idbVal = await _idbGet(moduleId);
  if (idbVal != null && idbVal.isNotEmpty) {
    _memModPackages[moduleId] = idbVal;
    return idbVal;
  }
  return null;
}

/// Removes a persisted module package payload from memory, IndexedDB, and `localStorage`.
/// Returns `true` only when durable removal succeeded without storage errors.
Future<bool> bodockWebDeleteModulePackage(String moduleId) async {
  _memModPackages.remove(moduleId);
  final deletedIdb = await _idbDelete(moduleId);
  var deletedLs = false;
  try {
    html.window.localStorage.remove('$_kWebModStoragePrefix$moduleId');
    final existing = (html.window.localStorage[_kWebModIndexKey] ?? '')
        .split(',')
        .where((e) => e.isNotEmpty && e != moduleId)
        .toSet();
    html.window.localStorage[_kWebModIndexKey] = existing.join(',');
    deletedLs = true;
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to update module index: $e');
  }
  return deletedIdb && deletedLs;
}

/// Lists all module IDs stored in memory, IndexedDB, or `localStorage`.
Future<List<String>> bodockWebListStoredModuleIds() async {
  final ids = <String>{..._memModPackages.keys};
  ids.addAll(await _idbListKeys());
  try {
    for (final key in html.window.localStorage.keys) {
      if (key.startsWith(_kWebModStoragePrefix)) {
        ids.add(key.substring(_kWebModStoragePrefix.length));
      }
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to list stored module ids: $e');
  }
  return ids.toList()..sort();
}

/// Strict iframe sandbox policy for `.web.BDM` content (intentionally omits
/// `allow-same-origin` so untrusted module scripts cannot access host storage).
const String kBodockWebBdmSandboxPolicy =
    'allow-scripts allow-forms allow-modals allow-popups allow-downloads';

/// Pure URI helper that strips [paramNames] from [uri]'s query parameters.
Uri bodockScrubQueryParamsFromUri(Uri uri, Iterable<String> paramNames) {
  final targets = paramNames.map((p) => p.toLowerCase()).toSet();
  if (targets.isEmpty || uri.queryParametersAll.isEmpty) return uri;
  final filtered = <String, List<String>>{};
  var changed = false;
  uri.queryParametersAll.forEach((key, values) {
    if (targets.contains(key.toLowerCase())) {
      changed = true;
    } else {
      filtered[key] = values;
    }
  });
  if (!changed) return uri;
  if (filtered.isEmpty) {
    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      fragment: uri.fragment.isEmpty ? null : uri.fragment,
    );
  }
  return uri.replace(queryParameters: filtered);
}

/// No-op test hook on Flutter Web.
void Function(List<String> paramNames)? bodockWebDebugOnScrubQueryParams;

/// Removes [paramNames] from the current browser URL via `history.replaceState`.
void bodockWebScrubQueryParams(Iterable<String> paramNames) {
  try {
    final currentUri = Uri.parse(html.window.location.href);
    final nextUri = bodockScrubQueryParamsFromUri(currentUri, paramNames);
    if (nextUri.toString() != currentUri.toString()) {
      html.window.history.replaceState(null, '', nextUri.toString());
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to scrub URL query params: $e');
  }
}

/// No-op test hook on Flutter Web.
void Function(String blobUrl)? bodockWebDebugOnRevokeObjectUrl;

/// Revokes a `blob:` URL via `URL.revokeObjectURL` on Flutter Web.
void bodockWebRevokeObjectUrl(String? url) {
  final trimmed = url?.trim() ?? '';
  if (!trimmed.startsWith('blob:')) return;
  try {
    html.Url.revokeObjectUrl(trimmed);
  } catch (e) {
    debugPrint('[BodockWebPlatform] revokeObjectUrl failed: $e');
  }
}

/// Embeds a live module directly inside the Flutter Web Launcher3 window via HtmlElementView.
Widget bodockWebEmbedIframe(
  String url,
  String viewId, {
  bool appendEmbed = true,
  bool sandboxed = false,
}) {
  final embedUrl = appendEmbed ? appendBodockEmbedParam(url) : url;
  return _BodockWebIframeHost(
    viewId: viewId,
    embedUrl: embedUrl,
    sandboxed: sandboxed,
  );
}

class _BodockWebIframeHost extends StatefulWidget {
  const _BodockWebIframeHost({
    required this.viewId,
    required this.embedUrl,
    required this.sandboxed,
  });

  final String viewId;
  final String embedUrl;
  final bool sandboxed;

  @override
  State<_BodockWebIframeHost> createState() => _BodockWebIframeHostState();
}

class _BodockWebIframeHostState extends State<_BodockWebIframeHost> {
  late String _safeViewId;

  @override
  void initState() {
    super.initState();
    _safeViewId = _registerView(widget.viewId, widget.embedUrl, widget.sandboxed);
  }

  @override
  void didUpdateWidget(covariant _BodockWebIframeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.embedUrl != widget.embedUrl ||
        oldWidget.viewId != widget.viewId ||
        oldWidget.sandboxed != widget.sandboxed) {
      if (oldWidget.embedUrl != widget.embedUrl) {
        bodockWebRevokeObjectUrl(oldWidget.embedUrl);
      }
      _safeViewId = _registerView(widget.viewId, widget.embedUrl, widget.sandboxed);
    }
  }

  @override
  void dispose() {
    bodockWebRevokeObjectUrl(widget.embedUrl);
    super.dispose();
  }

  String _registerView(String viewId, String embedUrl, bool sandboxed) {
    final safeViewId =
        'bodock-mod-frame-$viewId-${sandboxed ? "sb-" : ""}${embedUrl.hashCode}';
    if (!_registeredViews.contains(safeViewId)) {
      _registeredViews.add(safeViewId);
      ui_web.platformViewRegistry.registerViewFactory(safeViewId, (int _) {
        final iframe = html.IFrameElement()
          ..src = embedUrl
          ..style.border = 'none'
          ..style.width = '100%'
          ..style.height = '100%'
          ..style.backgroundColor = '#0A0D14'
          ..allowFullscreen = true
          ..allow = sandboxed
              ? 'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen'
              : 'accelerometer; autoplay; clipboard-read; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen; microphone; camera';
        if (sandboxed) {
          iframe.setAttribute('sandbox', kBodockWebBdmSandboxPolicy);
        }
        return iframe;
      });
    }
    return safeViewId;
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _safeViewId);
  }
}

/// Opens an external allowed URL in a new browser tab on Flutter Web.
bool bodockWebOpenExternalUrl(String url) {
  try {
    final sanitized = BodockUrlPolicy.sanitizeExternalUrl(url);
    if (sanitized == null) {
      return false;
    }
    html.window.open(sanitized, '_blank', 'noopener,noreferrer');
    return true;
  } catch (_) {
    return false;
  }
}

/// Subscribes to cross-tab/popup `localStorage` changes (`window.onStorage`).
void Function() bodockWebListenStorageChanges(
  void Function(String key) onChanged,
) {
  try {
    final sub = html.window.onStorage.listen((event) {
      final key = event.key;
      if (key != null && key.isNotEmpty) {
        onChanged(key);
      }
    });
    return () {
      sub.cancel();
    };
  } catch (_) {
    return () {};
  }
}

/// Triggers a cross-tab storage notification for [key] on Flutter Web.
void bodockWebBroadcastStorageKey(String key) {
  try {
    html.window.localStorage['bodock_sync_ping_$key'] =
        DateTime.now().microsecondsSinceEpoch.toString();
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to emit sync ping for $key: $e');
  }
}

const String _bodockCloudSessionChannelName = 'bodock-cloud-session';

Map<String, dynamic>? _decodeCloudSessionMessage(dynamic raw) {
  try {
    if (raw is String && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } else if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] failed to decode CloudSession message: $e');
  }
  return null;
}

/// Subscribes to same-origin CloudDock session broadcasts via BroadcastChannel
/// (with same-origin window.postMessage fallback).
void Function() bodockWebListenCloudSession(
  void Function(Map<String, dynamic> payload) onMessage,
) {
  html.BroadcastChannel? channel;
  StreamSubscription<html.MessageEvent>? channelSub;
  StreamSubscription<html.MessageEvent>? windowSub;

  try {
    channel = html.BroadcastChannel(_bodockCloudSessionChannelName);
    channelSub = channel.onMessage.listen((event) {
      final parsed = _decodeCloudSessionMessage(event.data);
      if (parsed != null) {
        onMessage(parsed);
      }
    });
  } catch (e) {
    debugPrint('[BodockWebPlatform] BroadcastChannel listen failed: $e');
  }

  try {
    final expectedOrigin = html.window.location.origin;
    windowSub = html.window.onMessage.listen((event) {
      if (event.origin != expectedOrigin) return;
      final parsed = _decodeCloudSessionMessage(event.data);
      if (parsed != null && parsed['channel'] == _bodockCloudSessionChannelName) {
        onMessage(parsed);
      }
    });
  } catch (e) {
    debugPrint('[BodockWebPlatform] window message listen failed: $e');
  }

  return () {
    try {
      channelSub?.cancel();
    } catch (e) {
      debugPrint('[BodockWebPlatform] channelSub cancel failed: $e');
    }
    try {
      channel?.close();
    } catch (e) {
      debugPrint('[BodockWebPlatform] channel close failed: $e');
    }
    try {
      windowSub?.cancel();
    } catch (e) {
      debugPrint('[BodockWebPlatform] windowSub cancel failed: $e');
    }
  };
}

/// Broadcasts a RAM-only CloudDock session payload to sibling tabs/popups
/// without writing tokens to localStorage (preserves zero-persistence on `class` role).
void bodockWebBroadcastCloudSession(Map<String, dynamic> payload) {
  final envelope = <String, dynamic>{
    ...payload,
    'channel': _bodockCloudSessionChannelName,
  };
  final encoded = jsonEncode(envelope);
  try {
    final channel = html.BroadcastChannel(_bodockCloudSessionChannelName);
    channel.postMessage(encoded);
    channel.close();
  } catch (e) {
    debugPrint('[BodockWebPlatform] BroadcastChannel post failed: $e');
  }
  try {
    final opener = html.window.opener;
    final origin = html.window.location.origin;
    if (opener != null && origin.isNotEmpty) {
      opener.postMessage(encoded, origin);
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] opener postMessage failed: $e');
  }
}

/// No-op on Flutter Web (test-only helper on stub).
void bodockWebResetCloudSessionBusForTest() {}

/// Embeds raw HTML (e.g. a downloaded web .BDM module stored in browser storage)
/// inside an iframe via `srcdoc`, injecting the Bodock widget prelude and
/// validating host `postMessage` bridge traffic.
Widget bodockWebEmbedHtml(
  String htmlContent,
  String viewId, {
  bool isWidgetMode = true,
  BodockHostMode hostMode = BodockHostMode.bodockHost,
}) {
  final enrichedHtml = htmlContent.contains('data-bodock-bridge-prelude=')
      ? htmlContent
      : bodockInjectWebWidgetHtmlPrelude(
          html: htmlContent,
          moduleId: viewId,
          isWidgetMode: isWidgetMode,
          hostMode: hostMode,
        );
  return _BodockWebSrcdocHost(
    viewId: viewId,
    enrichedHtml: enrichedHtml,
  );
}

class _BodockWebSrcdocHost extends StatefulWidget {
  const _BodockWebSrcdocHost({
    required this.viewId,
    required this.enrichedHtml,
  });

  final String viewId;
  final String enrichedHtml;

  @override
  State<_BodockWebSrcdocHost> createState() => _BodockWebSrcdocHostState();
}

class _BodockWebSrcdocHostState extends State<_BodockWebSrcdocHost> {
  late String _safeViewId;
  html.IFrameElement? _iframe;
  StreamSubscription<html.MessageEvent>? _msgSub;

  String _registerSrcdocView() {
    final safeViewId =
        'bodock-mod-html-${widget.viewId}-${widget.enrichedHtml.hashCode}';
    if (!_registeredViews.contains(safeViewId)) {
      _registeredViews.add(safeViewId);
      final htmlForView = widget.enrichedHtml;
      ui_web.platformViewRegistry.registerViewFactory(safeViewId, (int _) {
        final iframe = html.IFrameElement()
          ..srcdoc = htmlForView
          ..setAttribute('sandbox', kBodockWebBdmSandboxPolicy)
          ..style.border = 'none'
          ..style.width = '100%'
          ..style.height = '100%'
          ..allow = 'clipboard-write';
        _iframe = iframe;
        _registeredSrcdocIframes[_safeViewId] = iframe;
        return iframe;
      });
    }
    return safeViewId;
  }

  @override
  void initState() {
    super.initState();
    _safeViewId = _registerSrcdocView();
    _msgSub = html.window.onMessage.listen((event) {
      final targetWindow =
          (_iframe ?? _registeredSrcdocIframes[_safeViewId])?.contentWindow;
      if (targetWindow == null || event.source != targetWindow) {
        return;
      }
      final validated = bodockValidateHostBridgeMessage(event.data);
      if (validated == null) return;
      if (validated['type'] == 'bodock-ipc') {
        final method = (validated['method'] ?? '').toString();
        final params = validated['params'];
        if ((method == 'os.openUrl' || method == 'os.openDeepLink') &&
            params is Map) {
          final url = (params['url'] ?? '').toString();
          final fallback = (params['fallbackUrl'] ?? '').toString();
          final resolved = BodockUrlPolicy.resolveDeepLinkUrl(
            url,
            fallbackUrl: fallback.isEmpty ? null : fallback,
          );
          if (resolved != null) {
            bodockWebOpenExternalUrl(resolved);
          }
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant _BodockWebSrcdocHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewId == widget.viewId &&
        oldWidget.enrichedHtml == widget.enrichedHtml) {
      return;
    }
    // Rebuild the HtmlElementView when the module HTML changes so an updated
    // .web.BDM package renders its new content instead of the stale iframe.
    final previousViewId = _safeViewId;
    _registeredSrcdocIframes.remove(previousViewId);
    _iframe = null;
    _safeViewId = _registerSrcdocView();
  }

  @override
  void dispose() {
    _msgSub?.cancel();
    _registeredSrcdocIframes.remove(_safeViewId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _safeViewId);
  }
}

/// Whether the browser native file picker (`<input type="file">`) is supported.
bool get bodockWebSupportsFilePicker => true;

/// Opens a browser `<input type="file">` picker restricted to [accept]
/// (defaults to `.web.BDM,.web.bdm,.BDM,.bdm`) and returns the selected file's name & bytes,
/// or `null` if cancelled.
Future<BodockPickedFile?> bodockWebPickFile({
  String accept = '.web.BDM,.web.bdm,.BDM,.bdm',
  int maxBytes = 64 * 1024 * 1024,
}) {
  final completer = Completer<BodockPickedFile?>();
  final input = html.FileUploadInputElement()
    ..accept = accept
    ..multiple = false
    ..style.display = 'none';

  StreamSubscription<html.Event>? changeSub;
  StreamSubscription<html.Event>? cancelSub;
  StreamSubscription<html.Event>? focusSub;
  Timer? focusCancelTimer;

  void finish(BodockPickedFile? result) {
    focusCancelTimer?.cancel();
    changeSub?.cancel();
    cancelSub?.cancel();
    focusSub?.cancel();
    input.remove();
    if (!completer.isCompleted) {
      completer.complete(result);
    }
  }

  void fail(Object error) {
    focusCancelTimer?.cancel();
    changeSub?.cancel();
    cancelSub?.cancel();
    focusSub?.cancel();
    input.remove();
    if (!completer.isCompleted) {
      completer.completeError(error);
    }
  }

  changeSub = input.onChange.listen((_) {
    focusCancelTimer?.cancel();
    final files = input.files;
    if (files == null || files.isEmpty) {
      finish(null);
      return;
    }
    final file = files.first;
    if (file.size > maxBytes) {
      fail(
        BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.tooLarge,
          message:
              '웹에서 선택한 BDM 파일 크기 상한($maxBytes바이트)을 초과했습니다 (${file.size}바이트).',
        ),
      );
      return;
    }
    final reader = html.FileReader();
    reader.onLoadEnd.first.then((_) {
      final result = reader.result;
      Uint8List? bytes;
      if (result is Uint8List) {
        bytes = result;
      } else if (result is ByteBuffer) {
        bytes = Uint8List.view(result);
      } else if (result is List<int>) {
        bytes = Uint8List.fromList(result);
      }
      if (bytes == null) {
        finish(null);
        return;
      }
      finish(BodockPickedFile(name: file.name, bytes: bytes));
    }, onError: (_) {
      finish(null);
    });
    reader.readAsArrayBuffer(file);
  });

  cancelSub = html.EventStreamProvider<html.Event>('cancel')
      .forTarget(input)
      .listen((_) => finish(null));

  focusSub = html.window.onFocus.listen((_) {
    focusCancelTimer?.cancel();
    focusCancelTimer = Timer(const Duration(milliseconds: 600), () {
      if (!completer.isCompleted && (input.files == null || input.files!.isEmpty)) {
        finish(null);
      }
    });
  });

  html.document.body?.append(input);
  input.click();
  return completer.future;
}

/// Restores an active cross-subdomain SSO session via `window.BodockSso`.
Future<Map<String, String>?> bodockWebRestoreSsoSession({
  Duration timeout = const Duration(milliseconds: 3500),
}) async {
  try {
    final sso = globalContext.getProperty<JSAny?>('BodockSso'.toJS);
    if (sso == null || !sso.isA<JSObject>()) return null;
    final ssoObj = sso as JSObject;
    final promise = ssoObj.callMethod<JSAny?>(
      'restoreSession'.toJS,
      timeout.inMilliseconds.toJS,
    );
    if (promise == null || !promise.isA<JSPromise>()) return null;
    final result = await (promise as JSPromise<JSAny?>).toDart;
    if (result == null || !result.isA<JSObject>()) return null;
    final resultObj = result as JSObject;
    final map = <String, String>{};
    for (final key in const <String>[
      'email',
      'name',
      'photo',
      'accessToken',
      'idToken',
    ]) {
      final v = resultObj.getProperty<JSAny?>(key.toJS);
      final str = v?.dartify()?.toString() ?? '';
      if (str.isNotEmpty) {
        map[key] = str;
      }
    }
    return map.isEmpty ? null : map;
  } catch (_) {
    return null;
  }
}

/// Triggers global cross-subdomain SSO logout across `*.753210.xyz`.
Future<void> bodockWebTriggerSsoLogout() async {
  try {
    final sso = globalContext.getProperty<JSAny?>('BodockSso'.toJS);
    if (sso == null || !sso.isA<JSObject>()) return;
    final promise = (sso as JSObject).callMethod<JSAny?>('triggerLogout'.toJS);
    if (promise != null && promise.isA<JSPromise>()) {
      await (promise as JSPromise<JSAny?>).toDart;
    }
  } catch (e) {
    debugPrint('[BodockWebPlatform] SSO triggerLogout failed: $e');
  }
}
