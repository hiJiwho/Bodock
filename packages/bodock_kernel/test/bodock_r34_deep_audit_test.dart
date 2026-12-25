import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_pen_dock_file_saver_io.dart';
import 'package:bodock_kernel/src/ui/bodock_tbp_capture_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Round 34 Deep Audit (BDK-R34-02 ~ BDK-R34-04)', () {
    test('BodockSyscalls.netFetch rejects userInfo URLs and non-positive maxBytes', () async {
      final syscalls = BodockSyscalls();
      await expectLater(
        () => syscalls.netFetch('https://user:pass@example.com/api'),
        throwsArgumentError,
      );
      await expectLater(
        () => syscalls.netFetch('https://example.com/api', maxBytes: 0),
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
              headers: {'Location': 'https://b.example.com/next'},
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
            'cookie': 'sid=123',
            'PrOxY-AuThOrIzAtIoN': 'Basic abc',
            'Host': 'a.example.com',
            'Content-Type': 'application/json',
            'Content-Encoding': 'gzip',
            'X-Custom': 'keep-me',
          },
          body: '{"a":1}',
        );

        expect(res['status'], 200);
        expect(res['body'], 'ok');
        expect(seenRequests.length, 2);
        final second = seenRequests[1];
        expect(second.method, 'GET');
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('proxy-authorization')));
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('host')));
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('content-type')));
        expect(second.headers.keys.map((k) => k.toLowerCase()), isNot(contains('content-encoding')));
        expect(second.headers['X-Custom'], 'keep-me');

        // Downgrade check
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'LOCATION': 'http://b.example.com/insecure'},
          );
        });
        await expectLater(
          () => syscalls.netFetch('https://a.example.com/start'),
          throwsStateError,
        );
      },
    );

    test(
      'BodockSyscalls.netFetch handles relative Location, 303 HEAD, 307/308 POST preservation, 304 non-redirect, and malformed Location',
      () async {
        final syscalls = BodockSyscalls();

        // 1. Relative Location + 307 preserves POST & body
        final seen307 = <http.Request>[];
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          seen307.add(req as http.Request);
          if (req.url.path == '/v1/start') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              307,
              headers: {'Location': '../v2/target'},
            );
          }
          return http.StreamedResponse(Stream.value(utf8.encode('preserved')), 200);
        });
        final r307 = await syscalls.netFetch(
          'https://a.example.com/v1/start',
          method: 'POST',
          body: 'payload-307',
        );
        expect(r307['body'], 'preserved');
        expect(seen307.length, 2);
        expect(seen307[1].url.toString(), 'https://a.example.com/v2/target');
        expect(seen307[1].method, 'POST');
        expect(seen307[1].body, 'payload-307');

        // 2. 308 preserves POST & body
        final seen308 = <http.Request>[];
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          seen308.add(req as http.Request);
          if (req.url.path == '/old') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              308,
              headers: {'location': '/new'},
            );
          }
          return http.StreamedResponse(Stream.value(utf8.encode('ok-308')), 200);
        });
        await syscalls.netFetch(
          'https://a.example.com/old',
          method: 'POST',
          body: 'payload-308',
        );
        expect(seen308[1].method, 'POST');
        expect(seen308[1].body, 'payload-308');

        // 3. 303 on HEAD preserves HEAD (RFC 9110)
        final seen303Head = <http.BaseRequest>[];
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          seen303Head.add(req);
          if (req.url.path == '/head-start') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              303,
              headers: {'Location': '/head-end'},
            );
          }
          return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
        });
        await syscalls.netFetch('https://a.example.com/head-start', method: 'HEAD');
        expect(seen303Head.length, 2);
        expect(seen303Head[1].method, 'HEAD');

        // 4. 304 Not Modified with Location is NOT followed as a redirect
        var calls304 = 0;
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          calls304++;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            304,
            headers: {'Location': 'https://b.example.com/should-not-follow'},
          );
        });
        final r304 = await syscalls.netFetch('https://a.example.com/cached');
        expect(r304['status'], 304);
        expect(calls304, 1);

        // 5. Control character in Location is rejected
        syscalls.httpClientOverride = MockClient.streaming((req, _) async {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'Location': 'https://a.example.com/ok\r\nX-Injected: 1'},
          );
        });
        await expectLater(
          () => syscalls.netFetch('https://a.example.com/start'),
          throwsStateError,
        );
      },
    );

    test('BodockSyscalls.netFetch enforces maxBytes cap and cumulative redirect deadline', () async {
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

      // Cumulative deadline across redirect hops
      var hop = 0;
      syscalls.httpClientOverride = MockClient.streaming((req, _) async {
        hop++;
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: {'Location': '/hop/$hop'},
        );
      });
      await expectLater(
        () => syscalls.netFetch(
          'https://a.example.com/hop/0',
          timeout: const Duration(milliseconds: 60),
        ),
        throwsA(isA<TimeoutException>()),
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

    test(
      'PenDock & TBP capture file savers sanitize Windows reserved names (incl. space-before-dot), BiDi chars, and refuse symlinks',
      () async {
        final tmpDir = Directory.systemTemp.createTempSync('bodock_r34_saver_');
        addTearDown(() {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        });
        final bytes = Uint8List.fromList([1, 2, 3]);

        // Space-before-dot reserved name: "CON .png" -> "_CON .png"
        final savedConSpace = await saveBodockPenExportFileToDir(
          bytes: bytes,
          fileName: 'CON .png',
          targetDir: tmpDir,
        );
        expect(savedConSpace.split(Platform.pathSeparator).last, '_CON .png');

        // Reserved name with extension & BiDi override
        final savedCom0 = await saveTbpCapturePngToDir(
          bytes,
          'com0.png',
          tmpDir,
        );
        expect(savedCom0.split(Platform.pathSeparator).last, '_com0.png');

        final savedBidi = await saveTbpCapturePngToDir(
          bytes,
          'note\u202Egpj.png',
          tmpDir,
        );
        expect(savedBidi.contains('\u202E'), isFalse);

        // Symlink refusal
        final sentinel = File('${tmpDir.path}${Platform.pathSeparator}sentinel.txt')
          ..writeAsStringSync('UNTOUCHED');
        Link('${tmpDir.path}${Platform.pathSeparator}trap.png')
            .createSync(sentinel.path);
        await expectLater(
          () => saveBodockPenExportFileToDir(
            bytes: bytes,
            fileName: 'trap.png',
            targetDir: tmpDir,
          ),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          () => saveTbpCapturePngToDir(bytes, 'trap.png', tmpDir),
          throwsA(isA<FileSystemException>()),
        );
        expect(sentinel.readAsStringSync(), 'UNTOUCHED');
      },
    );
  });
}
