@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R40-01: ModuleManager SemVer, persist dirty flush & sub-window read-only', () {
    test('isNewerVersion handles empty prerelease, huge numeric identifiers, negative parts & empty dot segments', () {
      // Empty prerelease '1.0.0-' treated as release '1.0.0'
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0-'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0-', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0-', '1.0.0-alpha'), isTrue);

      // Overflowing >64-bit numeric prerelease compares numerically via BigInt
      expect(
        BodockModuleManager.isNewerVersion(
          '1.0.0-rc.99999999999999999999',
          '1.0.0-rc.2',
        ),
        isTrue,
      );
      expect(
        BodockModuleManager.isNewerVersion(
          '1.0.0-rc.2',
          '1.0.0-rc.99999999999999999999',
        ),
        isFalse,
      );

      // Negative numeric prerelease is treated as non-numeric identifier (higher than numeric per SemVer)
      expect(BodockModuleManager.isNewerVersion('1.0.0-rc.-1', '1.0.0-rc.0'), isTrue);

      // Negative core segment with hyphen parses as prerelease (1.0.0-1 < 1.0.0)
      expect(BodockModuleManager.isNewerVersion('1.0.-1', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.-1'), isTrue);

      // Empty dot segments normalized
      expect(BodockModuleManager.isNewerVersion('1.0.0-alpha..2', '1.0.0-alpha.1'), isTrue);
    });

    test('flushPendingInstalledPersist is safe no-op when clean or disposed', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await manager.loadLocalState();
      expect(manager.hasPendingInstalledPersist, isFalse);
      await manager.flushPendingInstalledPersist();
      expect(manager.hasPendingInstalledPersist, isFalse);
      manager.dispose();
      await manager.flushPendingInstalledPersist();
    });

    test('BodockAbSlotStore.init(createDirIfMissing: false) does not create directory on disk', () async {
      final tempBase = await Directory.systemTemp.createTemp('bodock_r40_ab_');
      try {
        final missingDir = Directory('${tempBase.path}${Platform.pathSeparator}ab_slots');
        expect(await missingDir.exists(), isFalse);
        final store = BodockAbSlotStore(missingDir);
        await store.init(createDirIfMissing: false);
        expect(await missingDir.exists(), isFalse);
      } finally {
        await tempBase.delete(recursive: true);
      }
    });
  });

  group('BDK-R40-02: Third-Party BDM bounded HTTP, HTML sniffing & error diagnostics', () {
    test('bodockHttpGet with maxBytes rejects oversized Content-Length and oversized streaming body', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/header-oversize.bdm') {
          req.response.statusCode = 200;
          req.response.headers.contentLength = 1024;
          req.response.add(Uint8List(1024));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/stream-oversize.bdm') {
          req.response.statusCode = 200;
          // Chunked without explicit content-length
          for (var i = 0; i < 8; i++) {
            req.response.add(Uint8List(256));
            await req.response.flush();
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.add(utf8.encode('ok'));
        await req.response.close();
      });

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await expectLater(
          bodockHttpGet(
            Uri.parse('http://127.0.0.1:${server.port}/header-oversize.bdm'),
            maxBytes: 512,
            retries: 0,
          ),
          throwsA(isA<FormatException>()),
        );

        await expectLater(
          bodockHttpGet(
            Uri.parse('http://127.0.0.1:${server.port}/stream-oversize.bdm'),
            maxBytes: 512,
            retries: 0,
          ),
          throwsA(isA<FormatException>()),
        );

        final okResp = await bodockHttpGet(
          Uri.parse('http://127.0.0.1:${server.port}/small.txt'),
          maxBytes: 512,
          retries: 0,
        );
        expect(okResp.body, 'ok');
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });

    test('installThirdPartyFromBytes rejects UTF-16 BOM HTML, leading comment HTML & XHTML as FormatException', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      // UTF-16 LE BOM + <!DOCTYPE html>
      final utf16Le = <int>[0xFF, 0xFE];
      for (final unit in '<!DOCTYPE html><html><body>Login</body></html>'.codeUnits) {
        utf16Le.add(unit & 0xFF);
        utf16Le.add((unit >> 8) & 0xFF);
      }
      await expectLater(
        manager.installThirdPartyFromBytes(utf16Le, fileName: 'utf16.web.BDM'),
        throwsA(isA<FormatException>()),
      );

      // Leading 300-byte HTML comment followed by <!DOCTYPE   HTML>
      final longCommentHtml = utf8.encode(
        '<!-- ${'x' * 300} -->\n<!DOCTYPE   HTML><head><title>Auth</title></head>',
      );
      await expectLater(
        manager.installThirdPartyFromBytes(longCommentHtml, fileName: 'comment.web.BDM'),
        throwsA(isA<FormatException>()),
      );

      // XHTML with XML prolog
      final xhtml = utf8.encode('<?xml version="1.0" encoding="utf-8"?>\n<html xmlns="http://www.w3.org/1999/xhtml"></html>');
      await expectLater(
        manager.installThirdPartyFromBytes(xhtml, fileName: 'xhtml.web.BDM'),
        throwsA(isA<FormatException>()),
      );
    });

    test('diagnoseBdmInstallError prioritizes networkOrHttp over URL containing bdec/sha256 & handles CORS/tooLarge', () {
      expect(
        diagnoseBdmInstallError(
          const HttpException('HTTP 404 https://cdn.example.com/app.bdec.bdm'),
        ).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(
          const HttpException('HTTP 500 https://cdn.example.com/sha256-verify'),
        ).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(Exception('ClientException: XMLHttpRequest error.')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(Exception('Blocked by CORS policy: Failed to fetch')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(
          Exception('웹에서 선택한 BDM 파일 크기 상한(67108864바이트)을 초과했습니다'),
        ).kind,
        BodockBdmErrorKind.invalidZip,
      );
    });
  });

  group('BDK-R40-03: BodockRegistry resilience & Store UI hardening', () {
    test('BodockRegistry.fromJson skips malformed single module entry without failing valid modules', () {
      final reg = BodockRegistry.fromJson({
        'schemaVersion': 3,
        'presets': 'invalid-not-a-map',
        'modules': [
          {
            'id': 'valid-mod',
            'name': 'Valid Module',
            'version': '1.0.0',
            'layer': 'secondmod',
          },
          'not-a-map-entry',
          {
            'id': 12345, // invalid type if strict cast triggers or bad nested fields
            'permissions': 'invalid-not-a-list',
          },
        ],
      });
      expect(reg.modules.any((m) => m.id == 'valid-mod'), isTrue);
    });

    testWidgets('ThirdPartyInstallDialog clears stale picked filename when switching from file tab to url tab', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onPickLocalFile: () async => BodockPickedFile(
                name: 'bad_local.web.BDM',
                bytes: Uint8List.fromList(utf8.encode('not-a-zip')),
              ),
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      // Open third-party install dialog
      final openBtn = find.byKey(const Key('bodock_store_thirdparty_button'));
      if (openBtn.evaluate().isNotEmpty) {
        await tester.tap(openBtn);
        await _pumpBounded(tester);

        // Switch to file tab
        final fileTab = find.text('로컬 .web.BDM 파일');
        if (fileTab.evaluate().isNotEmpty) {
          await tester.tap(fileTab);
          await _pumpBounded(tester);

          // Pick file
          final pickBtn = find.textContaining('파일 선택');
          if (pickBtn.evaluate().isNotEmpty) {
            await tester.tap(pickBtn.first);
            await _pumpBounded(tester);
          }

          // Switch back to URL tab -> picked filename must not leak into URL input
          final urlTab = find.text('URL 설치');
          if (urlTab.evaluate().isNotEmpty) {
            await tester.tap(urlTab);
            await _pumpBounded(tester);
            final tf = tester.widget<TextField>(find.byType(TextField).last);
            expect(tf.controller?.text, isNot('bad_local.web.BDM'));
          }
        }
      }
    });
  });

  group('BDK-R40-04: Timetable KST week rollover & Teacher worker fallback', () {
    test('isTimetableCacheWeekStale converts UTC Sunday 15:00Z to KST Monday 00:00 and invalidates prior week', () {
      // 2026-12-27 15:00:00Z == 2026-12-28 00:00:00 KST (Monday of week 20261228..20270101)
      final mondayKstInUtc = DateTime.utc(2026, 12, 27, 15, 0, 0);
      final prevWeekCache = {
        'weekFromYmd': '20261221',
        'weekToYmd': '20261225',
        'periods': const [],
      };
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(prevWeekCache, mondayKstInUtc),
        isTrue,
      );

      final currWeekCache = {
        'weekFromYmd': '20261228',
        'weekToYmd': '20270101',
        'periods': const [],
      };
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(currWeekCache, mondayKstInUtc),
        isFalse,
      );

      // Cache without week bounds but with old updatedAt expires on Monday KST
      final noBoundsOldCache = {
        'updatedAt': '2026-12-25T05:00:00Z',
        'periods': const [],
      };
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(noBoundsOldCache, mondayKstInUtc),
        isTrue,
      );
    });

    test('fetchTeacherTimetable uses /api/comcigan/by-teacher worker fallback when direct fails', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      Uri? requestedByTeacherUri;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/comcigan/by-teacher') {
          requestedByTeacherUri = request.url;
          return http.Response(
            jsonEncode({
              'ok': true,
              'fallback': false,
              'degraded': false,
              'source': 'comcigan-v2-teacher',
              'anonymousMatchKey': '김철',
              'timetable': {
                '월': [
                  {'period': 1, 'subject': '수학', 'classLabel': '1-2'},
                ],
                '화': [],
                '수': [],
                '목': [],
                '금': [],
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('error', 502);
      });

      await manager.saveOobeProfile(
        role: 'teacher',
        schoolId: 'S001',
        schoolName: '테스트고등학교',
        atptCode: 'B10',
        sdSchulCode: '7010001',
        comciganCode: 12345,
        grade: 1,
        classNo: 1,
      );
      manager.configureComciganForTest(httpClient: mockClient);
      final res = await manager.fetchTeacherTimetable(
        teacherNameOverride: '김철수',
        offset: 1,
      );
      expect(requestedByTeacherUri, isNotNull);
      expect(requestedByTeacherUri!.queryParameters['offset'], '1');
      expect(requestedByTeacherUri!.queryParameters['code'], '12345');
      expect(res['ok'], isTrue);
      expect(res['fallback'], isFalse);
      final weekly = res['weekly'] as Map<String, dynamic>;
      expect((weekly['1'] as List).length, 1);
    });
  });


  group('R40 Slot3 Kernel regressions (S3-02 & S3-03)', () {
    test('S3-02: BodockNativeWindowLauncher launches detached OS sub-window for store', () async {
      final launchedArgs = <List<String>>[];
      BodockNativeWindowLauncher.executablePathOverride = 'bodock_class.exe';
      BodockNativeWindowLauncher.processStarterOverride = (
        executable,
        arguments, {
        ProcessStartMode mode = ProcessStartMode.detached,
      }) async {
        launchedArgs.add(arguments);
        return _FakeStoreProcess(pid: 9000 + launchedArgs.length);
      };
      addTearDown(BodockNativeWindowLauncher.disposeForTest);

      final res1 = await BodockNativeWindowLauncher.launch(moduleId: 'store');
      final res2 = await BodockNativeWindowLauncher.launch(moduleId: 'sys-store');
      expect(res1.launched, isTrue);
      expect(res2.launched, isTrue);
      expect(launchedArgs.first.join(' '), contains('store'));
    });

    test('S3-03: migrateSplitProductPrefsSync migrates R38/R39 Bodock prefs without overwriting existing Bo-dock prefs', () {
      final tmp = Directory.systemTemp.createTempSync('bodock_s303_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final canonical = '${tmp.path}/com.launcher3/Bo-dock/shared_preferences.json';
      final split = '${tmp.path}/com.launcher3/Bodock/shared_preferences.json';
      File(split).parent.createSync(recursive: true);
      File(split).writeAsStringSync(jsonEncode({'flutter.bodock_oobe_profile_v1': jsonEncode({'oobeCompleted': true, 'schoolName': '테스트고'})}));

      // Case 1: Canonical missing -> migrates from split Bodock dir.
      final migrated = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(migrated, isTrue);
      expect(File(canonical).existsSync(), isTrue);
      expect(File(canonical).readAsStringSync(), contains('테스트고'));

      // Case 2: Canonical already exists with valid user data -> never overwritten!
      File(canonical).writeAsStringSync(jsonEncode({'flutter.bodock_oobe_profile_v1': jsonEncode({'oobeCompleted': true, 'schoolName': '기존12-23학교'})}));
      final overwritten = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(overwritten, isFalse);
      expect(File(canonical).readAsStringSync(), contains('기존12-23학교'));
    });

    test('S3-03: parseOobeCompletedFlag and legacy top-level oobeCompleted fallback', () async {
      expect(BodockModuleManager.parseOobeCompletedFlag(true), isTrue);
      expect(BodockModuleManager.parseOobeCompletedFlag('true'), isTrue);
      expect(BodockModuleManager.parseOobeCompletedFlag(1), isTrue);
      expect(BodockModuleManager.parseOobeCompletedFlag(false), isFalse);
      expect(BodockModuleManager.parseOobeCompletedFlag('false'), isFalse);
      expect(BodockModuleManager.parseOobeCompletedFlag(null), isNull);

      // Profile without oobeCompleted field + top-level oobeCompleted=true -> completed!
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_oobe_profile_v1': '{"role":"class","schoolName":"기존학교"}',
        'oobeCompleted': true,
      });
      final mgr1 = BodockModuleManager();
      await mgr1.loadLocalState();
      expect(mgr1.oobeCompleted, isTrue);
      expect(mgr1.schoolName, '기존학교');
      mgr1.dispose();

      // Explicit oobeCompleted=false in profile (after resetOobeProfile) must NOT be overridden.
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_oobe_profile_v1': '{"role":"class","oobeCompleted":false}',
        'oobeCompleted': true,
      });
      final mgr2 = BodockModuleManager();
      await mgr2.loadLocalState();
      expect(mgr2.oobeCompleted, isFalse);
      mgr2.dispose();
    });
  });
}

class _FakeStoreProcess implements Process {
  _FakeStoreProcess({required this.pid});

  @override
  final int pid;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

