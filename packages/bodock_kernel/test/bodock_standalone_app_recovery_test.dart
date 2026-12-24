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

  testWidgets(
    'BodockStandaloneApp shows structured error + recovery buttons for ZIP missing manifest.json',
    (tester) async {
      var pickCalled = false;
      var homeCalled = false;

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
        find.byKey(const Key('bodock_standalone_back_home_button')),
        findsOneWidget,
      );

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
}
