import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/src/evc/bodock_local_html_host_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockLocalHtmlHost loopback HTTP security hardening', () {
    test('serves GET/HEAD on /index.html with defensive security headers and rejects POST with 405',
        () async {
      final host = createPlatformLocalHtmlHost();
      final handle = await host.hostViaLoopbackHttp('<html><body>OK</body></html>');
      final client = HttpClient();
      try {
        final uri = Uri.parse(handle.url);
        expect(uri.host, equals('127.0.0.1'));
        expect(uri.path, equals('/index.html'));

        // GET /index.html -> 200 with security headers
        final getReq = await client.getUrl(uri);
        final getRes = await getReq.close();
        final body = await utf8.decoder.bind(getRes).join();
        expect(getRes.statusCode, equals(HttpStatus.ok));
        expect(body, equals('<html><body>OK</body></html>'));
        expect(getRes.headers.value('cache-control'), equals('no-store'));
        expect(getRes.headers.value('x-content-type-options'), equals('nosniff'));
        expect(getRes.headers.value('x-frame-options'), equals('SAMEORIGIN'));
        expect(
          getRes.headers.value('cross-origin-resource-policy'),
          equals('same-origin'),
        );
        expect(getRes.headers.value('referrer-policy'), equals('no-referrer'));

        // HEAD / -> 200 with empty body
        final headReq = await client.headUrl(uri.replace(path: '/'));
        final headRes = await headReq.close();
        final headBody = await utf8.decoder.bind(headRes).join();
        expect(headRes.statusCode, equals(HttpStatus.ok));
        expect(headBody, isEmpty);

        // POST /index.html -> 405 Method Not Allowed with Allow: GET, HEAD
        final postReq = await client.postUrl(uri);
        final postRes = await postReq.close();
        await postRes.drain<void>();
        expect(postRes.statusCode, equals(HttpStatus.methodNotAllowed));
        expect(postRes.headers.value('allow'), equals('GET, HEAD'));
        expect(postRes.headers.value('x-content-type-options'), equals('nosniff'));

        // GET /secret -> 404 Not Found with security headers
        final notFoundReq = await client.getUrl(uri.replace(path: '/secret'));
        final notFoundRes = await notFoundReq.close();
        await notFoundRes.drain<void>();
        expect(notFoundRes.statusCode, equals(HttpStatus.notFound));
        expect(
          notFoundRes.headers.value('x-content-type-options'),
          equals('nosniff'),
        );
      } finally {
        client.close(force: true);
        await handle.dispose();
      }
    });
  });
}
