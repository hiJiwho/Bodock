import 'package:flutter/widgets.dart';

/// Non-web stub for browser redirect, Google OAuth, and embedded views.
void bodockWebNavigate(String url) {}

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
