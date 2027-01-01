@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _buildTestZip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<BodockModuleManager> _createManagerWithAbStore(
  Directory tempDir, {
  http.Client? httpClient,
  Map<String, Object> initialPrefs = const <String, Object>{},
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final store = BodockAbSlotStore(Directory('${tempDir.path}/ab'));
  final bridge = BodockRootBridge();
  await store.init();
  await bridge.init();
  final runtime = BodockEvcRuntime(abStore: store, bridge: bridge);
  final manager = BodockModuleManager()
    ..configureModuleHttpClientForTest(
      httpClient ?? MockClient((_) async => http.Response('{"modules":[]}', 200)),
    )
    ..attachEvcRuntime(runtime);
  await manager.loadLocalState();
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R42-01: Generalized SSoT across all system & non-native modules', () {
    test('isModuleRunnable & isSystemModuleRunnable require real disk/slot artifacts', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_ssot_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final validDir = Directory('${tempDir.path}/valid_web_dir')..createSync();
      File('${validDir.path}/index.html').writeAsStringSync('<h1>ok</h1>');
      final validManifest = BodockModuleManifest(
        id: 'com.example.valid',
        name: 'Valid Web',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        entry: 'index.html',
        tier: BodockTier.third,
        localPath: validDir.path,
      );
      final stalePrefs = <Map<String, dynamic>>[
        validManifest.toJson(),
        for (final id in BodockModuleIds.systemModules)
          BodockModuleManifest(
            id: id,
            name: id,
            version: '1.0.0',
            layer: BodockLayer.sysmod,
            entry: 'index.evc',
            tier: BodockTier.system,
            format: 'sys.BDM',
            downloadUrl: 'https://store.bodock.kr/modules/$id.sys.BDM',
          ).toJson(),
        BodockModuleManifest(
          id: 'com.example.web',
          name: 'Web Mod',
          version: '1.0.0',
          layer: BodockLayer.thirdmod,
          entry: 'index.html',
          tier: BodockTier.third,
          localPath: '${tempDir.path}/missing_web_dir',
        ).toJson(),
      ];

      final manager = await _createManagerWithAbStore(
        tempDir,
        initialPrefs: <String, Object>{
          'bodock_installed_modules_v1': jsonEncode(stalePrefs),
        },
      );
      addTearDown(manager.dispose);

      // Every system module has a prefs record, but 0 active slots in abStore.
      for (final id in BodockModuleIds.systemModules) {
        expect(manager.isSystemModuleRunnable(id), isFalse, reason: '$id has no slot');
      }
      expect(manager.isModuleRunnable('webview'), isFalse, reason: 'webview requires sys.BDM slot');
      expect(manager.hasAllRequiredSystemModules, isFalse);

      // Non-native web.BDM whose localPath is missing on disk is not runnable.
      expect(manager.isModuleRunnable('com.example.web'), isFalse);

      // Non-native web.BDM with existing localPath IS runnable.
      expect(
        manager.isModuleRunnable('com.example.valid', manifest: validManifest),
        isTrue,
      );

      // reconcileInstalledStateWithDisk(pruneMissing: true) prunes stale records.
      final missing = await manager.reconcileInstalledStateWithDisk(
        pruneMissing: true,
      );
      expect(missing, contains('webview'));
      expect(missing, contains('com.example.web'));
      expect(
        manager.installedModules.any((m) => m.id == 'com.example.web'),
        isFalse,
      );
      expect(manager.hasAllRequiredSystemModules, isFalse);
    });

    test('ensureWebViewHostSystemModuleOnce deduplicates concurrent registry fetches', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_wv_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      var registryCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path.contains('registry.json')) {
          registryCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return http.Response(jsonEncode({'modules': <Object>[]}), 200);
        }
        return http.Response('not found', 404);
      });

      final manager = await _createManagerWithAbStore(tempDir, httpClient: client);
      addTearDown(manager.dispose);

      await Future.wait(<Future<void>>[
        manager.ensureWebViewHostSystemModuleOnce(),
        manager.ensureWebViewHostSystemModuleOnce(),
        manager.ensureWebViewHostSystemModuleOnce(),
      ]);
      // 1 deduplicated cycle checks primary sysmod mirrors (<=2) + primary store mirrors (<=2) = <=4, not 3x concurrent cycles (12)
      expect(registryCalls, lessThanOrEqualTo(4));
    });
  });

  group('BDK-R42-02: Bidirectional generational merge in BodockSafePrefsGuard', () {
    test('Sp10 R39->R40: completed split wins over non-empty pre-OOBE canonical while preserving unique canonical keys', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_sp10_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      BodockSafePrefsGuard.clearDiagnosticsForTesting();

      final canonical = '${tempDir.path}/com.launcher3/Bo-dock/shared_preferences.json';
      final split = '${tempDir.path}/com.launcher3/Bodock/shared_preferences.json';
      File(canonical).parent.createSync(recursive: true);
      File(split).parent.createSync(recursive: true);

      // R40 created a non-empty canonical file before OOBE completed.
      File(canonical).writeAsStringSync(
        jsonEncode({
          'flutter.bodock_oobe_profile_v1': jsonEncode({'oobeCompleted': false}),
          'flutter.r40_unique_flag': 'keep-me',
        }),
        flush: true,
      );
      // R39 split directory has completed OOBE + school info.
      File(split).writeAsStringSync(
        jsonEncode({
          'flutter.bodock_oobe_profile_v1': jsonEncode({
            'oobeCompleted': true,
            'schoolName': '보독초등학교',
            'updatedAtMs': 1760000000000,
          }),
          'flutter.r39_saved_note': '수업 메모',
        }),
        flush: true,
      );

      final changed = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(changed, isTrue);

      final merged =
          jsonDecode(File(canonical).readAsStringSync()) as Map<String, dynamic>;
      final profile = jsonDecode(
        merged['flutter.bodock_oobe_profile_v1'] as String,
      ) as Map<String, dynamic>;
      expect(profile['oobeCompleted'], isTrue);
      expect(profile['schoolName'], '보독초등학교');
      expect(merged['flutter.r39_saved_note'], '수업 메모');
      expect(merged['flutter.r40_unique_flag'], 'keep-me');
      expect(merged[BodockSafePrefsGuard.splitMergedMtimeKey], isA<int>());
      expect(merged[BodockSafePrefsGuard.splitMergedLengthKey], isA<int>());

      // Idempotent on second launch even if user resets OOBE in canonical!
      merged['flutter.bodock_oobe_profile_v1'] =
          jsonEncode({'oobeCompleted': false});
      File(canonical).writeAsStringSync(jsonEncode(merged), flush: true);

      final secondRun = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(secondRun, isFalse);
      final afterSecond =
          jsonDecode(File(canonical).readAsStringSync()) as Map<String, dynamic>;
      final afterProfile = jsonDecode(
        afterSecond['flutter.bodock_oobe_profile_v1'] as String,
      ) as Map<String, dynamic>;
      expect(afterProfile['oobeCompleted'], isFalse);
    });

    test('quarantines corrupt split file without damaging healthy canonical', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_csplit_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      BodockSafePrefsGuard.clearDiagnosticsForTesting();

      final canonical = '${tempDir.path}/com.launcher3/Bo-dock/shared_preferences.json';
      final split = '${tempDir.path}/com.launcher3/Bodock/shared_preferences.json';
      File(canonical).parent.createSync(recursive: true);
      File(split).parent.createSync(recursive: true);

      const healthy = '{"flutter.ok":true}';
      File(canonical).writeAsStringSync(healthy, flush: true);
      File(split).writeAsBytesSync(Uint8List(64), flush: true); // all-NUL corrupt

      final changed = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(changed, isFalse);
      expect(File(canonical).readAsStringSync(), healthy);
      final splitFiles =
          File(split).parent.listSync().map((e) => e.path).toList();
      expect(splitFiles.any((p) => p.contains('.corrupt-')), isTrue);
      expect(BodockSafePrefsGuard.lastRecovery?.reason, 'split_all_nul');
    });

    test('refuses migration when split parent directory is a symlink', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_symdir_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final realTargetDir = Directory('${tempDir.path}/real_outside')..createSync();
      File('${realTargetDir.path}/shared_preferences.json')
          .writeAsStringSync('{"flutter.ok":true}', flush: true);

      final companyDir = Directory('${tempDir.path}/com.launcher3')..createSync();
      final splitLinkDir = Link('${companyDir.path}/Bodock')
        ..createSync(realTargetDir.path);
      final canonical = '${companyDir.path}/Bo-dock/shared_preferences.json';

      final changed = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: '${splitLinkDir.path}/shared_preferences.json',
      );
      expect(changed, isFalse);
      expect(File(canonical).existsSync(), isFalse);
    });
  });

  group('BDK-R42-03: BDM/ZIP security, redirect hardening & Store view', () {
    test('BodockBdmPackageReader rejects path-traversal module IDs and duplicate entries', () {
      final badIdZip = _buildTestZip(<String, List<int>>{
        'manifest.json': utf8.encode(jsonEncode({
          'id': '../evil',
          'name': 'Evil',
          'version': '1.0.0',
          'tier': 'thirdparty',
        })),
        'index.html': utf8.encode('<h1>evil</h1>'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(badIdZip),
        throwsA(isA<BodockBdmPackageException>()),
      );

      // Duplicate canonical entries
      final dupArchive = Archive()
        ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')))
        ..addFile(ArchiveFile('./manifest.json', 2, utf8.encode('{}')));
      final dupBytes = Uint8List.fromList(ZipEncoder().encode(dupArchive));
      expect(
        () => BodockBdmPackageReader.readZipBytes(dupBytes),
        throwsA(isA<BodockBdmPackageException>()),
      );
    });

    test('bodockHttpGet rejects HTTPS->HTTP downgrade and non-http(s) redirects', () async {
      final downgradeClient = MockClient((req) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'http://insecure.example.com/payload.bdm'},
        );
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://secure.example.com/manifest.json'),
          client: downgradeClient,
          maxBytes: 1024 * 1024,
        ),
        throwsA(isA<FormatException>()),
      );

      final fileSchemeClient = MockClient((req) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'file:///etc/passwd'},
        );
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://secure.example.com/manifest.json'),
          client: fileSchemeClient,
          maxBytes: 1024 * 1024,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    testWidgets('BodockStoreView renders cleanly with bounded pump', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_dlg_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final manager = await tester.runAsync(() => _createManagerWithAbStore(tempDir));
      addTearDown(manager!.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(manager: manager),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BodockStoreView), findsOneWidget);
    });
  });

  group('BDK-R42-04: TBP Viewer bookmark dedupe, JS-safe digest, dHash script & LinkStore', () {
    test('BodockTbpViewerStateData.mergeWithCloud deduplicates and sorts bookmarks', () {
      const local = BodockTbpViewerStateData(
        bookmarks: <BodockTbpBookmark>[
          BodockTbpBookmark(page: 5, label: '5쪽 로컬', createdAtMs: 200),
          BodockTbpBookmark(page: 2, label: '2쪽 로컬', createdAtMs: 100),
          BodockTbpBookmark(page: 5, label: '5쪽 구버전', createdAtMs: 150),
        ],
      );
      const remote = BodockTbpViewerStateData(
        bookmarks: <BodockTbpBookmark>[
          BodockTbpBookmark(page: 3, label: '3쪽 클라우드', createdAtMs: 300),
          BodockTbpBookmark(page: 2, label: '2쪽 클라우드 최신', createdAtMs: 500),
          BodockTbpBookmark(page: 10, label: '10쪽', createdAtMs: 400),
        ],
      );
      final merged = BodockTbpViewerStateData.mergeWithCloud(local, remote);
      expect(merged.bookmarks.map((b) => b.page).toList(), <int>[2, 3, 5, 10]);
      expect(
        merged.bookmarks.firstWhere((b) => b.page == 2).label,
        '2쪽 클라우드 최신',
      );
      expect(
        merged.bookmarks.firstWhere((b) => b.page == 5).label,
        '5쪽 로컬',
      );
    });

    test('BodockTbpAnnotationStore.stableUrlDigest returns deterministic 8-char hex', () {
      final a = BodockTbpAnnotationStore.stableUrlDigest('https://textbook.example.com/ch1');
      final b = BodockTbpAnnotationStore.stableUrlDigest('https://textbook.example.com/ch1');
      final c = BodockTbpAnnotationStore.stableUrlDigest('https://textbook.example.com/ch2');
      expect(a, matches(RegExp(r'^[0-9a-f]{8}$')));
      expect(a, equals(b));
      expect(a, isNot(equals(c)));
    });

    test('BodockTbpDhashEngine.buildHashJsScript defines unconditional __bstCleanup', () {
      final js = BodockTbpDhashEngine.buildHashJsScript();
      expect(js, contains('window.__bstCleanup = function()'));
    });

    test('BodockTbpLinkStore serializes concurrent upsertLink calls without losing records', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_links_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = BodockTbpLinkStore(
        filePathOverride: '${tempDir.path}/tbp_links.json',
      );
      final nowMs = DateTime.utc(2026, 12, 26).millisecondsSinceEpoch;
      await Future.wait(<Future<void>>[
        for (var i = 0; i < 6; i++)
          store.upsertLink(
            BodockTbpLink(
              id: 'link_$i',
              title: '교과서 $i',
              url: 'https://example.com/book/$i',
              createdAtMs: nowMs + i,
            ),
          ),
      ]);

      final loaded = await store.loadLinks();
      expect(loaded.length, 6);
      expect(loaded.map((e) => e.id).toSet().length, 6);
    });
  });

  group('BDK-R42-05: CP949 JSON delimiter preservation', () {
    test('BodockCp949Decoder preserves trailing ASCII JSON delimiters after invalid lead byte', () {
      // 0x80 is an invalid CP949 lead byte, followed by ASCII '"' (0x22) and '}' (0x7D)
      final decoded = BodockCp949Decoder.decodeCp949Only(<int>[
        0x7B, // '{'
        0x22, // '"'
        0x61, // 'a'
        0x22, // '"'
        0x3A, // ':'
        0x22, // '"'
        0x80, // invalid lead byte
        0x22, // '"' must NOT be swallowed!
        0x7D, // '}'
      ]);
      expect(decoded, endsWith('"}'));
      expect(() => jsonDecode(decoded), returnsNormally);
    });
  });

  group('BDK-R42-06: Auth generation & commutative task merge', () {
    test('disconnectCloudSession increments classroomAuthGeneration', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r42_auth_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final manager = await _createManagerWithAbStore(tempDir);
      addTearDown(manager.dispose);

      final beforeGen = manager.classroomAuthGeneration;
      await manager.disconnectCloudSession();
      expect(manager.classroomAuthGeneration, greaterThan(beforeGen));
    });

    test('BodockClassTaskSync.merge is commutative on equal updatedAt timestamps', () {
      const ts = 1766743200000;
      final itemA = <String, dynamic>{
        'id': 'task_tie',
        'title': '수학 익힘책 10쪽',
        'done': false,
        'updatedAt': ts,
      };
      final itemB = <String, dynamic>{
        'id': 'task_tie',
        'title': '수학 익힘책 12쪽',
        'done': true,
        'updatedAt': ts,
      };

      final ab = BodockClassTaskSync.merge(
        localItems: <Map<String, dynamic>>[itemA],
        localTombstones: const <String, int>{},
        remote: BodockClassTasksSnapshot(
          exists: true,
          items: <Map<String, dynamic>>[itemB],
          tombstones: const <String, int>{},
        ),
        nowMs: ts + 1000,
      );
      final ba = BodockClassTaskSync.merge(
        localItems: <Map<String, dynamic>>[itemB],
        localTombstones: const <String, int>{},
        remote: BodockClassTasksSnapshot(
          exists: true,
          items: <Map<String, dynamic>>[itemA],
          tombstones: const <String, int>{},
        ),
        nowMs: ts + 1000,
      );

      expect(ab.items.length, 1);
      expect(ba.items.length, 1);
      expect(ab.items.first['title'], equals(ba.items.first['title']));
      expect(ab.items.first['done'], equals(ba.items.first['done']));
    });
  });
  group('R4-01: Binary package download Accept-Encoding: identity & ZIP magic-byte-first HTML guard', () {
    test(r'installModule accepts valid ZIP (PK\x03\x04) even with text/html header and sends Accept-Encoding: identity', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r401_zip_');
      const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return tempDir.path;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, null);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      String? capturedAcceptEncoding;
      final zipBytes = _buildTestZip(<String, List<int>>{
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'sys-store',
          'name': 'Store Core',
          'version': '2.0.0',
          'layer': 'sysmod',
          'entry': 'service.js',
        })),
        'service.js': utf8.encode('/* sys-store ok */'),
      });

      final client = MockClient((req) async {
        capturedAcceptEncoding =
            req.headers['Accept-Encoding'] ?? req.headers['accept-encoding'];
        return http.Response.bytes(
          zipBytes,
          200,
          headers: const <String, String>{
            'content-type': 'text/html; charset=utf-8',
          },
        );
      });

      final manager = await _createManagerWithAbStore(tempDir, httpClient: client);
      addTearDown(manager.dispose);

      final manifest = BodockModuleManifest(
        id: 'sys-store',
        name: 'Store Core',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        entry: 'service.js',
        downloadUrl: 'https://bdo.753210.xyz/sysmod/sys-store.bodock',
        sha256: BodockModuleCrypto.sha256Hex(zipBytes),
      );

      final installed = await manager.installModule(manifest);
      expect(installed.id, 'sys-store');
      expect(capturedAcceptEncoding, 'identity');
      expect(installed.localPath, isNotNull);
      expect(Directory(installed.localPath!).existsSync(), isTrue);
    });

    test('installModule still rejects genuine HTML error page on legacy .bodock download', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r401_html_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final client = MockClient((req) async {
        return http.Response(
          '<!DOCTYPE html><html><body><h1>404 Not Found</h1></body></html>',
          200,
          headers: const <String, String>{
            'content-type': 'text/html; charset=utf-8',
          },
        );
      });

      final manager = await _createManagerWithAbStore(tempDir, httpClient: client);
      addTearDown(manager.dispose);

      const manifest = BodockModuleManifest(
        id: 'sys-store',
        name: 'Store Core',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        entry: 'service.js',
        downloadUrl: 'https://bdo.753210.xyz/sysmod/sys-store.bodock',
      );

      await expectLater(
        manager.installModule(manifest),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
