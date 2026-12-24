import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _buildZipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.addFile(
      ArchiveFile(entry.key, entry.value.length, entry.value),
    );
  }
  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('1) BodockModuleManager hostMode gating', () {
    test('standalone mode skips host-dependent services and keeps local viewer services', () {
      final manager = BodockModuleManager(hostMode: BodockHostMode.standalone);
      addTearDown(manager.dispose);

      expect(manager.isStandalone, isTrue);
      expect(manager.hostMode.id, 'standalone');

      // Host-dependent services MUST NOT be registered in standalone mode.
      for (final svc in const [
        'sys-neis',
        'sys-drive',
        'sys-auth',
        'sys-rtdb',
        'sys-school',
        'sys-store',
      ]) {
        expect(
          manager.syscalls.hasService(svc),
          isFalse,
          reason: '$svc must not be registered in standalone mode',
        );
      }

      // Local viewer services MUST remain registered.
      for (final svc in const [
        'sys-pdf',
        'sys-tbp',
        'sys-ppt-overlay',
        'sys-hwp',
      ]) {
        expect(
          manager.syscalls.hasService(svc),
          isTrue,
          reason: '$svc must remain registered in standalone mode',
        );
      }
    });

    test('full host mode registers all 10 built-in bridge services', () {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      expect(manager.isStandalone, isFalse);
      expect(manager.hostMode.id, 'full');

      for (final svc in const [
        'sys-store',
        'sys-neis',
        'sys-auth',
        'sys-rtdb',
        'sys-drive',
        'sys-school',
        'sys-pdf',
        'sys-tbp',
        'sys-ppt-overlay',
        'sys-hwp',
      ]) {
        expect(
          manager.syscalls.hasService(svc),
          isTrue,
          reason: '$svc must be registered in full host mode',
        );
      }
    });

    test('standalone mode turns sysmod/registry network calls into safe no-ops', () async {
      final manager = BodockModuleManager(
        hostMode: BodockHostMode.standalone,
        registryUrl: 'http://127.0.0.1:1/unreachable-registry.json',
        sysmodRegistryUrl: 'http://127.0.0.1:1/unreachable-sysmod.json',
      );
      addTearDown(manager.dispose);

      expect(await manager.ensureWebViewHostSystemModuleOnce(), isFalse);
      await manager.installRequiredSystemModules();

      final storeReg = await manager.fetchRegistry(force: true);
      expect(storeReg.modules, isEmpty);

      final sysReg = await manager.fetchSysmodRegistry(force: true);
      expect(sysReg.modules, isEmpty);
    });
  });

  group('2) Real .flutter.BDM & .web.BDM ZIP reader and local A/B stager', () {
    test('stageLocalBdmBytes reads real .flutter.BDM ZIP, wraps module.evc with BodockModuleCrypto, and stages to A/B slot', () async {
      final evcBytes = Uint8List.fromList([0x45, 0x56, 0x43, 0x00, 1, 2, 3, 4]);
      const mainDart = 'import "package:flutter/material.dart"; Widget buildRoot() => const SizedBox();';
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'tbp-viewer',
          'name': 'TextBook Pro 뷰어',
          'version': '2.1.0',
          'tier': 'first',
          'layer': 'firstmod',
          'format': 'flutter.BDM',
          'entry': 'package:tbp_viewer/main.dart',
        })),
        'module.evc': evcBytes,
        'lib/main.dart': utf8.encode(mainDart),
      });

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final mount = await host.stageLocalBdmBytes(
        zipBytes,
        fileName: 'tbp-viewer.flutter.BDM',
      );

      expect(mount.moduleId, 'tbp-viewer');
      expect(mount.modKind, BodockModKind.flutter);
      expect(mount.fromZip, isTrue);
      expect(mount.mainDartSource, mainDart);
      expect(host.evcRuntime.resolveInstalledModuleId('tbp-viewer'), 'tbp-viewer');

      // Verify staged bytes in A/B slot are decrypted cleanly back to module.evc
      final decrypted = await host.abStore.readActiveBytecode('tbp-viewer');
      expect(decrypted, isNotNull);
      expect(decrypted, evcBytes);
    });

    test('stageLocalBdmFile stages a real .flutter.BDM ZIP from local disk', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_bdm_zip_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final evcBytes = Uint8List.fromList([0x45, 0x56, 0x43, 0x00, 9, 8, 7, 6]);
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'pdf-viewer',
          'name': 'PDF 뷰어',
          'version': '1.4.0',
          'tier': 'first',
          'format': 'flutter.BDM',
        })),
        'module.evc': evcBytes,
      });
      final bdmFile = File('${tempDir.path}${Platform.pathSeparator}pdf-viewer.flutter.BDM');
      bdmFile.writeAsBytesSync(zipBytes);

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final mount = await host.stageLocalBdmFile(bdmFile.path);
      expect(mount.moduleId, 'pdf-viewer');
      expect(mount.fromZip, isTrue);
      expect(await host.abStore.readActiveBytecode('pdf-viewer'), evcBytes);
    });

    test('stageLocalBdmBytes reads real .web.BDM ZIP and injects standalone BodockSDK prelude', () async {
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'timer-web',
          'name': '타이머 웹 모듈',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode(
          '<!doctype html><html><head></head><body><h1>Timer</h1></body></html>',
        ),
      });

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final mount = await host.stageLocalBdmBytes(
        zipBytes,
        fileName: 'timer-web.web.BDM',
      );
      expect(mount.isWebModule, isTrue);
      expect(mount.fromZip, isTrue);
      expect(mount.webHtml, contains('<h1>Timer</h1>'));
      expect(mount.webHtml, contains('sdk.hostMode = "standalone"'));
      expect(mount.webHtml, contains('sdk.can = function'));
    });

    test('BodockBdmPackageReader throws explicit error codes for missing manifest, missing module.evc, or invalid zip', () {
      // Missing manifest.json
      final noManifestZip = _buildZipBytes({
        'module.evc': [1, 2, 3, 4],
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(noManifestZip),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.missingManifest,
          ),
        ),
      );

      // Missing module.evc in Flutter BDM
      final noEvcZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'tbp-viewer',
          'name': 'TBP',
          'version': '1.0.0',
          'tier': 'first',
          'format': 'flutter.BDM',
        })),
        'lib/main.dart': utf8.encode('void main() {}'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          noEvcZip,
          fileName: 'tbp-viewer.flutter.BDM',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.missingEvc,
          ),
        ),
      );

      // Not a ZIP
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.invalidZip,
          ),
        ),
      );
    });

    test('host-dependent system module inside ZIP is still rejected by standalone policy', () async {
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'auth',
          'name': 'Auth System',
          'version': '1.0.0',
          'tier': 'system',
          'layer': 'sysmod',
          'format': 'sys.BDM',
        })),
        'module.evc': [1, 2, 3, 4],
      });
      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      await expectLater(
        () => host.stageLocalBdmBytes(zipBytes, fileName: 'auth.sys.BDM'),
        throwsA(isA<BodockStandaloneUnsupportedModuleException>()),
      );
    });
  });

  group('3) E_HOST_API_UNAVAILABLE envelope & popup hook (no fake fallbacks)', () {
    test('unavailable host APIs return standard E_HOST_API_UNAVAILABLE envelope and fire onHostUnavailable', () async {
      final events = <BodockHostUnavailableEvent>[];
      final api = BodockStandaloneHostApi(
        config: BodockStandaloneHostConfig(
          useInMemoryStorage: true,
          onHostUnavailable: events.add,
        ),
      );

      final schoolRes = await api.school.getProfile();
      expect(schoolRes['ok'], isFalse);
      expect(schoolRes['code'], kBodockHostApiUnavailableCode);
      expect(schoolRes['error'], kBodockHostApiUnavailableCode);
      expect(schoolRes['feature'], 'school.getProfile');
      expect(schoolRes['hostMode'], 'standalone');
      expect(schoolRes['message'], kBodockHostApiUnavailableMessage);
      expect(schoolRes.containsKey('schoolName'), isFalse);

      final mealRes = await api.school.getMeal({'date': '20261224'});
      expect(mealRes['ok'], isFalse);
      expect(mealRes['code'], kBodockHostApiUnavailableCode);
      expect(mealRes.containsKey('dishes'), isFalse);

      final timetableRes = await api.timetable.getTimetable();
      expect(timetableRes['ok'], isFalse);
      expect(timetableRes['code'], kBodockHostApiUnavailableCode);

      final rtdbRes = await api.cloud.rtdbGet('rooms/1');
      expect(rtdbRes, isA<Map<String, dynamic>>());
      expect((rtdbRes as Map)['ok'], isFalse);
      expect(rtdbRes['code'], kBodockHostApiUnavailableCode);

      // Dispatcher IPC for cloud-core.listFiles also returns standard unavailable envelope
      final dispatcher = BodockHostApiDispatcher(api);
      final rawListJson = await dispatcher.handleBridgeIpc('cloud-core.listFiles', '{}');
      expect(rawListJson, isNotNull);
      final listDecoded = jsonDecode(rawListJson!) as Map<String, dynamic>;
      expect(listDecoded['ok'], isFalse);
      expect(listDecoded['code'], kBodockHostApiUnavailableCode);
      expect(listDecoded['hostMode'], 'standalone');

      expect(events.length, greaterThanOrEqualTo(5));
      expect(events.first.feature, 'school.getProfile');
      expect(events.first.message, kBodockHostApiUnavailableMessage);
    });

    test('local TBP and PDF viewer APIs continue working in standalone mode', () async {
      final api = BodockStandaloneHostApi(
        config: const BodockStandaloneHostConfig(
          useInMemoryStorage: true,
          textbooks: [
            {'id': 'local_tbp_1', 'title': '수학 1'},
          ],
        ),
      );

      expect(api.supportsCapability('tbp-viewer'), isTrue);
      expect(api.supportsCapability('pdf-viewer'), isTrue);
      expect(api.supportsCapability('school'), isFalse);
      expect(api.supportsCapability('neis'), isFalse);
      expect(api.supportsCapability('cloud-core'), isFalse);

      final books = await api.tbp.listTextbooks();
      expect(books, hasLength(1));
      expect(books.first['id'], 'local_tbp_1');

      final openPdfRes = await api.pdf.openPdf({'title': '수업자료.pdf'});
      expect(openPdfRes['ok'], isTrue);
      expect(openPdfRes['hostMode'], 'standalone');

      final saveRes = await api.pdf.saveAnnotations(
        '/tmp/sample.pdf',
        {'1': []},
        currentPage: 2,
      );
      expect(saveRes['ok'], isTrue);
      final loaded = await api.pdf.loadAnnotations('/tmp/sample.pdf');
      expect(loaded['ok'], isTrue);
      expect(loaded['pages'], isA<Map>());
    });
  });

  group('4) bridge.hostMode sync action & Web SDK prelude/shim capabilities', () {
    test('BodockRootBridge invokeBridgeSync bridge.hostMode returns full|standalone, kernelVersion, and capabilities', () {
      final fullBridge = BodockRootBridge(
        hostMode: BodockHostMode.bodockHost,
        kernelVersion: '0.9.7',
      );
      final fullRaw = fullBridge.invokeBridgeSync(
        'bridge.hostMode',
        '{}',
        callerTier: BodockTier.first,
        callerModuleId: 'tbp-viewer',
      );
      final fullRes = jsonDecode(fullRaw) as Map<String, dynamic>;
      expect(fullRes['ok'], isTrue);
      expect(fullRes['hostMode'], 'full');
      expect(fullRes['kernelVersion'], '0.9.7');
      expect((fullRes['capabilities'] as Map)['school'], isTrue);
      expect((fullRes['capabilities'] as Map)['neis'], isTrue);
      expect((fullRes['capabilities'] as Map)['drive'], isTrue);

      final standaloneBridge = BodockRootBridge(
        hostMode: BodockHostMode.standalone,
        kernelVersion: '0.9.7',
      );
      final standaloneRaw = standaloneBridge.invokeBridgeSync(
        'bridge.hostMode',
        '{}',
        callerTier: BodockTier.third,
        callerModuleId: 'community-widget',
      );
      final standaloneRes = jsonDecode(standaloneRaw) as Map<String, dynamic>;
      expect(standaloneRes['ok'], isTrue);
      expect(standaloneRes['hostMode'], 'standalone');
      expect(standaloneRes['kernelVersion'], '0.9.7');
      final caps = standaloneRes['capabilities'] as Map<String, dynamic>;
      expect(caps['school'], isFalse);
      expect(caps['neis'], isFalse);
      expect(caps['timetable'], isFalse);
      expect(caps['cloud'], isFalse);
      expect(caps['drive'], isFalse);
      expect(caps['rtdb'], isFalse);
      expect(caps['auth'], isFalse);
      expect(caps['store'], isFalse);
      expect(caps['tbp'], isTrue);
      expect(caps['pdf'], isTrue);
    });

    test('web prelude and desktop shim inject window.BodockSDK.hostMode, capabilities, and can(feature)', () {
      final standaloneHtml = bodockInjectWebWidgetHtmlPrelude(
        html: '<html><head></head><body>Hi</body></html>',
        moduleId: 'sample-web',
        hostMode: BodockHostMode.standalone,
      );
      expect(standaloneHtml, contains('window.__BODOCK_HOST_MODE__ = "standalone"'));
      expect(standaloneHtml, contains('sdk.hostMode = "standalone"'));
      expect(standaloneHtml, contains('"school":false'));
      expect(standaloneHtml, contains('"neis":false'));
      expect(standaloneHtml, contains('"tbp":true'));
      expect(standaloneHtml, contains('sdk.can = function'));
      expect(standaloneHtml, contains('E_HOST_API_UNAVAILABLE'));

      final fullShim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'sample-web',
        hostMode: BodockHostMode.bodockHost,
      );
      expect(fullShim, contains('sdk.hostMode = "full"'));
      expect(fullShim, contains('"school":true'));
      expect(fullShim, contains('sdk.can = function'));

      final standaloneShim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'sample-web',
        hostMode: BodockHostMode.standalone,
      );
      expect(standaloneShim, contains('sdk.hostMode = "standalone"'));
      expect(standaloneShim, contains('"school":false'));
      expect(standaloneShim, contains('"neis":false'));
      expect(standaloneShim, contains('sdk.can = function'));
      expect(standaloneShim, contains('E_HOST_API_UNAVAILABLE'));
    });
  });

  group('5) Standalone spec hardening (Web BDM inline, persistent A/B store, pdf/tbp normalization)', () {
    test('Web BDM ZIP inlines styles.css, app.js, relative refs, and injects BodockSDK prelude once', () async {
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'community-web-quiz',
          'name': '퀴즈 웹 모듈',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web',
        })),
        'web/index.html': utf8.encode('''
<!doctype html>
<html>
  <head>
    <link rel="stylesheet" href="./styles.css?v=1">
    <link rel="stylesheet" href="../shared/theme.css#main">
    <link rel="stylesheet" href="https://cdn.example.com/external.css">
  </head>
  <body>
    <div id="root">Quiz</div>
    <script src="./app.js"></script>
    <script type="module" src="./scripts/helper.mjs"></script>
    <script src="https://cdn.example.com/external.js"></script>
  </body>
</html>
'''),
        'web/styles.css': utf8.encode('body { color: #123456; /* </style> */ }'),
        'shared/theme.css': utf8.encode('.quiz { background: #fafafa; }'),
        'web/app.js': utf8.encode('window.__QUIZ_BOOT__ = "</script>";'),
        'web/scripts/helper.mjs': utf8.encode('export const quizHelper = 42;'),
      });

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final mount = await host.stageLocalBdmBytes(
        zipBytes,
        fileName: 'community-web-quiz.web.BDM',
      );
      expect(mount.isWebModule, isTrue);
      final html = mount.webHtml!;
      expect(html, contains(r'body { color: #123456; /* <\/style> */ }'));
      expect(html, contains('.quiz { background: #fafafa; }'));
      expect(html, contains(r'window.__QUIZ_BOOT__ = "<\/script>";'));
      expect(html, contains('<script type="module">\nexport const quizHelper = 42;\n</script>'));
      // External assets remain untouched.
      expect(html, contains('https://cdn.example.com/external.css'));
      expect(html, contains('https://cdn.example.com/external.js'));
      // Local <link>/<script src> tags were inlined.
      expect(html, isNot(contains('href="./styles.css?v=1"')));
      expect(html, isNot(contains('src="./app.js"')));
      // BodockSDK prelude is injected once with standalone capabilities.
      expect(html, contains('data-bodock-bridge-prelude="1"'));
      expect(html, contains('window.__BODOCK_HOST_MODE__ = "standalone"'));
      expect(html, contains('window.BodockSDK = sdk;'));

      String? capturedHtml;
      await host.buildModuleWidget(
        mount,
        onOpenWebView: (renderedHtml, url, moduleId) {
          capturedHtml = renderedHtml;
          return const SizedBox.shrink();
        },
      );
      expect(capturedHtml, isNotNull);
      expect(
        'data-bodock-bridge-prelude="1"'.allMatches(capturedHtml!).length,
        1,
      );
    });

    test('BodockStandaloneHost default AbSlotStore persists under ApplicationSupport across restarts', () async {
      final tempSupportDir = await Directory.systemTemp.createTemp('bodock_standalone_support_');
      addTearDown(() async {
        if (await tempSupportDir.exists()) {
          await tempSupportDir.delete(recursive: true);
        }
      });

      final evcBytes = Uint8List.fromList([0x45, 0x56, 0x43, 0x00, 9, 8, 7, 6]);
      final zipBytes = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'pdf-viewer',
          'name': 'PDF 뷰어',
          'version': '2.1.0',
          'tier': 'first',
          'format': 'flutter',
        })),
        'module.evc': evcBytes,
      });

      final firstHost = BodockStandaloneHost(
        supportDirPathProvider: () async => tempSupportDir.path,
      );
      addTearDown(firstHost.dispose);

      await firstHost.stageLocalBdmBytes(
        zipBytes,
        fileName: 'pdf-viewer.flutter.BDM',
      );
      expect(firstHost.abStore.isWebStore, isFalse);
      expect(
        firstHost.abStore.rootDir!.path,
        contains('bodock_standalone'),
      );
      final indexFile = File(
        '${tempSupportDir.path}${Platform.pathSeparator}bodock_standalone${Platform.pathSeparator}ab_slots${Platform.pathSeparator}ab_index.json',
      );
      expect(await indexFile.exists(), isTrue);

      // Simulate desktop restart with a fresh host pointing to the same ApplicationSupport dir.
      final restartedHost = BodockStandaloneHost(
        supportDirPathProvider: () async => tempSupportDir.path,
      );
      addTearDown(restartedHost.dispose);
      await restartedHost.init();

      expect(restartedHost.abStore.isWebStore, isFalse);
      final rec = restartedHost.abStore.getRecord('pdf-viewer');
      expect(rec, isNotNull);
      expect(rec!.activeVersion, '2.1.0');
      expect(await restartedHost.abStore.readActiveBytecode('pdf-viewer'), evcBytes);
    });

    test('PermissionGuard normalizes pdf and tbp shortcut channels to allowed capabilities', () async {
      expect(BodockPermissionGuard.capabilityForChannel('pdf'), 'pdf-viewer');
      expect(BodockPermissionGuard.capabilityForChannel('pdf.openPdf'), 'pdf-viewer');
      expect(BodockPermissionGuard.capabilityForChannel('pdf/loadAnnotations'), 'pdf-viewer');
      expect(BodockPermissionGuard.capabilityForChannel('tbp'), 'tbp-viewer');
      expect(BodockPermissionGuard.capabilityForChannel('tbp.listTextbooks'), 'tbp-viewer');
      expect(BodockPermissionGuard.capabilityForChannel('tbp/openTextbook'), 'tbp-viewer');

      expect(BodockPermissionGuard.isAllowed(BodockTier.first, 'pdf.openPdf'), isTrue);
      expect(BodockPermissionGuard.isAllowed(BodockTier.third, 'pdf.openPdf'), isTrue);
      expect(BodockPermissionGuard.isAllowed(BodockTier.first, 'tbp.listTextbooks'), isTrue);

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(
          useInMemoryStorage: true,
          textbooks: [
            {'id': 'tb-math-1', 'title': '수학 1'},
          ],
        ),
      );
      addTearDown(host.dispose);
      await host.init();

      final pdfRaw = await host.bridge.callIpc(
        'pdf.openPdf',
        jsonEncode({'title': '단축채널.pdf'}),
        BodockTier.first,
        'pdf-viewer',
      );
      final pdfRes = jsonDecode(pdfRaw) as Map<String, dynamic>;
      expect(pdfRes['ok'], isTrue);
      expect(pdfRes['hostMode'], 'standalone');

      final tbpRaw = await host.bridge.callIpc(
        'tbp.listTextbooks',
        '{}',
        BodockTier.first,
        'tbp-viewer',
      );
      final tbpRes = jsonDecode(tbpRaw);
      final books = tbpRes is List
          ? tbpRes
          : ((tbpRes as Map)['data'] ?? tbpRes['items'] ?? tbpRes['textbooks']) as List<dynamic>;
      expect(books, hasLength(1));
      expect((books.first as Map)['id'], 'tb-math-1');
    });
  });
}
