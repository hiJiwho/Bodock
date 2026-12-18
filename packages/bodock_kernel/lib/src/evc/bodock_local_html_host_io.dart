import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'bodock_local_html_host.dart';

class _IoHostedHtmlHandle implements BodockHostedHtmlHandle {
  _IoHostedHtmlHandle({
    required this.url,
    required this.isLoopbackHttp,
    required Directory tempDir,
    HttpServer? server,
  })  : _tempDir = tempDir,
        _server = server;

  @override
  final String url;

  @override
  final bool isLoopbackHttp;

  final Directory _tempDir;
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
      } catch (_) {}
    }
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } catch (_) {}
  }
}

class _IoBodockLocalHtmlHost implements BodockLocalHtmlHost {
  const _IoBodockLocalHtmlHost();

  @override
  Future<BodockHostedHtmlHandle> hostViaLoopbackHttp(String html) async {
    final tempDir =
        await Directory.systemTemp.createTemp('bodock_webview_html_');
    final htmlFile =
        File('${tempDir.path}${Platform.pathSeparator}index.html');
    HttpServer? server;
    try {
      final bytes = utf8.encode(html);
      await htmlFile.writeAsBytes(bytes, flush: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) async {
        try {
          final path = request.uri.path;
          if (path == '/' || path == '/index.html') {
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentType = ContentType.html;
            request.response.headers
                .set(HttpHeaders.cacheControlHeader, 'no-store');
            if (request.method.toUpperCase() == 'HEAD') {
              request.response.headers.contentLength = await htmlFile.length();
              await request.response.close();
              return;
            }
            final content = await htmlFile.readAsBytes();
            request.response.headers.contentLength = content.length;
            request.response.add(content);
            await request.response.close();
          } else {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
          }
        } catch (_) {
          try {
            await request.response.close();
          } catch (_) {}
        }
      });
      final url = 'http://127.0.0.1:${server.port}/index.html';
      return _IoHostedHtmlHandle(
        url: url,
        isLoopbackHttp: true,
        tempDir: tempDir,
        server: server,
      );
    } catch (_) {
      if (server != null) {
        try {
          await server.close(force: true);
        } catch (_) {}
      }
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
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
      } catch (_) {}
      rethrow;
    }
  }
}

BodockLocalHtmlHost createPlatformLocalHtmlHost() =>
    const _IoBodockLocalHtmlHost();
