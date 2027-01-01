import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineModuleManager extends BodockModuleManager {
  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    throw Exception('simulated offline sysmod registry');
  }
}

Uint8List _encodeZip(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final data = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _buildCodockWebBdmBytes({
  String id = 'codock_local_demo',
  String name = 'Codock Local Demo',
  String version = '1.2.3',
}) {
  return _encodeZip({
    'manifest.json': jsonEncode({
      'id': id,
      'name': name,
      'version': version,
      'tier': 'third',
      'format': 'web.BDM',
      'entry': 'index.html',
    }),
    'index.html': '''<!DOCTYPE html>
<html lang="ko">
<head>
  <meta charset="UTF-8">
  <link rel="stylesheet" href="./styles.css">
  <link href="./assets/extra.css?v=1#top" rel="stylesheet">
  <link rel="stylesheet" href="https://cdn.example.com/external.css">
</head>
<body>
  <div id="app">Codock Export App</div>
  <script src="./app.js"></script>
  <script type="module" src="./assets/helper.js?v=2"></script>
  <script src="https://cdn.example.com/external.js"></script>
</body>
</html>''',
    'styles.css': '.codock-root { background: #223344; color: #ffffff; }',
    'assets/extra.css': '.extra-badge { border-radius: 8px; }',
    'app.js': 'window.__codockLocalReady = "ok";',
    'assets/helper.js': 'export const helperVersion = 2;',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  group('extractInlineHtmlFromWebBdmBytes', () {
    test('inlines root-relative ./styles.css, ./app.js, ./assets/* and preserves external URLs', () {
      final zipBytes = _buildCodockWebBdmBytes();
      final html = BodockModuleManager.extractInlineHtmlFromWebBdmBytes(zipBytes);

      expect(html, isNotNull);
      expect(html, contains('<style>\n.codock-root { background: #223344; color: #ffffff; }\n</style>'));
      expect(html, contains('<style>\n.extra-badge { border-radius: 8px; }\n</style>'));
      expect(html, contains('<script>\nwindow.__codockLocalReady = "ok";\n</script>'));
      expect(html, contains('<script type="module">\nexport const helperVersion = 2;\n</script>'));

      // Local tags replaced, external CDN links untouched
      expect(html, isNot(contains('href="./styles.css"')));
      expect(html, isNot(contains('src="./app.js"')));
      expect(html, contains('href="https://cdn.example.com/external.css"'));
      expect(html, contains('src="https://cdn.example.com/external.js"'));
    });

    test('inlines bare sibling paths and nested folder index.html assets', () {
      final zipBytes = _encodeZip({
        'my-app/index.html': '''<!DOCTYPE html>
<html>
<head>
  <link href="styles.css" rel="stylesheet">
</head>
<body>
  <script src="app.js"></script>
</body>
</html>''',
        'my-app/styles.css': 'body { margin: 0; /* </style> */ }',
        'my-app/app.js': 'const tag = "</script>";',
      });

      final html = BodockModuleManager.extractInlineHtmlFromWebBdmBytes(zipBytes);
      expect(html, isNotNull);
      expect(html, contains('body { margin: 0; /* <\\/style> */ }'));
      expect(html, contains('const tag = "<\\/script>";'));
    });
  });

  group('installThirdPartyFromBytes & Bo-dock 모듈 registration/launch', () {
    late Directory tmpDir;
    late Directory supportDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    late _OfflineModuleManager manager;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_web_bdm_bytes_');
      supportDir = await Directory.systemTemp.createTemp('bodock_web_bdm_sup_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return supportDir.path;
      });
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = _OfflineModuleManager()..attachEvcRuntime(evcRuntime);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
      if (await supportDir.exists()) {
        await supportDir.delete(recursive: true);
      }
    });

    test('installs .web.BDM bytes, inlines ./styles.css & ./app.js, and registers in Bo-dock 모듈', () async {
      final bytes = _buildCodockWebBdmBytes();
      final installed = await manager.installThirdPartyFromBytes(
        bytes,
        fileName: 'codock_local_demo.web.BDM',
      );

      expect(installed.id, 'codock_local_demo');
      expect(installed.name, 'Codock Local Demo');
      expect(installed.version, '1.2.3');
      expect(installed.isThirdParty, isTrue);
      expect(installed.format, 'web.BDM');

      // Appears in Bo-dock 모듈 drawer list & findModuleById
      expect(
        manager.installedAppsForCurrentRole.any((m) => m.id == 'codock_local_demo'),
        isTrue,
      );
      expect(manager.findModuleById('codock_local_demo')?.name, 'Codock Local Demo');

      // Staged in web tier slot with inlined CSS & JS
      final rec = abStore.getRecord('codock_local_demo');
      expect(rec, isNotNull);
      expect(BodockModKind.fromTier(rec!.tier), BodockModKind.web);

      final raw = await abStore.readActiveBytecode(
        'codock_local_demo',
        masterKey: evcRuntime.masterKey,
      );
      expect(raw, isNotNull);
      final payload = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      final html = payload['html'] as String?;
      expect(html, isNotNull);
      expect(html, contains('<style>\n.codock-root { background: #223344; color: #ffffff; }\n</style>'));
      expect(html, contains('<script>\nwindow.__codockLocalReady = "ok";\n</script>'));
    });

    test('rejects empty bytes and zip-slip entries', () async {
      await expectLater(
        manager.installThirdPartyFromBytes(const <int>[]),
        throwsA(isA<FormatException>()),
      );

      final evilZip = _encodeZip({
        'manifest.json': jsonEncode({'id': 'evil', 'name': 'Evil', 'version': '1.0.0'}),
        '../escape.txt': 'bad',
      });
      await expectLater(
        manager.installThirdPartyFromBytes(evilZip, fileName: 'evil.web.BDM'),
        throwsA(isA<StateError>()),
      );
    });

    testWidgets('launches installed .web.BDM in BodockModuleView with inlined CSS & JS', (tester) async {
      final bytes = _buildCodockWebBdmBytes();
      final installed = await tester.runAsync(
        () => manager.installThirdPartyFromBytes(
          bytes,
          fileName: 'codock_local_demo.web.BDM',
        ),
      );
      expect(installed, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: installed!,
              hideHeader: true,
            ),
          ),
        ),
      );

      for (var i = 0; i < 10; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        if (find.byType(BodockNativeWebView).evaluate().isNotEmpty) break;
      }
      await tester.pump();

      final webViewFinder = find.byType(BodockNativeWebView);
      expect(webViewFinder, findsOneWidget);
      final webView = tester.widget<BodockNativeWebView>(webViewFinder);
      expect(webView.initialHtml, contains('Codock Export App'));
      expect(webView.initialHtml, contains('.codock-root { background: #223344; color: #ffffff; }'));
      expect(webView.initialHtml, contains('window.__codockLocalReady = "ok";'));
    });
  });

  group('BodockStoreView third-party local file picker dialog', () {
    late Directory tmpDir;
    late Directory supportDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    late _OfflineModuleManager manager;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_store_dialog_');
      supportDir = await Directory.systemTemp.createTemp('bodock_store_sup_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return supportDir.path;
      });
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = _OfflineModuleManager()..attachEvcRuntime(evcRuntime);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
      if (await supportDir.exists()) {
        await supportDir.delete(recursive: true);
      }
    });

    testWidgets('picks local .web.BDM file via file picker button and installs module', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final bytes = _buildCodockWebBdmBytes(
        id: 'codock_dialog_app',
        name: 'Codock Dialog App',
      );
      BodockModuleManifest? callbackInstalled;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onPickLocalFile: () async => BodockPickedFile(
                name: 'codock_dialog_app.web.BDM',
                bytes: bytes,
              ),
              onModuleInstalled: (mod) async {
                callbackInstalled = mod;
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Open third-party install dialog
      await tester.tap(find.text('서드파티 설치'));
      await tester.pumpAndSettle();

      expect(find.text('서드파티 모듈 설치'), findsOneWidget);

      // Switch to local file mode
      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await tester.pumpAndSettle();

      final pickButton = find.byKey(const Key('bodock_thirdparty_pick_file_button'));
      expect(pickButton, findsOneWidget);
      expect(find.text('파일 선택'), findsOneWidget);

      // Validation error when submitting without picking a file
      await tester.tap(find.text('설치').last);
      await tester.pumpAndSettle();
      expect(find.text('설치할 .web.BDM 또는 .BDM 파일을 선택해 주세요.'), findsOneWidget);

      // Pick local file
      await tester.tap(pickButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('codock_dialog_app.web.BDM'), findsOneWidget);
      expect(find.text('파일 변경'), findsOneWidget);

      // Submit install inside runAsync and wait deterministically for real
      // disk/prefs I/O to complete before pumpAndSettle (avoids 100ms CI race).
      await tester.runAsync(() async {
        await tester.tap(find.text('설치').last);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (callbackInstalled == null && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pumpAndSettle();

      expect(callbackInstalled, isNotNull);
      expect(callbackInstalled!.id, 'codock_dialog_app');
      expect(
        manager.installedAppsForCurrentRole.any((m) => m.id == 'codock_dialog_app'),
        isTrue,
      );
    });
  });
}
