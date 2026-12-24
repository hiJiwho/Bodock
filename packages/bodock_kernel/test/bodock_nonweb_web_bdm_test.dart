import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _MockZipHttpClient extends http.BaseClient {
  _MockZipHttpClient(this.bytes);

  final Uint8List bytes;
  int requestCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: {'content-type': 'application/octet-stream'},
      request: request,
    );
  }
}

class _SpyModuleManager extends BodockModuleManager {
  int autoInstallCalls = 0;

  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    autoInstallCalls++;
    throw Exception('simulated offline sysmod registry failure');
  }
}

Uint8List _buildPlainZipWebBdm() {
  final archive = Archive();
  final files = <String, String>{
    'manifest.json': jsonEncode({
      'id': 'sample-web-app',
      'name': 'Sample Web App',
      'version': '0.5.1',
      'tier': 'third',
      'format': 'web.BDM',
      'entry': 'index.html',
    }),
    'index.html': '''<!DOCTYPE html>
<html>
<head>
  <link rel="stylesheet" href="assets/style.css">
</head>
<body>
  <div id="root">Sample Web App Ready</div>
  <script type="module" src="assets/app.js"></script>
</body>
</html>''',
    'assets/style.css': 'body { color: #123456; }',
    'assets/app.js': 'window.__sampleWebReady = true;',
  };
  for (final entry in files.entries) {
    final data = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('Non-Web third-party plain-zip .web.BDM install & execution staging', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    late _SpyModuleManager manager;
    late Uint8List zipBytes;
    late String zipSha256;
    late BodockModuleManifest sampleWebManifest;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_nonweb_webbdm_');
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = _SpyModuleManager()..attachEvcRuntime(evcRuntime);

      zipBytes = _buildPlainZipWebBdm();
      zipSha256 = BodockModuleCrypto.sha256Hex(zipBytes);
      sampleWebManifest = BodockModuleManifest(
        id: 'sample-web-app',
        name: 'Sample Web App',
        version: '0.5.1',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        url: 'https://example.com/third/sample-web-app.web.BDM',
        sha256: zipSha256,
        entry: 'index.html',
      );
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('installModule stages inlined HTML JSON into web tier slot on non-Web', () async {
      final client = _MockZipHttpClient(zipBytes);
      manager.configureModuleHttpClientForTest(client);

      await manager.installModule(sampleWebManifest);

      final resolvedId = evcRuntime.resolveInstalledModuleId('sample-web-app');
      expect(resolvedId, 'sample-web-app');

      final rec = abStore.getRecord('sample-web-app');
      expect(rec, isNotNull);
      expect(rec!.enabled, isTrue);
      expect(BodockModKind.fromTier(rec.tier), BodockModKind.web);
      expect(rec.activeVersion, '0.5.1');

      final raw = await abStore.readActiveBytecode(
        'sample-web-app',
        masterKey: evcRuntime.masterKey,
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      expect(decoded['id'], 'sample-web-app');
      expect(decoded['version'], '0.5.1');
      final html = decoded['html'] as String?;
      expect(html, isNotNull);
      expect(html, contains('Sample Web App Ready'));
      expect(html, contains('<style>\nbody { color: #123456; }\n</style>'));
      expect(html, contains('<script type="module">\nwindow.__sampleWebReady = true;\n</script>'));
    });

    test('ensureBdmStagedForExecution stages plain-zip .web.BDM on non-Web when slot is empty', () async {
      final client = _MockZipHttpClient(zipBytes);
      manager.configureModuleHttpClientForTest(client);

      expect(evcRuntime.resolveInstalledModuleId('sample-web-app'), isNull);

      final staged = await manager.ensureBdmStagedForExecution(sampleWebManifest);
      expect(staged, isTrue);
      expect(client.requestCount, 1);
      expect(evcRuntime.resolveInstalledModuleId('sample-web-app'), 'sample-web-app');

      final raw = await abStore.readActiveBytecode(
        'sample-web-app',
        masterKey: evcRuntime.masterKey,
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      expect(decoded['html'], contains('Sample Web App Ready'));
    });

    testWidgets(
      'BodockModuleView attempts required sysmod install once and falls back to BodockNativeWebView when webview host is missing',
      (tester) async {
        final client = _MockZipHttpClient(zipBytes);
        manager.configureModuleHttpClientForTest(client);

        await tester.runAsync(() => manager.installModule(sampleWebManifest));
        expect(evcRuntime.resolveInstalledModuleId('webview'), isNull);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: sampleWebManifest,
                hideHeader: true,
              ),
            ),
          ),
        );
        for (var i = 0; i < 50; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          if (manager.autoInstallCalls >= 1 &&
              find.byType(BodockNativeWebView).evaluate().isNotEmpty) {
            break;
          }
        }
        await tester.pump();

        expect(manager.autoInstallCalls, 1);
        expect(
          find.textContaining('BDM 패키지가 설치되어 있지 않습니다'),
          findsNothing,
        );
        expect(
          find.textContaining('webview.sys.BDM 시스템 모듈이 설치되어 있지 않습니다'),
          findsNothing,
        );
        final webViewFinder = find.byType(BodockNativeWebView);
        expect(webViewFinder, findsOneWidget);
        final webView = tester.widget<BodockNativeWebView>(webViewFinder);
        expect(webView.initialHtml, contains('Sample Web App Ready'));

        // Re-opening on the same manager must NOT call installRequiredSystemModules again.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                key: const ValueKey('second_open'),
                manager: manager,
                module: sampleWebManifest,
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

        expect(manager.autoInstallCalls, 1);
        expect(find.byType(BodockNativeWebView), findsOneWidget);
      },
    );

    testWidgets(
      'BodockModuleView triggers non-Web on-demand staging when web.BDM slot is missing',
      (tester) async {
        final client = _MockZipHttpClient(zipBytes);
        manager.configureModuleHttpClientForTest(client);

        expect(evcRuntime.resolveInstalledModuleId('sample-web-app'), isNull);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: sampleWebManifest,
                hideHeader: true,
              ),
            ),
          ),
        );
        for (var i = 0; i < 50; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          if (manager.autoInstallCalls >= 1 &&
              evcRuntime.resolveInstalledModuleId('sample-web-app') != null &&
              find.byType(BodockNativeWebView).evaluate().isNotEmpty) {
            break;
          }
        }
        await tester.pump();

        expect(client.requestCount, 1);
        expect(evcRuntime.resolveInstalledModuleId('sample-web-app'), 'sample-web-app');
        expect(manager.autoInstallCalls, 1);
        expect(
          find.textContaining('BDM 패키지가 설치되어 있지 않습니다'),
          findsNothing,
        );
        expect(find.byType(BodockNativeWebView), findsOneWidget);
      },
    );
  });
}
