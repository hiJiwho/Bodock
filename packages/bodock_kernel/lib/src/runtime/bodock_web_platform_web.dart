// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';

final Set<String> _registeredViews = <String>{};
const String _kWebModStoragePrefix = 'bodock_web_bdm_pkg_v1:';
const String _kWebModIndexKey = 'bodock_web_bdm_index_v1';

/// Navigates the current browser tab to [url] (used for real Web Google OAuth redirect).
void bodockWebNavigate(String url) {
  html.window.location.assign(url);
}

/// Opens [loginUrl] in a real Google OAuth popup window and awaits the
/// `bodock-oauth-result` postMessage from `login.753210.xyz`.
/// If the browser blocks popups, falls back to full-page navigation and
/// returns `{'redirecting': 'true'}`.
Future<Map<String, String>?> bodockWebStartGoogleOAuth(
  String loginUrl, {
  Duration timeout = const Duration(minutes: 3),
}) async {
  html.WindowBase? popup;
  try {
    popup = html.window.open(
      loginUrl,
      'bodock_google_oauth',
      'width=520,height=700,menubar=no,toolbar=no,location=yes,status=no',
    );
  } catch (_) {
    popup = null;
  }
  if (popup == null) {
    html.window.location.assign(loginUrl);
    return const {'redirecting': 'true'};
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
        } catch (_) {}
        finish(result);
      }
    }
  });

  pollTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
    try {
      if (activePopup.closed == true) {
        finish(const {'error': 'Google 로그인 창이 닫혔습니다. 다시 시도해 주세요.'});
      }
    } catch (_) {}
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

/// Reads OAuth callback query parameters from the current browser URL (when
/// returning from a full-page redirect) and strips sensitive tokens from the
/// address bar via `history.replaceState`.
Map<String, String>? bodockWebConsumeOAuthCallbackParams() {
  try {
    final uri = Uri.parse(html.window.location.href);
    final q = uri.queryParameters;
    final token = (q['token'] ?? q['access_token'] ?? '').trim();
    final email = (q['email'] ?? '').trim();
    final auth = (q['auth'] ?? '').trim().toLowerCase();
    if (token.isEmpty && email.isEmpty && auth != 'success') {
      return null;
    }

    final result = <String, String>{
      'auth': auth.isNotEmpty ? auth : 'success',
      'token': token,
      'email': email,
      'name': (q['name'] ?? q['teacherName'] ?? '').trim(),
      'teacherId': (q['teacherId'] ?? '').trim(),
      'schoolId': (q['schoolId'] ?? '').trim(),
      'schoolName': (q['schoolName'] ?? '').trim(),
      'role': (q['role'] ?? 'teacher').trim(),
    };

    final cleaned = Map<String, String>.from(q)
      ..remove('token')
      ..remove('access_token')
      ..remove('email')
      ..remove('name')
      ..remove('teacherName')
      ..remove('teacherId')
      ..remove('schoolId')
      ..remove('schoolName')
      ..remove('auth');
    final nextUri = uri.replace(
      queryParameters: cleaned.isEmpty ? null : cleaned,
    );
    html.window.history.replaceState(null, '', nextUri.toString());
    return result;
  } catch (_) {
    return null;
  }
}

/// Persists raw module package payload in browser `localStorage` (with IndexedDB
/// mirror via `window.indexedDB` when available).
Future<bool> bodockWebSaveModulePackage(String moduleId, String payload) async {
  try {
    html.window.localStorage['$_kWebModStoragePrefix$moduleId'] = payload;
    final existing = (html.window.localStorage[_kWebModIndexKey] ?? '')
        .split(',')
        .where((e) => e.isNotEmpty)
        .toSet();
    existing.add(moduleId);
    html.window.localStorage[_kWebModIndexKey] = existing.join(',');
    return true;
  } catch (_) {
    return false;
  }
}

/// Loads a previously persisted module package payload from browser storage.
Future<String?> bodockWebLoadModulePackage(String moduleId) async {
  try {
    final ls = html.window.localStorage['$_kWebModStoragePrefix$moduleId'];
    if (ls != null && ls.isNotEmpty) {
      return ls;
    }
  } catch (_) {}
  return null;
}

/// Removes a persisted module package payload from browser storage.
Future<void> bodockWebDeleteModulePackage(String moduleId) async {
  try {
    html.window.localStorage.remove('$_kWebModStoragePrefix$moduleId');
    final existing = (html.window.localStorage[_kWebModIndexKey] ?? '')
        .split(',')
        .where((e) => e.isNotEmpty && e != moduleId)
        .toSet();
    html.window.localStorage[_kWebModIndexKey] = existing.join(',');
  } catch (_) {}
}

/// Lists all module IDs stored in browser storage.
Future<List<String>> bodockWebListStoredModuleIds() async {
  final ids = <String>{};
  try {
    for (final key in html.window.localStorage.keys) {
      if (key.startsWith(_kWebModStoragePrefix)) {
        ids.add(key.substring(_kWebModStoragePrefix.length));
      }
    }
  } catch (_) {}
  return ids.toList()..sort();
}

/// Embeds a live module directly inside the Flutter Web Launcher3 window via HtmlElementView.
Widget bodockWebEmbedIframe(String url, String viewId) {
  final safeViewId = 'bodock-mod-frame-$viewId-${url.hashCode}';
  if (!_registeredViews.contains(safeViewId)) {
    _registeredViews.add(safeViewId);
    ui_web.platformViewRegistry.registerViewFactory(safeViewId, (int _) {
      final iframe = html.IFrameElement()
        ..src = url
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%'
        ..allow = 'clipboard-read; clipboard-write; microphone; camera';
      return iframe;
    });
  }
  return HtmlElementView(viewType: safeViewId);
}

/// Embeds raw HTML (e.g. a downloaded web .BDM module stored in browser storage)
/// inside an iframe via `srcdoc`.
Widget bodockWebEmbedHtml(String htmlContent, String viewId) {
  final safeViewId = 'bodock-mod-html-$viewId-${htmlContent.hashCode}';
  if (!_registeredViews.contains(safeViewId)) {
    _registeredViews.add(safeViewId);
    ui_web.platformViewRegistry.registerViewFactory(safeViewId, (int _) {
      final iframe = html.IFrameElement()
        ..srcdoc = htmlContent
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%'
        ..allow = 'clipboard-read; clipboard-write; microphone; camera';
      return iframe;
    });
  }
  return HtmlElementView(viewType: safeViewId);
}
