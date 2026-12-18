import 'dart:convert';

import 'bodock_local_html_host_stub.dart'
    if (dart.library.io) 'bodock_local_html_host_io.dart' as impl;

/// Byte-size threshold above which non-Web WebViews serve HTML via a temporary
/// local loopback HTTP server instead of `loadStringContent` / `NavigateToString`
/// (which has a 2 MB limit on Windows WebView2).
const int kBodockLargeHtmlThresholdBytes = 1536 * 1024; // 1.5 MiB

/// Returns true when [html] exceeds [thresholdBytes] when UTF-8 encoded.
bool isBodockLargeHtml(
  String html, {
  int thresholdBytes = kBodockLargeHtmlThresholdBytes,
}) {
  if (html.length > thresholdBytes) return true;
  if (html.length * 3 <= thresholdBytes) return false;
  return utf8.encode(html).length > thresholdBytes;
}

/// Handle to a temporarily hosted large HTML document (loopback HTTP server
/// and/or temporary `index.html` file).
abstract class BodockHostedHtmlHandle {
  /// Loopback HTTP URL (`http://127.0.0.1:<port>/index.html`) or `file://...`.
  String get url;

  /// Whether this handle is served via a local loopback HTTP server.
  bool get isLoopbackHttp;

  /// Closes any active HTTP server and deletes any temporary files/directory.
  Future<void> dispose();
}

/// Abstraction for hosting large HTML documents locally on non-Web platforms.
abstract class BodockLocalHtmlHost {
  /// Writes [html] to a temporary `index.html` and starts a loopback HTTP
  /// server on `127.0.0.1:0` serving it as `text/html; charset=utf-8`.
  Future<BodockHostedHtmlHandle> hostViaLoopbackHttp(String html);

  /// Writes [html] to a temporary `index.html` and returns a `file://` URL.
  Future<BodockHostedHtmlHandle> hostViaTempFile(String html);
}

/// Creates the platform default [BodockLocalHtmlHost].
BodockLocalHtmlHost createDefaultBodockLocalHtmlHost() =>
    impl.createPlatformLocalHtmlHost();
