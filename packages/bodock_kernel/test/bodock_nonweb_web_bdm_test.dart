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

Uint8List _buildPlainZipWebBdm() {
  final archive = Archive();
  final files = <String, String>{
    'manifest.json': jsonEncode({
      'id': 'codock',
      'name': 'Codock Studio',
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
  <div id="root">Codock Studio Ready</div>
  <script type="module" src="assets/app.js"></script>
</body>
</html>''',
    'assets/style.css': 'body { color: #123456; }',
    'assets/app.js': 'window.__codockReady = true;',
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
    late BodockModuleManager manager;
    late Uint8List zipBytes;
    late String zipSha256;
    late BodockModuleManifest codockManifest;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_nonweb_webbdm_');
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);

      zipBytes = _buildPlainZipWebBdm();
      zipSha256 = BodockModuleCrypto.sha256Hex(zipBytes);
      codockManifest = BodockModuleManifest(
        id: 'codock',
        name: 'Codock Studio',
        version: '0.5.1',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        url: 'https://raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bodock/store/third/codock.web.BDM',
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

      await manager.installModule(codockManifest);

      final resolvedId = evcRuntime.resolveInstalledModuleId('codock');
      expect(resolvedId, 'codock');

      final rec = abStore.getRecord('codock');
      expect(rec, isNotNull);
      expect(rec!.enabled, isTrue);
      expect(BodockModKind.fromTier(rec.tier), BodockModKind.web);
      expect(rec.activeVersion, '0.5.1');

      final raw = await abStore.readActiveBytecode(
        'codock',
        masterKey: evcRuntime.masterKey,
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      expect(decoded['id'], 'codock');
      expect(decoded['version'], '0.5.1');
      final html = decoded['html'] as String?;
      expect(html, isNotNull);
      expect(html, contains('Codock Studio Ready'));
      expect(html, contains('<style>\nbody { color: #123456; }\n</style>'));
      expect(html, contains('<script type="module">\nwindow.__codockReady = true;\n</script>'));
    });

    test('ensureBdmStagedForExecution stages plain-zip .web.BDM on non-Web when slot is empty', () async {
      final client = _MockZipHttpClient(zipBytes);
      manager.configureModuleHttpClientForTest(client);

      expect(evcRuntime.resolveInstalledModuleId('codock'), isNull);

      final staged = await manager.ensureBdmStagedForExecution(codockManifest);
      expect(staged, isTrue);
      expect(client.requestCount, 1);
      expect(evcRuntime.resolveInstalledModuleId('codock'), 'codock');

      final raw = await abStore.readActiveBytecode(
        'codock',
        masterKey: evcRuntime.masterKey,
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(utf8.decode(raw!)) as Map<String, dynamic>;
      expect(decoded['html'], contains('Codock Studio Ready'));
    });

    testWidgets(
      'BodockModuleView does not show missing .BDM error after non-Web plain-zip web.BDM install',
      (tester) async {
        final client = _MockZipHttpClient(zipBytes);
        manager.configureModuleHttpClientForTest(client);

        await tester.runAsync(() => manager.installModule(codockManifest));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: codockManifest,
                hideHeader: true,
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();

        expect(
          find.textContaining('BDM 패키지가 설치되어 있지 않습니다'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'BodockModuleView triggers non-Web on-demand staging when web.BDM slot is missing',
      (tester) async {
        final client = _MockZipHttpClient(zipBytes);
        manager.configureModuleHttpClientForTest(client);

        expect(evcRuntime.resolveInstalledModuleId('codock'), isNull);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: codockManifest,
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
          if (evcRuntime.resolveInstalledModuleId('codock') != null) break;
        }
        await tester.pump();

        expect(client.requestCount, 1);
        expect(evcRuntime.resolveInstalledModuleId('codock'), 'codock');
        expect(
          find.textContaining('BDM 패키지가 설치되어 있지 않습니다'),
          findsNothing,
        );
      },
    );
  });
}
