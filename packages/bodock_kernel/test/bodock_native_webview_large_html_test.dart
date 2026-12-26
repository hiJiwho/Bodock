import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _DirectHttpOverrides extends HttpOverrides {}

class _SpyWebViewTransport implements BodockNativeWebViewTransport {
  _SpyWebViewTransport({
    this.failLoadHtmlString = false,
  });

  final bool failLoadHtmlString;

  final List<String> loadedUrls = [];
  final List<String> loadedHtmlStrings = [];

  @override
  Future<void> loadUrl(String url) async {
    loadedUrls.add(url);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    loadedHtmlStrings.add(html);
    if (failLoadHtmlString) {
      throw StateError('simulated loadStringContent failure');
    }
  }
}

class _SpyHostedHandle implements BodockHostedHtmlHandle {
  _SpyHostedHandle({
    required this.url,
    required this.isLoopbackHttp,
  });

  @override
  final String url;

  @override
  final bool isLoopbackHttp;

  bool disposed = false;

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _ConfigurableLocalHtmlHost implements BodockLocalHtmlHost {
  _ConfigurableLocalHtmlHost({
    this.failLoopback = false,
    this.failTempFile = false,
  });

  final bool failLoopback;
  final bool failTempFile;

  int loopbackCalls = 0;
  int tempFileCalls = 0;
  final List<_SpyHostedHandle> createdHandles = [];

  @override
  Future<BodockHostedHtmlHandle> hostViaLoopbackHttp(String html) async {
    loopbackCalls++;
    if (failLoopback) {
      throw const SocketException('simulated loopback bind failure');
    }
    final handle = _SpyHostedHandle(
      url: 'http://127.0.0.1:43210/index.html',
      isLoopbackHttp: true,
    );
    createdHandles.add(handle);
    return handle;
  }

  @override
  Future<BodockHostedHtmlHandle> hostViaTempFile(String html) async {
    tempFileCalls++;
    if (failTempFile) {
      throw const FileSystemException('simulated temp file write failure');
    }
    final handle = _SpyHostedHandle(
      url: 'file:///tmp/bodock_test/index.html',
      isLoopbackHttp: false,
    );
    createdHandles.add(handle);
    return handle;
  }
}

String _buildLargeHtmlOver2Mb() {
  const header =
      '<!doctype html><html><head><meta charset="utf-8"></head><body>'
      '<script type="module">window.__codockReady = true;</script><pre>';
  const footer = '</pre></body></html>';
  final payload = 'A' * (2100 * 1024); // > 2 MB
  return '$header$payload$footer';
}

void main() {
  group('BodockNativeWebView large HTML (>1.5MB) routing & fallback', () {
    test('small HTML uses loadStringContent directly without local host',
        () async {
      final transport = _SpyWebViewTransport();
      final host = _ConfigurableLocalHtmlHost();
      final controller = BodockNativeWebViewController(
        localHtmlHost: host,
        customTransport: transport,
        isWebOverride: false,
      );

      const smallHtml = '<html><body><h1>Small Page</h1></body></html>';
      await controller.loadHtmlString(smallHtml);

      expect(host.loopbackCalls, 0);
      expect(host.tempFileCalls, 0);
      expect(transport.loadedUrls, isEmpty);
      expect(transport.loadedHtmlStrings, [smallHtml]);
      expect(controller.hostedHtmlUrl, isNull);
      expect(controller.lastError, isNull);

      controller.dispose();
    });

    test(
        'HTML > 2MB serves via real loopback HttpServer, responds text/html, and cleans up on dispose',
        () async {
      final transport = _SpyWebViewTransport();
      final controller = BodockNativeWebViewController(
        customTransport: transport,
        isWebOverride: false,
      );

      final largeHtml = _buildLargeHtmlOver2Mb();
      expect(utf8.encode(largeHtml).length, greaterThan(2 * 1024 * 1024));

      await controller.loadHtmlString(largeHtml);

      expect(transport.loadedHtmlStrings, isEmpty);
      expect(transport.loadedUrls, hasLength(1));
      final servedUrl = transport.loadedUrls.single;
      expect(servedUrl, matches(RegExp(r'^http://127\.0\.0\.1:\d+/index\.html\?t=[a-f0-9]{32}$')));
      expect(controller.isLoopbackHostedHtml, isTrue);
      expect(controller.lastError, isNull);

      // Verify the loopback server actually serves text/html with exact payload.
      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        try {
          final req = await client.getUrl(Uri.parse(servedUrl));
          final res = await req.close();
          expect(res.statusCode, HttpStatus.ok);
          expect(res.headers.contentType?.mimeType, 'text/html');
          final body = await res.transform(utf8.decoder).join();
          expect(body, largeHtml);
        } finally {
          client.close(force: true);
        }

        // Release / dispose shuts down the loopback server.
        await controller.releaseHostedHtml();
        controller.dispose();

        final verifyClient = HttpClient();
        try {
          await expectLater(
            verifyClient.getUrl(Uri.parse(servedUrl)),
            throwsA(isA<SocketException>()),
          );
        } finally {
          verifyClient.close(force: true);
        }
      }, _DirectHttpOverrides());
    });

    test('HTML > 2MB falls back to file:// URL when loopback server fails',
        () async {
      final transport = _SpyWebViewTransport();
      final host = _ConfigurableLocalHtmlHost(failLoopback: true);
      final controller = BodockNativeWebViewController(
        localHtmlHost: host,
        customTransport: transport,
        isWebOverride: false,
      );

      final largeHtml = _buildLargeHtmlOver2Mb();
      await controller.loadHtmlString(largeHtml);

      expect(host.loopbackCalls, 1);
      expect(host.tempFileCalls, 1);
      expect(transport.loadedUrls, ['file:///tmp/bodock_test/index.html']);
      expect(transport.loadedHtmlStrings, isEmpty);
      expect(controller.isLoopbackHostedHtml, isFalse);
      expect(controller.hostedHtmlUrl, 'file:///tmp/bodock_test/index.html');
      expect(controller.lastError, isNull);

      await controller.releaseHostedHtml();
      expect(host.createdHandles.single.disposed, isTrue);
      controller.dispose();
    });

    test(
        'HTML > 2MB falls back to loadStringContent when both loopback and file:// fail',
        () async {
      final transport = _SpyWebViewTransport();
      final host = _ConfigurableLocalHtmlHost(
        failLoopback: true,
        failTempFile: true,
      );
      final controller = BodockNativeWebViewController(
        localHtmlHost: host,
        customTransport: transport,
        isWebOverride: false,
      );

      final largeHtml = _buildLargeHtmlOver2Mb();
      await controller.loadHtmlString(largeHtml);

      expect(host.loopbackCalls, 1);
      expect(host.tempFileCalls, 1);
      expect(transport.loadedUrls, isEmpty);
      expect(transport.loadedHtmlStrings, hasLength(1));
      expect(controller.lastError, isNull);

      controller.dispose();
    });

    testWidgets(
        'records lastError and shows guidance text instead of blank screen when all fallbacks fail',
        (tester) async {
      final transport = _SpyWebViewTransport(failLoadHtmlString: true);
      final host = _ConfigurableLocalHtmlHost(
        failLoopback: true,
        failTempFile: true,
      );
      final controller = BodockNativeWebViewController(
        localHtmlHost: host,
        customTransport: transport,
        isWebOverride: false,
      );
      String? reportedError;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockNativeWebView(
              controller: controller,
              initialHtml: _buildLargeHtmlOver2Mb(),
              onError: (err) => reportedError = err,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.lastError, isNotNull);
      expect(controller.lastError, contains('HTML 로드 실패'));
      expect(reportedError, controller.lastError);
      expect(find.byKey(const Key('bodock_native_webview_error')), findsOneWidget);
      expect(find.textContaining('페이지를 불러올 수 없습니다.'), findsOneWidget);

      // Unmount widget to verify dispose cleans up cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      controller.dispose();
    });

    test('Web mode never invokes local HTML host even for > 2MB HTML',
        () async {
      final transport = _SpyWebViewTransport();
      final host = _ConfigurableLocalHtmlHost();
      final controller = BodockNativeWebViewController(
        localHtmlHost: host,
        customTransport: transport,
        isWebOverride: true,
      );

      final largeHtml = _buildLargeHtmlOver2Mb();
      await controller.loadHtmlString(largeHtml);

      expect(host.loopbackCalls, 0);
      expect(host.tempFileCalls, 0);
      expect(transport.loadedUrls, isEmpty);
      expect(transport.loadedHtmlStrings, [largeHtml]);
      expect(controller.lastError, isNull);

      controller.dispose();
    });
  });
}
