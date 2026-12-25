import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Round 34 Deep Audit (BDK-R34-02 ~ BDK-R34-04)', () {
    test('BodockSyscalls.netFetch rejects userInfo URLs', () async {
      final syscalls = BodockSyscalls();
      await expectLater(
        () => syscalls.netFetch('https://user:pass@example.com/api'),
        throwsArgumentError,
      );
    });

    test(
      'BodockSyscalls.netFetch blocks https->http downgrade and strips sensitive headers cross-origin',
      () async {
        final seenRequests = <http.BaseRequest>[];
        final syscalls = BodockSyscalls();
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          seenRequests.add(req);
          if (req.url.host == 'a.example.com') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {'location': 'https://b.example.com/next'},
            );
          }
          return http.StreamedResponse(
            Stream.value(utf8.encode('ok')),
            200,
          );
        });

        final res = await syscalls.netFetch(
          'https://a.example.com/start',
          method: 'POST',
          headers: {
            'Authorization': 'Bearer secret-token',
            'Cookie': 'sid=123',
            'Proxy-Authorization': 'Basic abc',
            'Content-Type': 'application/json',
            'X-Custom': 'keep-me',
          },
          body: '{"a":1}',
        );

        expect(res['status'], 200);
        expect(res['body'], 'ok');
        expect(seenRequests.length, 2);
        final second = seenRequests[1];
        expect(second.method, 'GET');
        expect(second.headers.containsKey('Authorization'), isFalse);
        expect(second.headers.containsKey('Cookie'), isFalse);
        expect(second.headers.containsKey('Proxy-Authorization'), isFalse);
        expect(second.headers.containsKey('Content-Type'), isFalse);
        expect(second.headers['X-Custom'], 'keep-me');

        // Downgrade check
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': 'http://b.example.com/insecure'},
          );
        });
        await expectLater(
          () => syscalls.netFetch('https://a.example.com/start'),
          throwsStateError,
        );
      },
    );

    test('BodockSyscalls.netFetch enforces maxBytes cap', () async {
      final syscalls = BodockSyscalls();
      syscalls.httpClientOverride = MockClient.streaming((req, _) async {
        return http.StreamedResponse(
          Stream.value(List<int>.filled(2048, 65)),
          200,
        );
      });
      await expectLater(
        () => syscalls.netFetch('https://a.example.com/big', maxBytes: 1024),
        throwsStateError,
      );
    });

    test('BodockErrorSanitizer does not split UTF-16 surrogate pairs at 16 KiB boundary', () {
      final input = '${'a' * 16383}\u{1F600}${'b' * 300}';
      final sanitized = BodockErrorSanitizer.sanitize(input);
      expect(sanitized.endsWith('…<truncated>'), isTrue);
      final prefix = sanitized.substring(0, sanitized.length - '…<truncated>'.length);
      final lastUnit = prefix.codeUnitAt(prefix.length - 1);
      expect(lastUnit >= 0xD800 && lastUnit <= 0xDBFF, isFalse);
    });

    test('BodockClassroomIdentityService validates rtdbBaseUrl and caps SSE frames', () async {
      var httpCalled = false;
      final svc = BodockClassroomIdentityService(
        client: MockClient((req) async {
          httpCalled = true;
          return http.Response('<html>not json</html>', 200);
        }),
      );
      addTearDown(svc.dispose);

      const identity = BodockClassroomIdentity(
        schoolId: 'S01',
        grade: 3,
        classNum: 2,
      );
      expect(
        await svc.registerFcmToken(
          identity,
          rtdbBaseUrl: 'http://insecure.example.com',
          fcmToken: 'tok',
          platform: 'windows',
        ),
        isFalse,
      );
      expect(
        await svc.registerFcmToken(
          identity,
          rtdbBaseUrl: 'https://user:pass@db.example.com',
          fcmToken: 'tok',
          platform: 'windows',
        ),
        isFalse,
      );
      expect(httpCalled, isFalse);

      // Malformed 200 JSON in refreshAuthToken returns null cleanly
      final refreshed = await svc.refreshAuthToken(
        refreshToken: 'rt_1',
        firebaseApiKey: 'AIzaTestKey',
        fallbackUid: 'u1',
        fallbackEmail: 'u@example.com',
      );
      expect(refreshed, isNull);
      expect(svc.lastAuthErrorCode, 'INVALID_JSON');

      // Oversized SSE frame is dropped safely, followed by valid frame
      final huge = 'a' * (1024 * 1024 + 16);
      final events = await BodockClassroomIdentityService.parseRtdbSseStream(
        Stream.fromIterable([
          'event: put',
          'data: $huge',
          '',
          'event: put',
          'data: {"path":"/ok","data":1}',
          '',
        ]),
      ).toList();
      expect(events.length, 1);
      expect(events.first.path, '/ok');
    });

    test('BodockTbpCloseDiag refuses to append through a symlink', () {
      final tmpDir = Directory.systemTemp.createTempSync('bodock_r34_diag_');
      addTearDown(() {
        BodockTbpCloseDiag.resetForTest();
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final sentinel = File('${tmpDir.path}${Platform.pathSeparator}sentinel.txt')
        ..writeAsStringSync('UNTOUCHED');
      final link = Link('${tmpDir.path}${Platform.pathSeparator}diag.log')
        ..createSync(sentinel.path);
      BodockTbpCloseDiag.logFilePathOverride = link.path;
      BodockTbpCloseDiag.log('test_event', 'payload');
      expect(sentinel.readAsStringSync(), 'UNTOUCHED');
    });

    test('BodockPdfAnnotatorService.saveSidecar refuses symlink target', () async {
      final tmpDir = Directory.systemTemp.createTempSync('bodock_r34_sidecar_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final sentinel = File('${tmpDir.path}${Platform.pathSeparator}sentinel.txt')
        ..writeAsStringSync('UNTOUCHED');
      final pdfPath = '${tmpDir.path}${Platform.pathSeparator}lesson.pdf';
      final sidecarPath = BodockPdfAnnotatorService.sidecarPathFor(pdfPath);
      Link(sidecarPath).createSync(sentinel.path);

      await expectLater(
        () => BodockPdfAnnotatorService.saveSidecar(
          pdfPath: pdfPath,
          pageStrokes: const {},
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(sentinel.readAsStringSync(), 'UNTOUCHED');
    });
  });
}
