@Timeout(Duration(seconds: 45))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R39-01: BodockModuleManager serialization, SemVer & sub-window read-only', () {
    test('isNewerVersion handles prerelease numeric ordering, case-insensitivity, multi-digit, v-prefix & build metadata', () {
      // SemVer 2.0.0 §11.4 numeric prerelease identifiers
      expect(BodockModuleManager.isNewerVersion('1.0.0-rc.10', '1.0.0-rc.2'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0-rc.2', '1.0.0-rc.10'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0-beta.10', '1.0.0-beta.2'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0-Beta', '1.0.0-alpha'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0-alpha', '1.0.0-Beta'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0-rc.10'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0-rc.10', '1.0.0'), isFalse);

      // Multi-digit, short form, v-prefix, whitespace, identical, empty/non-numeric
      expect(BodockModuleManager.isNewerVersion('2.10.0', '2.9.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion(' v2.0.0 ', 'V1.9.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0+2', '1.0.0+1'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0+2', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0+2'), isFalse);
      expect(BodockModuleManager.isNewerVersion('', '0.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('abc', '0.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('0.0.1', 'abc'), isTrue);
    });

    test('loadLocalStateForSubWindow never removes stale timetable cache from global prefs', () async {
      final staleCache = jsonEncode({
        'weekFromYmd': '20200101',
        'weekToYmd': '20200105',
        'rows': const [
          {'period': 1, 'subject': '국어'},
        ],
      });
      SharedPreferences.setMockInitialValues({
        'bodock_cache_today_timetable_v1': staleCache,
      });

      final subManager = BodockModuleManager();
      await subManager.loadLocalStateForSubWindow(roleOverride: 'class');

      // In-memory cache is cleared because it is week-stale,
      // but global SharedPreferences must remain completely untouched.
      expect(subManager.cachedTodayTimetable, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bodock_cache_today_timetable_v1'), equals(staleCache));
    });

    test('disposed manager does not overwrite prefs on late persist calls', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await manager.loadLocalState();
      manager.dispose();

      final prefs = await SharedPreferences.getInstance();
      const sentinel = '[{"id":"sentinel-mod","name":"Sentinel","version":"9.9.9","layer":"secondmod"}]';
      await prefs.setString('bodock_installed_modules_v1', sentinel);

      // Even if a late caller triggers ensureCoreSystemServicesRegistered on a disposed manager,
      // _persistInstalled must not overwrite the sentinel in prefs.
      manager.ensureCoreSystemServicesRegistered();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prefs.getString('bodock_installed_modules_v1'), equals(sentinel));
    });
  });

  group('BDK-R39-03: BDM HTML sniffing, size limits, diagnostics & dialog tab reset', () {
    test('diagnoseBdmInstallError covers HandshakeException, case-insensitive HTML/SHA/BDEC & ZIP preflight errors', () {
      expect(
        diagnoseBdmInstallError(const HandshakeException('CERTIFICATE_VERIFY_FAILED')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(const TlsException('TLS handshake failed')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(const HttpException('unexpected Content-Type: Text/HTML; charset=utf-8')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(const FormatException('<!DOCTYPE html><html><body>Login</body></html>')).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
      expect(
        diagnoseBdmInstallError(const FormatException('sha256: abcd mismatch')).kind,
        BodockBdmErrorKind.shaMismatch,
      );
      expect(
        diagnoseBdmInstallError(const FormatException('invalid bdec header')).kind,
        BodockBdmErrorKind.bdecHeader,
      );

      for (final msg in const [
        'ZIP symlink entry rejected: link.html',
        'ZIP compression ratio limit exceeded',
        'ZIP uncompressed size limit exceeded',
        'Nested archive entry rejected in ZIP: inner.zip',
        'Truncated ZIP Central Directory entry',
        'Duplicate ZIP entry name rejected: index.html',
        'Encrypted ZIP entries are not supported',
        '패키지 파일 크기가 허용 한도(64MB)를 초과했습니다 (65.0MB).',
      ]) {
        expect(
          diagnoseBdmInstallError(FormatException(msg)).kind,
          BodockBdmErrorKind.invalidZip,
          reason: 'Expected invalidZip for: $msg',
        );
      }
    });

    test('installThirdPartyFromBytes rejects BOM HTML bytes and diagnoses as networkOrHttp', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      final htmlBytes = Uint8List.fromList([
        0xEF, 0xBB, 0xBF,
        ...utf8.encode('  <!DOCTYPE HTML><html><body>Login required</body></html>'),
      ]);

      Object? caught;
      try {
        await manager.installThirdPartyFromBytes(htmlBytes, fileName: 'login.web.BDM');
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<FormatException>());
      expect(
        diagnoseBdmInstallError(caught!).kind,
        BodockBdmErrorKind.networkOrHttp,
      );
    });

    testWidgets('installThirdPartyFromUrl rejects HTTP 200 HTML without content-type header on both .web.BDM and .json', (tester) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final manager = BodockModuleManager();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async => server.close(force: true));

        server.listen((req) async {
          req.response.statusCode = 200;
          req.response.headers.removeAll(HttpHeaders.contentTypeHeader);
          if (req.uri.path.endsWith('with-header.web.BDM')) {
            req.response.headers.set('Content-Type', 'Text/HTML; charset=utf-8');
          }
          req.response.add(utf8.encode('<!DOCTYPE html><html><body>Portal Login</body></html>'));
          await req.response.close();
        });

        final base = 'http://${server.address.address}:${server.port}';
        for (final path in const ['/app.web.BDM', '/manifest.json', '/with-header.web.BDM']) {
          Object? caught;
          try {
            await manager.installThirdPartyFromUrl('$base$path');
          } catch (e) {
            caught = e;
          }
          expect(caught, isNotNull, reason: 'Expected HTML rejection for $path');
          expect(
            diagnoseBdmInstallError(caught!).kind,
            BodockBdmErrorKind.networkOrHttp,
            reason: 'Expected networkOrHttp diagnosis for $path, got $caught',
          );
        }
      });
    });

    testWidgets('switching tabs clears stale bodock_thirdparty_error_card so validation _dialogError is visible', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onPickLocalFile: () async => BodockPickedFile(
                name: 'bad.web.BDM',
                bytes: Uint8List.fromList(utf8.encode('<!DOCTYPE html><html></html>')),
              ),
            ),
          ),
        ),
      );
      await _pumpBounded(tester, ticks: 6);

      await tester.tap(find.text('서드파티 설치').first);
      await _pumpBounded(tester, ticks: 6);

      // Switch to file tab, pick HTML file, submit -> error card appears.
      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await _pumpBounded(tester, ticks: 4);
      await tester.tap(find.text('파일 선택'));
      await _pumpBounded(tester, ticks: 4);
      await tester.tap(find.widgetWithText(FilledButton, '설치'));
      await _pumpBounded(tester, ticks: 10);

      expect(find.byKey(const Key('bodock_thirdparty_error_card')), findsOneWidget);

      // Switch back to URL tab -> stale diagnostic card MUST be cleared.
      await tester.tap(find.text('URL 설치'));
      await _pumpBounded(tester, ticks: 4);
      expect(find.byKey(const Key('bodock_thirdparty_error_card')), findsNothing);

      // Submit empty URL -> validation _dialogError MUST be visible (not shadowed).
      await tester.tap(find.widgetWithText(FilledButton, '설치'));
      await _pumpBounded(tester, ticks: 4);
      expect(find.textContaining('URL을 입력해 주세요'), findsOneWidget);

      manager.dispose();
    });
  });
}
