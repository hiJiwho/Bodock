import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BDK-R32-02: Loopback Origin exact-match guard', () {
    test('BodockRootBridge rejects spoofed prefix Origin and foreign loopback port with 403', () async {
      final bridge = BodockRootBridge();
      var callbacks = 0;
      final port = await bridge.startLoopbackCallbackServer(
        port: 0,
        onCallback: (_) => callbacks++,
      );
      final client = HttpClient();
      try {
        // Prefix-spoofed portal origin must be rejected
        final req1 = await client.getUrl(Uri.parse('http://127.0.0.1:$port/cb?code=1'));
        req1.headers.set('Origin', '${BodockDomains.loginPortalBaseUrl}.evil.com');
        final resp1 = await req1.close();
        await resp1.drain<void>();
        expect(resp1.statusCode, HttpStatus.forbidden);

        // Foreign loopback port origin must be rejected
        final req2 = await client.getUrl(Uri.parse('http://127.0.0.1:$port/cb?code=2'));
        req2.headers.set('Origin', 'http://127.0.0.1:${port == 65535 ? 65534 : port + 1}');
        final resp2 = await req2.close();
        await resp2.drain<void>();
        expect(resp2.statusCode, HttpStatus.forbidden);

        // Exact portal origin with valid per-session callback nonce is accepted
        final callbackUrl = bridge.loopbackCallbackUrlForPort(port)!;
        final req3 = await client.getUrl(Uri.parse('$callbackUrl?code=3'));
        req3.headers.set('Origin', BodockDomains.loginPortalBaseUrl);
        final resp3 = await req3.close();
        await resp3.drain<void>();
        expect(resp3.statusCode, HttpStatus.ok);
        expect(callbacks, 1);
      } finally {
        client.close(force: true);
        await bridge.stopLoopbackCallbackServer(port);
        bridge.dispose();
      }
    });
  });

  group('BDK-R32-03: Archive & URL hardening', () {
    test('BodockBdmPackageReader rejects ADS colons, trailing-space reserved names, and URL userInfo', () {
      expect(
        () => BodockBdmPackageReader.validateEntryPath('assets/file.txt:stream'),
        throwsA(isA<BodockBdmPackageException>()),
      );
      expect(
        () => BodockBdmPackageReader.validateEntryPath('CON /index.html'),
        throwsA(isA<BodockBdmPackageException>()),
      );
      expect(
        () => BodockBdmPackageReader.validateManifestUrl('https://user:pass@example.com/app'),
        throwsA(isA<BodockBdmPackageException>()),
      );
    });

    test('BodockRootBridge.zipCreate rejects traversal and Windows reserved names', () {
      final bridge = BodockRootBridge();
      try {
        expect(
          () => bridge.zipCreate({'../escape.txt': Uint8List.fromList([1, 2, 3])}),
          throwsFormatException,
        );
        expect(
          () => bridge.zipCreate({'sub/CON.txt': Uint8List.fromList([1, 2, 3])}),
          throwsFormatException,
        );
      } finally {
        bridge.dispose();
      }
    });
  });

  group('BDK-R32-04: netFetch URL validation & ErrorSanitizer expansion', () {
    test('BodockRootBridge.netFetch rejects non-HTTP schemes and embedded credentials', () async {
      final bridge = BodockRootBridge();
      try {
        final r1 = await bridge.netFetch(method: 'GET', url: 'file:///etc/passwd');
        expect(r1['ok'], isFalse);
        expect(r1['status'], 0);

        final r2 = await bridge.netFetch(
          method: 'GET',
          url: 'https://user:secret@example.com/data',
        );
        expect(r2['ok'], isFalse);
        expect(r2['status'], 0);
      } finally {
        bridge.dispose();
      }
    });

    test('BodockErrorSanitizer masks oauth_token, firebase_token, escaped JSON quotes, and huge strings', () {
      final msg =
          'GET https://x.test?oauth_token=abc123&firebase_token=def456 '
          '{"csrf_token":"val\\"secret123","x-api-key":"k999"}';
      final sanitized = BodockErrorSanitizer.sanitize(msg);
      expect(sanitized, isNot(contains('abc123')));
      expect(sanitized, isNot(contains('def456')));
      expect(sanitized, isNot(contains('secret123')));
      expect(sanitized, isNot(contains('k999')));

      final huge = 'Cookie: ${'a=1; ' * 6000}';
      final sanitizedHuge = BodockErrorSanitizer.sanitize(huge);
      expect(sanitizedHuge.length, lessThan(20000));
    });
  });
}
