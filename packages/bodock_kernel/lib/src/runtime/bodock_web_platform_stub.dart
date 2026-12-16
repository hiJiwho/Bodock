import 'package:flutter/widgets.dart';

/// Non-web stub for browser redirect, Google OAuth popup, and embedded views.
void bodockWebNavigate(String url) {}

/// Opens a popup window for real Google OAuth on web and awaits the postMessage
/// callback. Non-web platforms always return null.
Future<Map<String, String>?> bodockWebStartGoogleOAuth(
  String loginUrl, {
  Duration timeout = const Duration(minutes: 3),
}) async {
  return null;
}

/// Reads OAuth callback query parameters from the current browser URL (when
/// returning from a full-page redirect) and strips sensitive tokens from the
/// address bar. Non-web platforms always return null.
Map<String, String>? bodockWebConsumeOAuthCallbackParams() => null;

/// Persists raw module package payload (base64/JSON) in browser storage
/// (IndexedDB with localStorage fallback). No-op on non-web platforms.
Future<bool> bodockWebSaveModulePackage(String moduleId, String payload) async =>
    false;

/// Loads a previously persisted module package payload from browser storage.
Future<String?> bodockWebLoadModulePackage(String moduleId) async => null;

/// Removes a persisted module package payload from browser storage.
Future<void> bodockWebDeleteModulePackage(String moduleId) async {}

/// Lists all module IDs stored in browser storage.
Future<List<String>> bodockWebListStoredModuleIds() async => const [];

Widget bodockWebEmbedIframe(String url, String viewId) {
  return const SizedBox.shrink();
}

/// Embeds raw HTML (e.g. a downloaded web .BDM module stored in
/// localStorage/IndexedDB) inside a sandboxed iframe via `srcdoc`.
Widget bodockWebEmbedHtml(String htmlContent, String viewId) {
  return const SizedBox.shrink();
}
