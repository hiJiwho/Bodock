import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

  group('6) BDK-R2-01: Web .web.BDM rendering, iframe sandbox, ?bdm= security & Blob revoke', () {
    test('static check: web srcdoc and sandboxed iframes enforce sandbox policy without allow-same-origin', () {
      final webPlatformSrc = File(
        'lib/src/runtime/bodock_web_platform_web.dart',
      ).readAsStringSync();
      expect(
        kBodockWebBdmSandboxPolicy,
        'allow-scripts allow-forms allow-modals allow-popups allow-downloads',
      );
      expect(kBodockWebBdmSandboxPolicy, isNot(contains('allow-same-origin')));
      expect(
        webPlatformSrc,
        contains("..setAttribute('sandbox', kBodockWebBdmSandboxPolicy)"),
      );
      expect(
        webPlatformSrc,
        contains("iframe.setAttribute('sandbox', kBodockWebBdmSandboxPolicy)"),
      );
      // Ensure allow-same-origin never appears in any iframe attribute assignment.
      expect(
        RegExp(r"setAttribute\(\s*'sandbox'[^)]*allow-same-origin").hasMatch(webPlatformSrc),
        isFalse,
      );
      expect(
        webPlatformSrc,
        contains('html.window.history.replaceState'),
      );
      expect(
        webPlatformSrc,
        contains('html.Url.revokeObjectUrl'),
      );

      final runtimeSrc = File(
        'lib/src/standalone/bodock_standalone_runtime.dart',
      ).readAsStringSync();
      expect(runtimeSrc, contains('bodockWebEmbedHtml('));
      expect(runtimeSrc, contains('sandboxed: true'));
    });

    test('buildModuleWidget renders .web.BDM on Web (no longer returns null under kIsWeb)', () async {
      final webZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'web-board-demo',
          'name': '웹 보드 데모',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<!doctype html><html><body>OK</body></html>'),
      });

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final htmlMount = await host.stageLocalBdmBytes(
        webZip,
        fileName: 'web-board-demo.web.BDM',
      );
      final webWidget = await host.buildModuleWidget(
        htmlMount,
        isWebOverride: true,
      );
      expect(webWidget, isNotNull);
      expect(
        webWidget!.key,
        const ValueKey('bodock_standalone_web_iframe_web-board-demo'),
      );

      final urlOnlyZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'web-url-demo',
          'name': 'URL 웹 데모',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
          'url': 'https://example.com/embed/index.html',
        })),
      });
      final urlMount = await host.stageLocalBdmBytes(
        urlOnlyZip,
        fileName: 'web-url-demo.web.BDM',
      );
      final urlWidget = await host.buildModuleWidget(
        urlMount,
        isWebOverride: true,
      );
      expect(urlWidget, isNotNull);
      expect(
        urlWidget!.key,
        const ValueKey('bodock_standalone_web_iframe_web-url-demo'),
      );
    });

    test('?bdm= URL validator allows https and localhost dev http only, rejects other schemes/hosts', () {
      expect(
        BodockStandaloneBdmSource.resolveBdmUri(
          'https://cdn.example.com/mods/demo.web.BDM',
        ).scheme,
        'https',
      );
      expect(
        BodockStandaloneBdmSource.resolveBdmUri(
          'http://localhost:8080/demo.web.BDM',
        ).host,
        'localhost',
      );
      expect(
        BodockStandaloneBdmSource.resolveBdmUri(
          'http://127.0.0.1:5000/demo.web.BDM',
        ).host,
        '127.0.0.1',
      );
      expect(
        BodockStandaloneBdmSource.resolveBdmUri(
          './mods/demo.web.BDM',
          baseUri: Uri.parse('https://standalone.example.com/app/'),
        ).toString(),
        'https://standalone.example.com/app/mods/demo.web.BDM',
      );

      for (final bad in const [
        'http://example.com/demo.web.BDM',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'data:application/zip;base64,UEsDBAo=',
        'blob:https://example.com/1234',
        '',
      ]) {
        expect(
          () => BodockStandaloneBdmSource.resolveBdmUri(bad),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.invalidUrl,
            ),
          ),
          reason: 'Should reject unsafe URL: $bad',
        );
      }
    });

    test('?bdm= remote fetch enforces Content-Length cap, streamed byte cap, MIME, ZIP magic, and scrubs bdm= param', () async {
      final scrubbedBatches = <List<String>>[];
      bodockWebDebugOnScrubQueryParams = scrubbedBatches.add;
      addTearDown(() => bodockWebDebugOnScrubQueryParams = null);

      final validWebZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'remote-web-mod',
          'name': 'Remote Web',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>Remote OK</body></html>'),
      });

      // 1. Valid HTTPS fetch succeeds and scrubs `bdm` query param
      final okClient = _FakeStreamingHttpClient(
        statusCode: 200,
        headers: {
          'content-type': 'application/zip',
          'content-length': '${validWebZip.length}',
        },
        bodyBytes: validWebZip,
      );
      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      final mount = await host.stageRemoteBdmUrl(
        'https://cdn.example.com/remote-web-mod.web.BDM',
        httpClient: okClient,
      );
      expect(mount.moduleId, 'remote-web-mod');
      expect(mount.isWebModule, isTrue);
      expect(mount.webHtml, contains('sdk.hostMode = "standalone"'));
      expect(scrubbedBatches, isNotEmpty);
      expect(scrubbedBatches.last, contains('bdm'));

      // 2. Content-Length > 32MB rejected immediately
      final hugeHeaderClient = _FakeStreamingHttpClient(
        statusCode: 200,
        headers: {
          'content-type': 'application/zip',
          'content-length': '${kBodockMaxRemoteBdmBytes + 1}',
        },
        bodyBytes: validWebZip,
      );
      await expectLater(
        () => host.stageRemoteBdmUrl(
          'https://cdn.example.com/huge.web.BDM',
          httpClient: hugeHeaderClient,
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.payloadTooLarge,
          ),
        ),
      );

      // 3. Streamed actual bytes exceeding cap rejected even without Content-Length
      final streamedOversizeClient = _FakeStreamingHttpClient(
        statusCode: 200,
        headers: {'content-type': 'application/octet-stream'},
        bodyBytes: Uint8List.fromList([...validWebZip, ...List.filled(1024, 0)]),
      );
      await expectLater(
        () => host.stageRemoteBdmUrl(
          'https://cdn.example.com/stream-over.web.BDM',
          httpClient: streamedOversizeClient,
          maxRemoteBytes: 512,
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.payloadTooLarge,
          ),
        ),
      );

      // 4. Disallowed active MIME rejected
      for (final badMime in const [
        'text/html; charset=utf-8',
        'image/svg+xml',
        'application/javascript',
      ]) {
        final badMimeClient = _FakeStreamingHttpClient(
          statusCode: 200,
          headers: {'content-type': badMime},
          bodyBytes: validWebZip,
        );
        await expectLater(
          () => host.stageRemoteBdmUrl(
            'https://cdn.example.com/bad-mime.web.BDM',
            httpClient: badMimeClient,
          ),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.invalidMime,
            ),
          ),
          reason: 'Should reject MIME: $badMime',
        );
      }

      // 5. Non-ZIP/non-BDEC magic bytes rejected even with application/octet-stream
      final badMagicClient = _FakeStreamingHttpClient(
        statusCode: 200,
        headers: {'content-type': 'application/octet-stream'},
        bodyBytes: Uint8List.fromList(utf8.encode('<html>not a zip</html>')),
      );
      await expectLater(
        () => host.stageRemoteBdmUrl(
          'https://cdn.example.com/not-zip.web.BDM',
          httpClient: badMagicClient,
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

    test('bodockScrubQueryParamsFromUri strips bdm= while keeping other params and hash', () {
      final scrubbed = bodockScrubQueryParamsFromUri(
        Uri.parse('https://standalone.example.com/?bdm=https%3A%2F%2Fa.test%2Fx.web.BDM&title=Demo#sec'),
        const ['bdm'],
      );
      expect(scrubbed.queryParameters.containsKey('bdm'), isFalse);
      expect(scrubbed.queryParameters['title'], 'Demo');
      expect(scrubbed.fragment, 'sec');

      final onlyBdm = bodockScrubQueryParamsFromUri(
        Uri.parse('https://standalone.example.com/app?bdm=https%3A%2F%2Fa.test%2Fx.web.BDM'),
        const ['bdm'],
      );
      expect(onlyBdm.toString(), 'https://standalone.example.com/app');
    });

    test('HTTP redirect re-validates hop/final URL as https (rejects downgrade to http://, allows https->https)', () async {
      final validWebZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'redirect-web-mod',
          'name': 'Redirect Web',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>Redirect OK</body></html>'),
      });

      final host = BodockStandaloneHost(
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      );
      addTearDown(host.dispose);

      // 1. HTTPS -> HTTP (non-localhost) redirect MUST be rejected
      final downgradeClient = _FakeRedirectHttpClient({
        'https://cdn.example.com/start.web.BDM': _FakeHttpReply(
          statusCode: 302,
          headers: {'location': 'http://evil.example.com/payload.web.BDM'},
          bodyBytes: Uint8List(0),
        ),
      });
      await expectLater(
        () => host.stageRemoteBdmUrl(
          'https://cdn.example.com/start.web.BDM',
          httpClient: downgradeClient,
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.invalidUrl,
          ),
        ),
      );

      // 2. HTTPS -> HTTPS redirect succeeds
      final httpsRedirectClient = _FakeRedirectHttpClient({
        'https://cdn.example.com/start.web.BDM': _FakeHttpReply(
          statusCode: 302,
          headers: {'location': 'https://cdn2.example.com/final.web.BDM'},
          bodyBytes: Uint8List(0),
        ),
        'https://cdn2.example.com/final.web.BDM': _FakeHttpReply(
          statusCode: 200,
          headers: {'content-type': 'application/zip'},
          bodyBytes: validWebZip,
        ),
      });
      final mount = await host.stageRemoteBdmUrl(
        'https://cdn.example.com/start.web.BDM',
        httpClient: httpsRedirectClient,
      );
      expect(mount.moduleId, 'redirect-web-mod');

      // 3. Underlying client returning an internally-redirected non-https final request URL MUST be rejected
      final internalDowngradeClient = _FakeStreamingHttpClient(
        statusCode: 200,
        headers: {'content-type': 'application/zip'},
        bodyBytes: validWebZip,
        finalRequestUri: Uri.parse('http://evil.example.com/hijacked.web.BDM'),
      );
      await expectLater(
        () => host.stageRemoteBdmUrl(
          'https://cdn.example.com/start.web.BDM',
          httpClient: internalDowngradeClient,
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.invalidUrl,
          ),
        ),
      );
    });

    test('manifest.url validates http(s) scheme only and rejects javascript:/data:/file:/blob:', () async {
      for (final badUrl in const [
        'javascript:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        'file:///etc/passwd',
        'blob:https://example.com/uuid-1',
      ]) {
        final badZip = _buildZipBytes({
          'manifest.json': utf8.encode(jsonEncode({
            'id': 'bad-url-web',
            'name': 'Bad URL Web',
            'version': '1.0.0',
            'tier': 'third',
            'format': 'web.BDM',
            'url': badUrl,
          })),
          'index.html': utf8.encode('<html><body>Hi</body></html>'),
        });
        expect(
          () => BodockBdmPackageReader.readZipBytes(
            badZip,
            fileName: 'bad-url-web.web.BDM',
          ),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.invalidUrl,
            ),
          ),
          reason: 'Should reject manifest.url: $badUrl',
        );
      }

      // Valid https manifest.url passes
      final goodZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'good-url-web',
          'name': 'Good URL Web',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
          'url': 'https://example.com/app/index.html',
        })),
      });
      final parsed = BodockBdmPackageReader.readZipBytes(
        goodZip,
        fileName: 'good-url-web.web.BDM',
      );
      expect(parsed.webUrl, 'https://example.com/app/index.html');
    });

    testWidgets('BodockStandaloneApp revokes blob: URL on module switch and dispose', (tester) async {
      final revoked = <String>[];
      bodockWebDebugOnRevokeObjectUrl = revoked.add;
      addTearDown(() => bodockWebDebugOnRevokeObjectUrl = null);

      final blobHost = _BlobUrlTestStandaloneHost(
        blobUrlByFileName: const {
          'blob-mod-1.web.BDM': 'blob:https://standalone.example.com/uuid-1',
          'blob-mod-2.web.BDM': 'blob:https://standalone.example.com/uuid-2',
        },
      );
      addTearDown(blobHost.dispose);

      final zip1 = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'blob-mod-1',
          'name': 'Blob 1',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>1</body></html>'),
      });
      final zip2 = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'blob-mod-2',
          'name': 'Blob 2',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>2</body></html>'),
      });

      await tester.pumpWidget(
        BodockStandaloneApp(
          host: blobHost,
          source: BodockStandaloneBdmSource.bytes(
            zip1,
            fileName: 'blob-mod-1.web.BDM',
          ),
          onOpenWebView: (html, url, moduleId) => Text('view:$moduleId'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('view:blob-mod-1'), findsOneWidget);

      // Switch to second module -> first blob URL must be revoked
      await tester.pumpWidget(
        BodockStandaloneApp(
          host: blobHost,
          source: BodockStandaloneBdmSource.bytes(
            zip2,
            fileName: 'blob-mod-2.web.BDM',
          ),
          onOpenWebView: (html, url, moduleId) => Text('view:$moduleId'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('view:blob-mod-2'), findsOneWidget);
      expect(revoked, contains('blob:https://standalone.example.com/uuid-1'));

      // Unmount widget -> second blob URL must be revoked
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(revoked, contains('blob:https://standalone.example.com/uuid-2'));
    });

    test('bodockBuildStandaloneFilePickerCommand builds OS-specific BDM picker commands', () {
      final win = bodockBuildStandaloneFilePickerCommand(
        operatingSystem: 'windows',
        dialogTitle: 'BDM 파일 선택',
      );
      expect(win, isNotNull);
      expect(win!.$1, 'powershell');
      expect(win.$2.join(' '), contains('OpenFileDialog'));
      expect(win.$2.join(' '), contains('*.BDM'));
      expect(win.$2.join(' '), contains('UTF8'));

      final mac = bodockBuildStandaloneFilePickerCommand(
        operatingSystem: 'macos',
        dialogTitle: 'BDM 파일 선택',
      );
      expect(mac, isNotNull);
      expect(mac!.$1, 'osascript');

      final linux = bodockBuildStandaloneFilePickerCommand(
        operatingSystem: 'linux',
        dialogTitle: 'BDM 파일 선택',
      );
      expect(linux, isNotNull);
      expect(linux!.$1, 'zenity');
    });

    test('BodockBdmPackageReader rejects ZIP path traversal, absolute paths, drive prefixes, and NUL bytes', () {
      for (final safe in const [
        'manifest.json',
        'index.html',
        'assets/js/app.js',
        'nested/sub/style.css',
      ]) {
        expect(
          () => BodockBdmPackageReader.validateEntryPath(safe),
          returnsNormally,
          reason: 'Should allow safe relative entry: $safe',
        );
      }

      for (final unsafe in const [
        '../escape.txt',
        'a/../../escape.txt',
        r'a\..\..\escape.txt',
        '/etc/passwd',
        r'\server\share\x.txt',
        r'C:\Windows\system32\evil.dll',
        'C:/evil.txt',
        'manifest.json\u0000.txt',
      ]) {
        expect(
          () => BodockBdmPackageReader.validateEntryPath(unsafe),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.unsafeEntryPath,
            ),
          ),
          reason: 'Should reject unsafe ZIP entry path: $unsafe',
        );
      }

      final traversalZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'zip-slip-mod',
          'name': 'Zip Slip',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>hi</body></html>'),
        '../evil.txt': utf8.encode('pwn'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          traversalZip,
          fileName: 'zip-slip-mod.web.BDM',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.unsafeEntryPath,
          ),
        ),
      );
    });

    test('BDK-R5-01: rejects ZIP with trailing bytes after EOCD', () {
      final validZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'trailing-mod',
          'name': 'Trailing Bytes',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>ok</body></html>'),
      });
      final withTrailing = Uint8List.fromList([...validZip, 0x00]);
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          withTrailing,
          fileName: 'trailing-mod.web.BDM',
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

    test('BDK-R5-01: rejects ZIP whose Central Directory overflows EOCD offset', () {
      final validZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'bad-cd-mod',
          'name': 'Bad CD',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>ok</body></html>'),
      });
      final tampered = Uint8List.fromList(validZip);
      final view = ByteData.sublistView(tampered);
      // EOCD is the last 22 bytes (commentLen = 0). Corrupt cdSize (offset +12) so cdOffset + cdSize > eocdOffset.
      final eocdOffset = tampered.length - 22;
      view.setUint32(eocdOffset + 12, tampered.length, Endian.little);
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          tampered,
          fileName: 'bad-cd-mod.web.BDM',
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

    test('BDK-R5-01: streaming bounded decompression rejects oversized deflate bomb even with small declared size', () {
      final oversizedManifest = utf8.encode(
        jsonEncode({
          'id': 'bomb-mod',
          'name': 'Bomb',
          'pad': 'A' * (BodockBdmPackageReader.maxManifestBytes + 1024),
        }),
      );
      final zipBytes = _buildZipBytes({
        'manifest.json': oversizedManifest,
        'index.html': utf8.encode('<html><body>ok</body></html>'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          zipBytes,
          fileName: 'bomb-mod.web.BDM',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.tooLarge,
          ),
        ),
      );
    });

    test('BDK-R5-02: scopes entries to manifest.json directory prefix and blocks cross-folder mixing', () {
      final mixedZip = _buildZipBytes({
        'a/manifest.json': utf8.encode(jsonEncode({
          'id': 'mixed-mod',
          'name': 'Mixed Mod',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'b/index.html': utf8.encode('<html><body>wrong dir</body></html>'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          mixedZip,
          fileName: 'mixed-mod.web.BDM',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.missingWebEntry,
          ),
        ),
      );

      final scopedZip = _buildZipBytes({
        'a/manifest.json': utf8.encode(jsonEncode({
          'id': 'scoped-mod',
          'name': 'Scoped Mod',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'a/index.html': utf8.encode('<html><body>scoped ok</body></html>'),
      });
      final parsed = BodockBdmPackageReader.readZipBytes(
        scopedZip,
        fileName: 'scoped-mod.web.BDM',
      );
      expect(parsed.webHtml, contains('scoped ok'));
    });

    test('BDK-R6-02: resolveBdmUri rejects URL userinfo and NUL bytes', () {
      for (final bad in const [
        'https://trusted.example.com@evil.example.com/mod.web.BDM',
        'https://user:pass@cdn.example.com/mod.web.BDM',
        'https://cdn.example.com/mod.web.BDM\u0000.txt',
      ]) {
        expect(
          () => BodockStandaloneBdmSource.resolveBdmUri(bad),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.invalidUrl,
            ),
          ),
          reason: 'Should reject unsafe URL: $bad',
        );
      }
    });

    test('BDK-R6-01: remote fetch times out with E_BDM_FETCH_FAILED', () async {
      final hangingClient = _HangingHttpClient();
      final source = BodockStandaloneBdmSource.url(
        'https://slow.example.com/hang.web.BDM',
        httpClient: hangingClient,
        requestTimeout: const Duration(milliseconds: 50),
        scrubQueryAfterFetch: false,
      );
      await expectLater(
        () => source.loadBytes(),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.fetchFailed,
          ),
        ),
      );
    });

    test('BDK-R6-03: redirect body drain stops after bounded size without hanging or OOM', () async {
      final validWebZip = _buildZipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'bounded-redirect-mod',
          'name': 'Bounded Redirect',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'web.BDM',
        })),
        'index.html': utf8.encode('<html><body>redirect bounded ok</body></html>'),
      });
      final hugeRedirectBody = Uint8List(kBodockMaxRedirectDrainBytes * 4);
      final client = _FakeRedirectHttpClient({
        'https://cdn.example.com/start.web.BDM': _FakeHttpReply(
          statusCode: 302,
          headers: {'location': 'https://cdn.example.com/final.web.BDM'},
          bodyBytes: hugeRedirectBody,
        ),
        'https://cdn.example.com/final.web.BDM': _FakeHttpReply(
          statusCode: 200,
          headers: {'content-type': 'application/zip'},
          bodyBytes: validWebZip,
        ),
      });
      final source = BodockStandaloneBdmSource.url(
        'https://cdn.example.com/start.web.BDM',
        httpClient: client,
        scrubQueryAfterFetch: false,
      );
      final bytes = await source.loadBytes();
      expect(bytes, validWebZip);
    });

    test('BDK-R6-04: bodockSanitizeDiagnosticSource masks userinfo, query, and fragment on malformed/non-http URLs', () {
      expect(
        bodockSanitizeDiagnosticSource(
          'https://user:pass@cdn.example.com/mod.web.BDM?token=secret#frag',
        ),
        'https://cdn.example.com/mod.web.BDM',
      );
      // URL with spaces/brackets is normalized and stripped of userinfo/query/fragment
      expect(
        bodockSanitizeDiagnosticSource(
          'https://alice:hunter2@cdn.example.com/my module [v1].BDM?sig=abc&k=1#top',
        ),
        'https://cdn.example.com/my%20module%20%5Bv1%5D.BDM',
      );
      // Truly malformed authority still strips userinfo/query/fragment
      expect(
        bodockSanitizeDiagnosticSource(
          'https://alice:hunter2@bad host:99999/mod.BDM?sig=abc#top',
        ),
        'https://bad%20host:99999/mod.BDM',
      );
      // Non-http scheme URL fallback
      expect(
        bodockSanitizeDiagnosticSource(
          'ftp://bot:pw@files.example.com/a/b.BDM?x=1#y',
        ),
        'ftp://files.example.com/a/b.BDM',
      );
      // Local file paths stay intact
      expect(
        bodockSanitizeDiagnosticSource(r'C:\Users\teacher\demo.web.BDM'),
        r'C:\Users\teacher\demo.web.BDM',
      );
      expect(bodockSanitizeDiagnosticSource('   '), '(unknown)');
    });

    test('bodockDiscoverBundledBdm discovers single adjacent BDM, honors standalone_bundle.json, and rejects traversal', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_bundle_test_');
      try {
        // 0 .BDM files -> null
        expect(bodockDiscoverBundledBdm(executableDir: tmp.path), isNull);

        // Exactly 1 .BDM file -> auto-discovered
        final one = File('${tmp.path}/alpha.web.BDM')..writeAsBytesSync([1, 2, 3]);
        final foundSingle = bodockDiscoverBundledBdm(executableDir: tmp.path);
        expect(foundSingle, isNotNull);
        expect(foundSingle!.path, one.path);
        expect(foundSingle.moduleId, isNull);
        expect(foundSingle.title, isNull);

        // 2 .BDM files without manifest -> ambiguous -> null
        final two = File('${tmp.path}/beta.flutter.BDM')..writeAsBytesSync([4, 5, 6]);
        expect(bodockDiscoverBundledBdm(executableDir: tmp.path), isNull);

        // With standalone_bundle.json -> picks specified file + metadata
        File('${tmp.path}/standalone_bundle.json').writeAsStringSync(
          jsonEncode({
            'bdmFile': 'beta.flutter.BDM',
            'moduleId': 'beta-mod',
            'title': 'Beta Viewer',
          }),
        );
        final foundManifest = bodockDiscoverBundledBdm(executableDir: tmp.path);
        expect(foundManifest, isNotNull);
        expect(foundManifest!.path, two.path);
        expect(foundManifest.moduleId, 'beta-mod');
        expect(foundManifest.title, 'Beta Viewer');

        // Path traversal in standalone_bundle.json -> rejected (returns null)
        File('${tmp.path}/standalone_bundle.json').writeAsStringSync(
          jsonEncode({'bdmFile': '../evil.BDM'}),
        );
        expect(bodockDiscoverBundledBdm(executableDir: tmp.path), isNull);

        // Malformed standalone_bundle.json -> fails closed (returns null, does not fall back to scan)
        two.deleteSync();
        File('${tmp.path}/standalone_bundle.json').writeAsStringSync('{not-json');
        expect(bodockDiscoverBundledBdm(executableDir: tmp.path), isNull);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('BDK-R7-01/02: executeFunction clears lastError on rollback success and respects allowRollback', () async {
      final evcSrc = File('lib/src/evc/bodock_evc_runtime.dart').readAsStringSync();
      expect(evcSrc, contains('bool allowRollback = true'));
      expect(evcSrc, contains('final rolled = allowRollback ? await abStore.rollback(resolvedId) : false;'));
      expect(evcSrc, contains('allowRollback: false'));
      expect(
        RegExp(r'_lastErrors\.remove\(resolvedId\);\s*return BodockEvcExecResult\(\s*ok: true,\s*value: unwrapped,\s*rolledBack: true,').hasMatch(evcSrc),
        isTrue,
        reason: 'Rollback success path must clear _lastErrors[resolvedId]',
      );
    });
  });
}

