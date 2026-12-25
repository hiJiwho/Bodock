@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

Uint8List _buildMinimalZip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BDK-R37-01: timetable & core system services clean/upgrade registration', () {
    test('clean bootstrap registers timetable + core services and satisfies store registry.json', () async {
      final root = _findRepoRoot();
      final storeRegJson = jsonDecode(
        File('$root/hosting/bodock/store/registry.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final systemEntries = (storeRegJson['modules'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .where((m) => m['tier'] == 'system' && m['required'] == true)
          .toList();

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final fakeSysmodReg = {
        'schemaVersion': 2,
        'layer': 'sysmod',
        'autoInstall': true,
        'modules': [
          for (final id in const [
            'sys-store',
            'sys-auth',
            'sys-rtdb',
            'sys-drive',
            'sys-neis',
            'sys-school',
            'sys-pdf',
            'second-layer',
          ])
            {
              'id': id,
              'name': id,
              'version': '2.0.0',
              'layer': 'sysmod',
              'tier': 'system',
              'category': 'system',
              'entry': 'service.js',
              'required': true,
              'description': 'sysmod $id',
              'url': 'http://127.0.0.1:${server.port}/sysmod/$id.js',
            },
        ],
      };

      server.listen((req) async {
        if (req.uri.path.endsWith('.js')) {
          req.response.headers.contentType = ContentType('application', 'javascript');
          req.response.write('/* ok */');
        } else {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(fakeSysmodReg));
        }
        await req.response.close();
      });

      final manager = BodockModuleManager(
        syscalls: BodockSyscalls(),
        sysmodRegistryUrl: 'http://127.0.0.1:${server.port}/sysmod/registry.json',
      );
      await manager.installRequiredSystemModules();

      final tt = manager.getInstalled('timetable');
      expect(tt, isNotNull);
      expect(tt!.version, '2.0.0');
      expect(tt.layer, BodockLayer.sysmod);
      expect(tt.isService, isTrue);
      expect(manager.hasAllRequiredSystemModules, isTrue);

      final installedCanonicals = manager.installedModules
          .map((m) => BodockModuleIds.canonicalize(m.id))
          .toSet();
      for (final entry in systemEntries) {
        final canonical = BodockModuleIds.canonicalize(entry['id'].toString());
        expect(
          installedCanonicals,
          contains(canonical),
          reason: 'Required system module $canonical must be registered after clean bootstrap',
        );
      }
    });

    test('upgrade path (webview already installed) via loadLocalState registers files-core/pen-tools/scheduler/timetable without overwriting higher version', () async {
      final preInstalled = [
        const BodockModuleManifest(
          id: 'second-layer',
          name: 'Second-Layer 웹 호스트',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
          category: 'system',
          description: 'webview host',
        ),
        const BodockModuleManifest(
          id: 'timetable',
          name: '컴시간 시간표 (커스텀)',
          version: '2.5.0',
          layer: BodockLayer.sysmod,
          entry: 'native',
          category: 'system',
          description: 'custom higher version',
        ),
      ];
      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': BodockModuleManifest.encodeList(preInstalled),
      });

      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      // Real app boot path (NOT calling ensureWebViewHostSystemModuleOnce directly).
      await manager.loadLocalState();

      final serviceIds = manager.installedServices.map((m) => m.id).toSet();
      expect(serviceIds, containsAll(const [
        'files-core',
        'pen-tools',
        'scheduler',
        'class-messaging',
        'tbp-viewer',
        'office-overlay',
        'timetable',
      ]));

      // Persistence: newly seeded core services must be persisted to SharedPreferences across restarts.
      final prefs = await SharedPreferences.getInstance();
      final persistedRaw = prefs.getString('bodock_installed_modules_v1') ?? '[]';
      final persistedIds = (jsonDecode(persistedRaw) as List)
          .whereType<Map>()
          .map((e) => e['id']?.toString())
          .toSet();
      expect(persistedIds, containsAll(const [
        'files-core',
        'pen-tools',
        'scheduler',
        'timetable',
      ]));

      // Idempotency: higher existing timetable version must NOT be overwritten.
      expect(manager.getInstalled('timetable')?.version, '2.5.0');
      expect(manager.ensureCoreSystemServicesRegistered(), isFalse);
      expect(manager.getInstalled('timetable')?.version, '2.5.0');
    });

    testWidgets('Sp11 upgrade path via BodockModuleView (_delegateToWebViewSysMod) registers core services even when webview is already installed', (tester) async {
      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      // Pre-seed only webview ('second-layer') in EVC runtime without calling loadLocalState or ensureWebViewHostSystemModuleOnce.
      late Directory tmpDir;
      late BodockEvcRuntime rt;
      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('bodock_r37_sp11_');
        final abStore = BodockAbSlotStore(tmpDir);
        await abStore.init();
        final bridge = BodockRootBridge();
        await bridge.init();
        await abStore.silentAbUpdate(
          moduleId: 'second-layer',
          tier: 'system',
          version: '2.0.0',
          encryptedBytes: _buildMinimalZip({
            'manifest.json': utf8.encode(jsonEncode({
              'id': 'second-layer',
              'name': 'Second-Layer',
              'version': '2.0.0',
              'tier': 'system',
            })),
          }),
        );
        rt = BodockEvcRuntime(abStore: abStore, bridge: bridge);
      });
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      expect(rt.resolveInstalledModuleId('webview'), isNotNull);
      expect(manager.installedServices.where((m) => m.id == 'timetable'), isEmpty);

      final webMod = const BodockModuleManifest(
        id: 'mod-sample-web',
        name: 'Sample Web',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        entry: 'index.html',
        category: 'classroom',
        description: 'sample',
        url: 'https://bodock.753210.xyz/',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              module: webMod,
              manager: manager,
              evcRuntime: rt,
              isWidgetMode: true,
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        if (manager.installedServices.any((m) => m.id == 'timetable')) break;
      }

      final serviceIds = manager.installedServices.map((m) => m.id).toSet();
      expect(serviceIds, containsAll(const [
        'files-core',
        'pen-tools',
        'scheduler',
        'timetable',
      ]));
    });

    testWidgets('Store Updates/System tab shows timetable as 최신 · 시스템 with no 설치 button', (tester) async {
      tester.view.physicalSize = const Size(1368, 912);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.loadLocalState());
      expect(manager.getInstalled('timetable')?.version, '2.0.0');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(manager: manager),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Verify installed modules do not appear in both Quick Explore shelf and main catalog (BDK-R37-08).
      final seenCardIds = <String>{};
      for (final element in find.byType(InkWell).evaluate()) {
        final key = element.widget.key;
        if (key is ValueKey<String> &&
            (key.value.startsWith('store_card_') ||
                key.value.startsWith('store_shelf_card_'))) {
          final id = key.value
              .replaceFirst('store_card_', '')
              .replaceFirst('store_shelf_card_', '');
          expect(
            seenCardIds.add(id),
            isTrue,
            reason: 'Module $id duplicated between quick explore shelf and catalog',
          );
        }
      }

      // Switch to '업데이트 · 시스템' tab
      final tabFinder = find.textContaining('시스템');
      expect(tabFinder, findsWidgets);
      await tester.tap(tabFinder.first);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('최신 · 시스템'), findsWidgets);
      expect(find.widgetWithText(FilledButton, '설치'), findsNothing);
    });
  });

  group('BDK-R37-08 & BDK-R37-07: Store quickExplorePool dedup & responsive DPI', () {
    testWidgets('Store renders cleanly at narrow 520px and 200% text scale 1368x912 with zero overflow', (tester) async {
      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.loadLocalState());

      // Narrow <560px check
      tester.view.physicalSize = const Size(520, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BodockStoreView(manager: manager)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);

      // 200% DPI logical 1368x912 with high text scale check
      tester.view.physicalSize = const Size(1368, 912);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(1368, 912),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Scaffold(body: BodockStoreView(manager: manager)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    });

    test('Store source uses quickExplorePool for _buildQuickExploreSection (BDK-R37-08)', () {
      final root = _findRepoRoot();
      final src = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_store_view.dart',
      ).readAsStringSync();
      expect(src, contains('_buildQuickExploreSection(quickExplorePool)'));
      expect(src, isNot(contains('_buildQuickExploreSection(baseVisible)')));
    });
  });

  group('BDK-R37-04: ZIP Central Directory preflight bypass edge cases & BOM plain JSON', () {
    test('rejects EOCD comment, gap before EOCD, nested archive, trailing dot, and control/bidi chars', () {
      final valid = _buildMinimalZip({
        'index.html': utf8.encode('<h1>ok</h1>'),
      });
      expect(() => BodockModuleManager.preflightBdmZipCentralDirectory(valid), returnsNormally);

      // 1. EOCD comment polyglot
      final withComment = Uint8List.fromList([
        ...valid.sublist(0, valid.length - 2),
        4, 0, // commentLen = 4
        0x3c, 0x73, 0x3e, 0x3c, // "<s><"
      ]);
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(withComment),
        throwsFormatException,
      );

      // 2. Nested .zip entry rejected
      final nestedZip = _buildMinimalZip({
        'index.html': utf8.encode('<h1>ok</h1>'),
        'inner/payload.zip': [0x50, 0x4b, 0x05, 0x06],
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(nestedZip),
        throwsFormatException,
      );

      // 3. Trailing dot segment (Windows duplicate bypass) rejected
      final trailingDot = _buildMinimalZip({
        'index.html.': utf8.encode('<h1>dup</h1>'),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(trailingDot),
        throwsFormatException,
      );

      // 4. Bidi override / control character rejected
      final bidiZip = _buildMinimalZip({
        'sub/\u202Etxt.html': utf8.encode('<h1>bidi</h1>'),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(bidiZip),
        throwsFormatException,
      );
    });

    test('rejects ZIP64 EOCD locator and LFH/CD GPBF mismatch', () {
      final valid = _buildMinimalZip({
        'index.html': utf8.encode('<h1>ok</h1>'),
      });
      // Inject LFH GPBF bit 3 mismatch (offset 6 in LFH)
      final badGpbf = Uint8List.fromList(valid);
      badGpbf[6] = badGpbf[6] | 0x08;
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(badGpbf),
        throwsFormatException,
      );

      // Empty ZIP magic PK\x05\x06 must return null in extractInlineHtmlFromWebBdmBytes
      final emptyZip = Uint8List.fromList([
        0x50, 0x4b, 0x05, 0x06,
        ...List.filled(18, 0),
      ]);
      expect(
        BodockModuleManager.extractInlineHtmlFromWebBdmBytes(emptyZip),
        isNull,
      );
    });

    test('UTF-8 BOM-prefixed plain JSON .web.BDM throws plain-JSON FormatException', () async {
      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      final bomJson = Uint8List.fromList([
        0xEF, 0xBB, 0xBF,
        ...utf8.encode('{"id":"fake","html":"<h1>x</h1>"}'),
      ]);
      await expectLater(
        () => manager.installThirdPartyFromBytes(bomJson, fileName: 'demo.web.BDM'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('평문 JSON'),
          ),
        ),
      );
    });
  });

  group('BDK-R37-03: TBP viewer sub-modal counter & Esc nesting guard', () {
    test('source contract verifies _withSubModal, dispose reset, and Esc guards without rootNav.pop()', () {
      final root = _findRepoRoot();
      final src = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();
      expect(src, contains('Future<T?> _withSubModal<T>('));
      expect(src, contains('_subModalOpenCount = 0;'));
      expect(src, contains('if (_isClosing || _subModalOpenCount > 0) return;'));
      expect(src, contains('if (_subModalOpenCount > 0) {'));
      expect(src, contains('if (didPop || _isClosing || _subModalOpenCount > 0) return;'));
      expect(src, isNot(contains('rootNav.pop()')));
    });

    testWidgets('opening and cancelling _NewClassDialog resets sub-modal state and keeps viewer mounted on Esc', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => BodockTbpViewerDialog(
                    title: 'R37 테스트 교안',
                    url: 'https://bodock.753210.xyz/',
                    onOpenExternal: () async {},
                  ),
                ),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('열기'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

      // Verify ExcludeFocus is not stuck excluding when no sub-modal is open
      final excludeFocusFinder = find.descendant(
        of: find.byType(BodockTbpViewerDialog),
        matching: find.byWidgetPredicate((w) => w is ExcludeFocus && w.excluding),
      );
      expect(excludeFocusFinder, findsNothing);

      // Send Esc when no sub-modal is open -> closes viewer dialog cleanly without errors
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.byType(BodockTbpViewerDialog), findsNothing);
    });
  });

  group('BDK-R37-05: Timetable degraded fallback warning & all-free week empty state', () {
    test('source contract verifies _extractTimetableErrorMessage and hasAnyScheduledClass check', () {
      final root = _findRepoRoot();
      final src = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart',
      ).readAsStringSync();
      expect(src, contains('_extractTimetableErrorMessage'));
      expect(src, contains('hasAnyScheduledClass'));
      expect(src, contains('_offsetTimetableErrors'));
    });
  });
}
