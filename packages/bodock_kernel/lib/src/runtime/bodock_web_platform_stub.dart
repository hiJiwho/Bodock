import 'package:flutter/widgets.dart';

import '../models/bodock_native_modules.dart';
import 'bodock_picked_file.dart';

export 'bodock_picked_file.dart';

/// Non-web stub for browser redirect, Google OAuth, popups, and embedded views.
void bodockWebNavigate(String url) {}

/// Returns `true` when running inside a mobile browser UA. Always `false` off web.
bool bodockWebIsMobileBrowser() => false;

/// Returns `true` when the current web page was opened with `?popup=1`.
bool bodockWebIsPopupMode() => false;

/// Returns `true` when the current web page was opened with `?chrome=0`
/// (suppresses the 56px shell header in popup windows).
bool bodockWebIsChromeHidden() => false;

/// Returns the `module` query parameter when opened in popup mode, or `null`.
String? bodockWebPopupModuleId() => null;

/// Closes the current browser popup window. No-op off web.
void bodockWebCloseWindow() {}

/// Returns `true` when the browser Fullscreen API is supported. Always `false` off web.
bool bodockWebSupportsFullscreen() => false;

/// Returns `true` when the document is currently in browser fullscreen mode.
bool bodockWebIsFullscreen() => false;

/// Toggles browser fullscreen mode on `document.documentElement`.
/// Returns the resulting fullscreen state (`false` off web or if unsupported).
Future<bool> bodockWebToggleFullscreen() async => false;

/// Resolves the popup URL for [moduleId] on web.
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

/// Synchronously opens an `about:blank` popup window before any `await`,
/// injects a dark loading spinner HTML page, and navigates to the module URL.
/// Returns `false` if blocked or unsupported (off web).
bool bodockWebOpenModulePopup({
  required String moduleId,
  required String title,
  required bool isSystemModule,
  VoidCallback? onClosed,
}) =>
    false;

/// Starts real Web Google OAuth (same-window redirect by default, or popup
/// when [usePopup] is true). Non-web platforms always return null.
Future<Map<String, String>?> bodockWebStartGoogleOAuth(
  String loginUrl, {
  Duration timeout = const Duration(minutes: 3),
  bool usePopup = false,
}) async {
  return null;
}

/// Reads OAuth callback parameters from the current browser URL (query string
/// or hash fragment) when returning from a full-page redirect, persists them in
/// `localStorage`, and strips sensitive tokens from the address bar.
/// Non-web platforms always return null.
Map<String, String>? bodockWebConsumeOAuthCallbackParams() => null;

/// Whether the browser native file picker (`<input type="file">`) is supported.
bool get bodockWebSupportsFilePicker => false;

/// Opens a browser file picker for `.web.BDM`/`.BDM` module packages.
/// Always returns `null` on non-web platforms.
Future<BodockPickedFile?> bodockWebPickFile({
  String accept = '.web.BDM,.web.bdm,.BDM,.bdm',
}) async =>
    null;

final Map<String, String> _stubMemModPackages = <String, String>{};

/// Persists raw module package payload (base64/JSON) in browser storage
/// (IndexedDB with localStorage fallback on Web; in-memory map on non-web/tests).
Future<bool> bodockWebSaveModulePackage(String moduleId, String payload) async {
  _stubMemModPackages[moduleId] = payload;
  return true;
}

/// Loads a previously persisted module package payload from browser storage.
Future<String?> bodockWebLoadModulePackage(String moduleId) async =>
    _stubMemModPackages[moduleId];

/// Removes a persisted module package payload from browser storage.
Future<void> bodockWebDeleteModulePackage(String moduleId) async {
  _stubMemModPackages.remove(moduleId);
}

/// Lists all module IDs stored in browser storage.
Future<List<String>> bodockWebListStoredModuleIds() async {
  final ids = _stubMemModPackages.keys.toList()..sort();
  return ids;
}

Widget bodockWebEmbedIframe(
  String url,
  String viewId, {
  bool appendEmbed = true,
}) {
  return const SizedBox.shrink();
}

/// Opens an external URL in a new browser tab on Flutter Web (stub returns false).
bool bodockWebOpenExternalUrl(String url) => false;

/// Embeds raw HTML (e.g. a downloaded web .BDM module stored in
/// localStorage/IndexedDB) inside a sandboxed iframe via `srcdoc`.
Widget bodockWebEmbedHtml(String htmlContent, String viewId) {
  return const SizedBox.shrink();
}

/// Subscribes to cross-tab storage updates on Flutter Web (no-op on non-web).
void Function() bodockWebListenStorageChanges(
  void Function(String key) onChanged,
) {
  return () {};
}

/// Broadcasts a storage key update to sibling tabs/popups on Flutter Web.
void bodockWebBroadcastStorageKey(String key) {}

final List<void Function(Map<String, dynamic> payload)>
    _stubCloudSessionListeners = <void Function(Map<String, dynamic>)>[];

/// Subscribes to same-origin CloudDock session broadcasts (BroadcastChannel on Web;
/// in-memory bus on non-web for unit/widget tests).
void Function() bodockWebListenCloudSession(
  void Function(Map<String, dynamic> payload) onMessage,
) {
  _stubCloudSessionListeners.add(onMessage);
  return () {
    _stubCloudSessionListeners.remove(onMessage);
  };
}

/// Broadcasts a CloudDock session message (RAM-only, zero-persistence) to sibling tabs/popups.
void bodockWebBroadcastCloudSession(Map<String, dynamic> payload) {
  final snapshot = List<void Function(Map<String, dynamic>)>.from(
    _stubCloudSessionListeners,
  );
  for (final listener in snapshot) {
    try {
      listener(Map<String, dynamic>.from(payload));
    } catch (_) {}
  }
}

/// Clears in-memory CloudDock session listeners (test-only helper).
void bodockWebResetCloudSessionBusForTest() {
  _stubCloudSessionListeners.clear();
}

/// Restores an active cross-subdomain SSO session via `login.bodock.753210.xyz/sso.html`.
/// Always returns `null` off web.
Future<Map<String, String>?> bodockWebRestoreSsoSession({
  Duration timeout = const Duration(milliseconds: 3500),
}) async =>
    null;

/// Triggers global cross-subdomain SSO logout across `*.753210.xyz`.
/// No-op off web.
Future<void> bodockWebTriggerSsoLogout() async {}
