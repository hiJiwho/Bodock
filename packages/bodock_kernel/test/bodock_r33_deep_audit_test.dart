import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('BDK-R33-01: netFetch redirect validation & loopback method hardening', () {
    test('rejects https->http redirect downgrade and strips Authorization cross-origin', () async {
      String? secondAuthHeader;
      final client = MockClient((req) async {
        if (req.url.toString() == 'https://a.example.com/downgrade') {
          return http.Response('', 302, headers: {
            'location': 'http://insecure.example.com/target',
          });
        }
        if (req.url.toString() == 'https://a.example.com/xorigin') {
          return http.Response('', 302, headers: {
            'location': 'https://b.example.com/final',
          });
        }
        if (req.url.toString() == 'https://b.example.com/final') {
          secondAuthHeader = req.headers['Authorization'] ?? req.headers['authorization'];
          return http.Response('ok', 200);
        }
        return http.Response('not found', 404);
      });

      final bridge = BodockRootBridge(httpClient: client);
      try {
        final downgradeRes = await bridge.netFetch(
          method: 'GET',
          url: 'https://a.example.com/downgrade',
        );
        expect(downgradeRes['ok'], isFalse);
        expect(downgradeRes['status'], 0);

        final crossRes = await bridge.netFetch(
          method: 'GET',
          url: 'https://a.example.com/xorigin',
          headers: {'Authorization': 'Bearer secret-token'},
        );
        expect(crossRes['ok'], isTrue);
        expect(crossRes['status'], 200);
        expect(secondAuthHeader, isNull);
      } finally {
        bridge.dispose();
      }
    });

    test('startLoopbackCallbackServer returns 405 for POST and 204 for /favicon.ico with CSP header', () async {
      final bridge = BodockRootBridge();
      var callbackCount = 0;
      final port = await bridge.startLoopbackCallbackServer(
        onCallback: (_) => callbackCount++,
      );
      final client = HttpClient();
      try {
        final postReq = await client.post('127.0.0.1', port, '/oauth-callback');
        final postRes = await postReq.close();
        await postRes.drain<void>();
        expect(postRes.statusCode, HttpStatus.methodNotAllowed);
        expect(postRes.headers.value('content-security-policy'), isNotNull);

        final favReq = await client.get('127.0.0.1', port, '/favicon.ico');
        final favRes = await favReq.close();
        await favRes.drain<void>();
        expect(favRes.statusCode, HttpStatus.noContent);
        expect(callbackCount, 0);
      } finally {
        client.close(force: true);
        await bridge.stopLoopbackCallbackServer(port);
        bridge.dispose();
      }
    });
  });

  group('BDK-R33-02: ZIP symlink & parent-escape hardening', () {
    test('BodockBdmPackageReader rejects Unix symlink extAttr in Central Directory', () {
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')));
      final encoded = Uint8List.fromList(ZipEncoder().encode(archive));
      // Find Central Directory header signature PK\x01\x02 and set Unix symlink mode 0xA1FF0000 at offset +38.
      final view = ByteData.sublistView(encoded);
      var patched = false;
      for (var i = 0; i <= encoded.length - 46; i++) {
        if (encoded[i] == 0x50 &&
            encoded[i + 1] == 0x4B &&
            encoded[i + 2] == 0x01 &&
            encoded[i + 3] == 0x02) {
          view.setUint32(i + 38, 0xA1FF0000, Endian.little);
          patched = true;
          break;
        }
      }
      expect(patched, isTrue);

      expect(
        () => BodockBdmPackageReader.readZipBytes(encoded),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.unsafeEntryPath,
          ),
        ),
      );
    });

    test('BodockRootBridge.zipExtract rejects symlink parent escaping destination', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_r33_zip_');
      final destDir = Directory('${tmp.path}${Platform.pathSeparator}dest');
      final outsideDir = Directory('${tmp.path}${Platform.pathSeparator}outside');
      await destDir.create(recursive: true);
      await outsideDir.create(recursive: true);
      final link = Link('${destDir.path}${Platform.pathSeparator}sub');
      await link.create(outsideDir.path);

      final bridge = BodockRootBridge();
      try {
        final zipBytes = bridge.zipCreate({
          'sub/escape.txt': Uint8List.fromList(utf8.encode('pwn')),
        });
        await expectLater(
          () => bridge.zipExtract(zipBytes, destDir: destDir.path),
          throwsA(isA<FormatException>()),
        );
        expect(
          File('${outsideDir.path}${Platform.pathSeparator}escape.txt').existsSync(),
          isFalse,
        );
      } finally {
        bridge.dispose();
        await tmp.delete(recursive: true);
      }
    });
  });

  group('BDK-R33-03: BodockErrorSanitizer extended schemes, map keys & truncation boundary', () {
    test('redacts non-HTTP URL credentials, @-in-password, map oauthToken, and boundary-straddling API key', () {
      final out = BodockErrorSanitizer.sanitize(
        'wss://alice:s3cr3t@rt.example.com/ws postgres://u:p@ss@db.local/app '
        '{oauthToken: tok_abc123} {"x-goog-api-key": "secret-header-key"}',
      );
      expect(out, isNot(contains('s3cr3t')));
      expect(out, isNot(contains('p@ss')));
      expect(out, isNot(contains('tok_abc123')));
      expect(out, isNot(contains('secret-header-key')));

      final padding = '${'A' * 16369} ';
      const boundaryKey = 'AIzaSyD12345678901234567890123456789012';
      final boundaryOut = BodockErrorSanitizer.sanitize('$padding$boundaryKey');
      expect(boundaryOut, isNot(contains('AIzaSyD12345')));
      expect(boundaryOut, endsWith('…<truncated>'));
    });
  });
}
