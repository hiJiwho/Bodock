import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import 'bodock_local_html_host.dart';

class _IoHostedHtmlHandle implements BodockHostedHtmlHandle {
  _IoHostedHtmlHandle({
    required this.url,
    required this.isLoopbackHttp,
    Directory? tempDir,
    HttpServer? server,
  })  : _tempDir = tempDir,
        _server = server;

  @override
  final String url;

  @override
  final bool isLoopbackHttp;

  final Directory? _tempDir;
  final HttpServer? _server;
  bool _disposed = false;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final server = _server;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (e) {
        debugPrint('[BodockLocalHtmlHost] Failed to close loopback server: $e');
      }
    }
    final tempDir = _tempDir;
    if (tempDir != null) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (e) {
        debugPrint('[BodockLocalHtmlHost] Failed to delete tempDir: $e');
      }
    }
  }
}

class _IoBodockLocalHtmlHost implements BodockLocalHtmlHost {
  const _IoBodockLocalHtmlHost();

  static void _applySecurityHeaders(HttpHeaders headers) {
    headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    headers.set('x-content-type-options', 'nosniff');
    headers.set('x-frame-options', 'SAMEORIGIN');
    headers.set('cross-origin-resource-policy', 'same-origin');
    headers.set('referrer-policy', 'no-referrer');
  }

  static bool _isAllowedLoopbackHost(String? rawHost, {required int port}) {
    if (rawHost == null || rawHost.trim().isEmpty) return false;
    final lower = rawHost.trim().toLowerCase();
    return lower == '127.0.0.1:$port' ||
        lower == 'localhost:$port' ||
        lower == '[::1]:$port';
  }

  static bool _isAllowedLoopbackOrigin(String? rawOrigin, {required int port}) {
    if (rawOrigin == null || rawOrigin.trim().isEmpty) return true;
    final trimmed = rawOrigin.trim();
    if (trimmed.toLowerCase() == 'null') return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    final effectivePort = uri.hasPort ? uri.port : -1;
    return uri.scheme.toLowerCase() == 'http' &&
        effectivePort == port &&
        (host == '127.0.0.1' || host == 'localhost' || host == '::1');
  }

  @override
  Future<BodockHostedHtmlHandle> hostViaLoopbackHttp(String html) async {
    final bytes = utf8.encode(html);
    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final boundPort = server.port;
      server.listen((HttpRequest request) async {
        try {
          _applySecurityHeaders(request.response.headers);
          final hostHeader = request.headers.value(HttpHeaders.hostHeader);
          final originHeader = request.headers.value('origin');
          if (!_isAllowedLoopbackHost(hostHeader, port: boundPort) ||
              !_isAllowedLoopbackOrigin(originHeader, port: boundPort)) {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            return;
          }
          final method = request.method.toUpperCase();
          if (method != 'GET' && method != 'HEAD') {
            request.response.statusCode = HttpStatus.methodNotAllowed;
            request.response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
            await request.response.close();
            return;
          }
          final path = request.uri.path;
          if (path == '/' || path == '/index.html') {
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentType = ContentType.html;
            request.response.headers.contentLength = bytes.length;
            if (method == 'HEAD') {
              await request.response.close();
              return;
            }
            request.response.add(bytes);
            await request.response.close();
          } else {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
          }
        } catch (e) {
          debugPrint('[BodockLocalHtmlHost] Request handler error: $e');
          try {
            await request.response.close();
          } catch (closeErr) {
            debugPrint(
              '[BodockLocalHtmlHost] Failed to close error response: $closeErr',
            );
          }
        }
      });
      final url = 'http://127.0.0.1:${server.port}/index.html';
      return _IoHostedHtmlHandle(
        url: url,
        isLoopbackHttp: true,
        server: server,
      );
    } catch (_) {
      if (server != null) {
        try {
          await server.close(force: true);
        } catch (closeErr) {
          debugPrint(
            '[BodockLocalHtmlHost] Failed to close server after bind error: $closeErr',
          );
        }
      }
      rethrow;
    }
  }

  @override
  Future<BodockHostedHtmlHandle> hostViaTempFile(String html) async {
    final tempDir =
        await Directory.systemTemp.createTemp('bodock_webview_file_');
    final htmlFile =
        File('${tempDir.path}${Platform.pathSeparator}index.html');
    try {
      await htmlFile.writeAsBytes(utf8.encode(html), flush: true);
      return _IoHostedHtmlHandle(
        url: htmlFile.uri.toString(),
        isLoopbackHttp: false,
        tempDir: tempDir,
      );
    } catch (_) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (cleanupErr) {
        debugPrint(
          '[BodockLocalHtmlHost] Failed to clean up tempDir on error: $cleanupErr',
        );
      }
      rethrow;
    }
  }
}

BodockLocalHtmlHost createPlatformLocalHtmlHost() =>
    const _IoBodockLocalHtmlHost();