class _FakeStreamingHttpClient extends http.BaseClient {
  _FakeStreamingHttpClient({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
    this.finalRequestUri,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List bodyBytes;
  final Uri? finalRequestUri;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final effectiveRequest = finalRequestUri != null
        ? http.Request(request.method, finalRequestUri!)
        : request;
    return http.StreamedResponse(
      Stream<List<int>>.value(bodyBytes),
      statusCode,
      contentLength: int.tryParse(headers['content-length'] ?? ''),
      headers: headers,
      request: effectiveRequest,
    );
  }
}

class _FakeHttpReply {
  const _FakeHttpReply({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List bodyBytes;
}

class _FakeRedirectHttpClient extends http.BaseClient {
  _FakeRedirectHttpClient(this.routes);

  final Map<String, _FakeHttpReply> routes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final reply = routes[request.url.toString()];
    if (reply == null) {
      return http.StreamedResponse(
        const Stream<List<int>>.empty(),
        404,
        request: request,
      );
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(reply.bodyBytes),
      reply.statusCode,
      contentLength: int.tryParse(reply.headers['content-length'] ?? ''),
      headers: reply.headers,
      request: request,
    );
  }
}

class _BlobUrlTestStandaloneHost extends BodockStandaloneHost {
  _BlobUrlTestStandaloneHost({required this.blobUrlByFileName})
      : super(
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        );

  final Map<String, String> blobUrlByFileName;

  @override
  Future<BodockStandaloneMountResult> mountBdm(
    BodockStandaloneBdmSource source, {
    AssetBundle? assetBundle,
  }) async {
    final base = await super.mountBdm(source, assetBundle: assetBundle);
    final blobUrl = blobUrlByFileName[source.fileName ?? ''];
    if (blobUrl == null) return base;
    return BodockStandaloneMountResult(
      moduleId: base.moduleId,
      manifest: base.manifest,
      modKind: base.modKind,
      eligibility: base.eligibility,
      hostApi: base.hostApi,
      syscalls: base.syscalls,
      evcRuntime: base.evcRuntime,
      webHtml: base.webHtml,
      webUrl: blobUrl,
      fromZip: base.fromZip,
    );
  }
}

class _HangingHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return Completer<http.StreamedResponse>().future;
  }
}
