import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart';

import '../models/bodock_native_modules.dart';
import '../standalone/bodock_host_api.dart';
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
  bool usePopup = true,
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
  int maxBytes = 64 * 1024 * 1024,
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
Future<bool> bodockWebDeleteModulePackage(String moduleId) async {
  _stubMemModPackages.remove(moduleId);
  return true;
}

/// Lists all module IDs stored in browser storage.
Future<List<String>> bodockWebListStoredModuleIds() async {
  final ids = _stubMemModPackages.keys.toList()..sort();
  return ids;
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

/// Test-only hook invoked when [bodockWebScrubQueryParams] runs off-web.
void Function(List<String> paramNames)? bodockWebDebugOnScrubQueryParams;

/// Removes [paramNames] from the current browser address bar via
/// `history.replaceState` on Web (invokes [bodockWebDebugOnScrubQueryParams]
/// in non-web tests).
void bodockWebScrubQueryParams(Iterable<String> paramNames) {
  bodockWebDebugOnScrubQueryParams?.call(paramNames.toList(growable: false));
}

/// Test-only hook invoked when [bodockWebRevokeObjectUrl] revokes a `blob:` URL
/// off-web.
void Function(String blobUrl)? bodockWebDebugOnRevokeObjectUrl;

/// Revokes a `blob:` URL via `URL.revokeObjectURL` on Web (and records it via
/// [bodockWebDebugOnRevokeObjectUrl] in non-web tests).
void bodockWebRevokeObjectUrl(String? url) {
  final trimmed = url?.trim() ?? '';
  if (!trimmed.startsWith('blob:')) return;
  bodockWebDebugOnRevokeObjectUrl?.call(trimmed);
}

Widget bodockWebEmbedIframe(
  String url,
  String viewId, {
  bool appendEmbed = true,
  bool sandboxed = false,
}) {
  return const SizedBox.shrink();
}

/// Opens an external URL in a new browser tab on Flutter Web (stub returns false).
bool bodockWebOpenExternalUrl(String url) => false;

/// Embeds raw HTML (e.g. a downloaded web .BDM module stored in
/// localStorage/IndexedDB) inside a sandboxed iframe via `srcdoc`.
Widget bodockWebEmbedHtml(
  String htmlContent,
  String viewId, {
  bool isWidgetMode = true,
  BodockHostMode hostMode = BodockHostMode.bodockHost,
}) {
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
    } catch (e) {
      debugPrint('[BodockWebPlatformStub] CloudSession listener failed: $e');
    }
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
