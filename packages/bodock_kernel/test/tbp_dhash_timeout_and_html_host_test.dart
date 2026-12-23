import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockTbpDhashEngine script timeout recovery', () {
    test('recovers checkContentReadiness after stalled JS eval without hanging', () async {
      var probeCalls = 0;
      final stalled = Completer<String?>();
      final ctrl = BodockNativeWebViewController();
      addTearDown(ctrl.dispose);

      ctrl.headlessJsEvaluator = (script) {
        if (script.contains('no_body')) {
          probeCalls++;
          if (probeCalls == 1) {
            return stalled.future;
          }
          return Future<String?>.value('{"ready":true,"reason":"text"}');
        }
        return Future<String?>.value('null');
      };

      final engine = BodockTbpDhashEngine(
        onDhashChanged: (_) {},
        scriptTimeout: const Duration(milliseconds: 50),
        pollingInterval: const Duration(hours: 1),
      );
      addTearDown(() => engine.dispose(runJsCleanup: false));
      engine.attachController(ctrl);

      // First readiness probe stalls and times out -> returns false without hanging.
      final first = await engine.checkContentReadiness();
      expect(first, isFalse);

      // Second readiness probe succeeds immediately.
      final second = await engine.checkContentReadiness();
      expect(second, isTrue);
      expect(probeCalls, 2);
    });
  });

  group('BodockLocalHtmlHost in-memory loopback HTTP', () {
    test('serves GET and HEAD directly from memory without creating temp dirs', () async {
      final beforeDirs = Directory.systemTemp
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.contains('bodock_webview_html_'))
          .map((d) => d.path)
          .toSet();

      final host = createDefaultBodockLocalHtmlHost();
      const html = '<!doctype html><html><body>보독 테스트 123</body></html>';
      final handle = await host.hostViaLoopbackHttp(html);
      addTearDown(handle.dispose);

      expect(handle.isLoopbackHttp, isTrue);

      final afterDirs = Directory.systemTemp
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.contains('bodock_webview_html_'))
          .map((d) => d.path)
          .toSet();
      expect(afterDirs.difference(beforeDirs), isEmpty);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final headReq = await client.headUrl(Uri.parse(handle.url));
      final headRes = await headReq.close();
      expect(headRes.statusCode, HttpStatus.ok);
      expect(headRes.contentLength, utf8.encode(html).length);
      await headRes.drain<void>();

      final getReq = await client.getUrl(Uri.parse(handle.url));
      final getRes = await getReq.close();
      expect(getRes.statusCode, HttpStatus.ok);
      final body = await utf8.decodeStream(getRes);
      expect(body, html);

      await handle.dispose();
    });
  });
}
