import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _validWebBdm({
  String id = 'recovery-demo-web',
  String name = 'Recovery Demo Web',
}) {
  return _zipBytes({
    'manifest.json': utf8.encode(jsonEncode({
      'id': id,
      'name': name,
      'version': '1.0.0',
      'tier': 'third',
      'format': 'web.BDM',
    })),
    'index.html': utf8.encode(
      '<!doctype html><html><head></head><body><p>OK</p></body></html>',
    ),
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('bodockSanitizeDiagnosticSource strips query strings, fragments, and userinfo', () {
    expect(
      bodockSanitizeDiagnosticSource(
        'https://user:secret@cdn.example.com:8443/mods/demo.web.BDM?token=abc#sec',
      ),
      'https://cdn.example.com:8443/mods/demo.web.BDM',
    );
    expect(
      bodockSanitizeDiagnosticSource(r'C:\Users\teacher\demo.flutter.BDM'),
      r'C:\Users\teacher\demo.flutter.BDM',
    );
  });

  test('bodockBuildStandaloneFilePickerCommand strips shell metacharacters from dialog title', () {
    final win = bodockBuildStandaloneFilePickerCommand(
      operatingSystem: 'windows',
      dialogTitle: 'Open \$(calc); `whoami` | "BDM"',
    );
    expect(win, isNotNull);
    final psScript = win!.$2.last;
    expect(psScript, isNot(contains('whoami`')));
    expect(psScript, isNot(contains('\$(calc)')));
  });

  testWidgets(
    'BodockStandaloneApp shows structured error + recovery + copy diagnostics for ZIP missing manifest.json',
    (tester) async {
      var pickCalled = false;
      var homeCalled = false;
      String? copiedReport;

      final noManifestZip = _zipBytes({
        'readme.txt': utf8.encode('not a valid BDM'),
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            noManifestZip,
            fileName: 'broken.web.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onSelectAnotherBdm: () => pickCalled = true,
          onReturnHome: () => homeCalled = true,
          onCopyDiagnostics: (report) async => copiedReport = report,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);
      expect(
        find.text('BDM 매니페스트(manifest.json)를 읽을 수 없습니다'),
        findsOneWidget,
      );
      expect(
        find.text(BodockBdmPackageErrorCodes.missingManifest),
        findsOneWidget,
      );
      expect(find.byKey(const Key('bodock_standalone_retry_button')), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_standalone_error_pick_bdm_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('bodock_standalone_copy_diagnostics_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('bodock_standalone_back_home_button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('bodock_standalone_copy_diagnostics_button')),
      );
      await tester.pumpAndSettle();
      expect(copiedReport, contains('=== Bo-dock Standalone Diagnostics ==='));
      expect(copiedReport, contains(BodockBdmPackageErrorCodes.missingManifest));
      expect(copiedReport, contains('Source: broken.web.BDM'));

      await tester.tap(
        find.byKey(const Key('bodock_standalone_error_pick_bdm_button')),
      );
      await tester.tap(
        find.byKey(const Key('bodock_standalone_back_home_button')),
      );
      expect(pickCalled, isTrue);
      expect(homeCalled, isTrue);
    },
  );

  testWidgets(
    'BodockStandaloneApp shows launcher guidance for unsupported system module',
    (tester) async {
      final systemZip = _zipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'board-sys',
          'name': 'Board System',
          'version': '1.0.0',
          'tier': 'first',
          'kind': 'system',
          'format': 'web.BDM',
          'standalone': false,
        })),
        'index.html': utf8.encode('<html><body>sys</body></html>'),
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            systemZip,
            fileName: 'board-sys.web.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);
      expect(find.text('Standalone 단독 실행이 지원되지 않는 모듈입니다'), findsOneWidget);
      expect(find.text('E_STANDALONE_UNSUPPORTED'), findsOneWidget);
    },
  );

  testWidgets(
    'BodockStandaloneApp surfaces EVC render diagnostics for invalid .flutter.BDM bytecode',
    (tester) async {
      final badEvcZip = _zipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'bad-flutter-mod',
          'name': 'Bad Flutter Mod',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'flutter.BDM',
        })),
        'module.evc': <int>[0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01],
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            badEvcZip,
            fileName: 'bad-flutter-mod.flutter.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);
      expect(find.text('Flutter 모듈(bad-flutter-mod)을 실행할 수 없습니다'), findsOneWidget);
      expect(find.text('E_FLUTTER_EVC_RENDER_FAILED'), findsOneWidget);
    },
  );

  testWidgets(
    'BodockStandaloneApp maps missing local BDM file to E_BDM_FILE_NOT_FOUND in Korean',
    (tester) async {
      await tester.pumpWidget(
        const BodockStandaloneApp(
          source: BodockStandaloneBdmSource.file('/nonexistent/path/missing.web.BDM'),
          hostConfig: BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('BDM 파일을 찾을 수 없습니다'), findsOneWidget);
      expect(find.text('E_BDM_FILE_NOT_FOUND'), findsOneWidget);
    },
  );

  testWidgets(
    'BodockStandaloneApp loading cancel button aborts in-flight load cleanly',
    (tester) async {
      final completer = Completer<Uint8List>();

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.url(
            'https://cdn.example.com/slow.web.BDM',
            urlLoader: (uri) => completer.future,
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onOpenWebView: (html, url, moduleId) => Text('mounted:$moduleId'),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('bodock_standalone_loading_view')), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_standalone_cancel_loading_button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('bodock_standalone_cancel_loading_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('모듈 로딩이 취소되었습니다'), findsOneWidget);
      expect(find.text('E_BDM_LOAD_CANCELLED'), findsOneWidget);

      // Late completion after cancel must not mount the stale module.
      completer.complete(_validWebBdm());
      await tester.pumpAndSettle();
      expect(find.text('mounted:recovery-demo-web'), findsNothing);
      expect(find.text('E_BDM_LOAD_CANCELLED'), findsOneWidget);
    },
  );

  testWidgets(
    'BodockStandaloneApp retry button recovers after transient remote fetch failure and shows Web badge',
    (tester) async {
      var attempts = 0;
      var homeTapped = false;

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.url(
            'https://cdn.example.com/recovery-demo-web.web.BDM',
            urlLoader: (uri) async {
              attempts++;
              if (attempts == 1) {
                throw const BodockBdmPackageException(
                  code: BodockBdmPackageErrorCodes.fetchFailed,
                  message: 'Temporary 503',
                );
              }
              return _validWebBdm();
            },
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onOpenWebView: (html, url, moduleId) => Text('recovered:$moduleId'),
          onReturnHome: () => homeTapped = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(attempts, 1);
      expect(find.text('원격 BDM 파일을 내려받지 못했습니다'), findsOneWidget);
      expect(find.text(BodockBdmPackageErrorCodes.fetchFailed), findsOneWidget);

      await tester.tap(find.byKey(const Key('bodock_standalone_retry_button')));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.text('recovered:recovery-demo-web'), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_standalone_mod_kind_badge')),
        findsOneWidget,
      );
      expect(find.text('Web'), findsOneWidget);

      await tester.tap(find.byKey(const Key('bodock_standalone_home_button')));
      expect(homeTapped, isTrue);
    },
  );

  testWidgets(
    'BodockStandaloneApp module info dialog shows sanitized metadata and reload button re-mounts',
    (tester) async {
      var loadCount = 0;
      String? copiedReport;

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.url(
            'https://cdn.example.com/mods/info-demo.web.BDM?token=secret123',
            urlLoader: (uri) async {
              loadCount++;
              return _validWebBdm(id: 'info-demo', name: 'Info Demo');
            },
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onOpenWebView: (html, url, moduleId) => Text('info-mounted:$moduleId:$loadCount'),
          onCopyDiagnostics: (report) async => copiedReport = report,
        ),
      );
      await tester.pumpAndSettle();

      expect(loadCount, 1);
      expect(find.text('info-mounted:info-demo:1'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('bodock_standalone_module_info_button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('bodock_standalone_module_info_dialog')),
        findsOneWidget,
      );
      expect(find.text('info-demo'), findsOneWidget);
      expect(find.text('https://cdn.example.com/mods/info-demo.web.BDM'), findsOneWidget);
      expect(find.textContaining('secret123'), findsNothing);

      await tester.tap(
        find.byKey(const Key('bodock_standalone_info_copy_diagnostics_button')),
      );
      await tester.pumpAndSettle();
      expect(copiedReport, contains('ErrorCode: INFO_RUNNING'));
      expect(copiedReport, isNot(contains('secret123')));

      await tester.tap(find.byKey(const Key('bodock_standalone_reload_button')));
      await tester.pumpAndSettle();
      expect(loadCount, 2);
      expect(find.text('info-mounted:info-demo:2'), findsOneWidget);
    },
  );

  test('bodockBuildStandaloneFilePickerCommand brings Windows/macOS/Linux dialogs to foreground', () {
    final win = bodockBuildStandaloneFilePickerCommand(
      operatingSystem: 'windows',
      dialogTitle: 'BDM 파일 선택',
    );
    expect(win, isNotNull);
    final ps = win!.$2.last;
    expect(ps, contains(r'$owner.TopMost = $true'));
    expect(ps, contains(r'$owner.Activate()'));
    expect(ps, contains(r'$d.ShowDialog($owner)'));
    expect(ps, contains(r'$owner.Dispose()'));

    final mac = bodockBuildStandaloneFilePickerCommand(
      operatingSystem: 'macos',
      dialogTitle: 'BDM 파일 선택',
    );
    expect(mac, isNotNull);
    expect(mac!.$2.join(' '), contains('activate'));

    final linux = bodockBuildStandaloneFilePickerCommand(
      operatingSystem: 'linux',
      dialogTitle: 'BDM 파일 선택',
    );
    expect(linux, isNotNull);
    expect(linux!.$2, contains('--modal'));
  });

  testWidgets(
    'BodockStandaloneApp does NOT invoke onMounted when .flutter.BDM fails EVC build',
    (tester) async {
      var mountedCalls = 0;
      final badEvcZip = _zipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'bad-evc-no-recent',
          'name': 'Bad EVC No Recent',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'flutter.BDM',
        })),
        'module.evc': <int>[0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01],
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            badEvcZip,
            fileName: 'bad-evc-no-recent.flutter.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onMounted: (_) => mountedCalls++,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);
      expect(mountedCalls, 0);
    },
  );

  testWidgets(
    'Sp10 regression: E_BDM_UNSAFE_ENTRY_PATH error view "시작 화면으로" button invokes onReturnHome',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1120, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var returnHomeCalls = 0;
      final unsafeZip = _zipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'unsafe-zip-test',
          'name': 'Unsafe ZIP Test',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>Test</body></html>'),
        '../evil.txt': utf8.encode('traversal'),
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            unsafeZip,
            fileName: 'unsafe-zip-test.web.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onSelectAnotherBdm: () {},
          onReturnHome: () => returnHomeCalls++,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);
      expect(find.text('E_BDM_UNSAFE_ENTRY_PATH'), findsOneWidget);
      expect(find.text('안전하지 않은 경로가 포함된 BDM 패키지입니다'), findsOneWidget);

      final backHomeBtn = find.byKey(const Key('bodock_standalone_back_home_button'));
      expect(backHomeBtn, findsOneWidget);
      await tester.tap(find.text('시작 화면으로'));
      await tester.pumpAndSettle();
      expect(returnHomeCalls, 1);

      // Top-left home icon continues to invoke onReturnHome as well.
      await tester.tap(find.byKey(const Key('bodock_standalone_home_button')));
      await tester.pumpAndSettle();
      expect(returnHomeCalls, 2);
    },
  );
}
