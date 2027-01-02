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
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => tempDir.path);
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  final manager = BodockModuleManager();
  if (httpClient != null) {
    manager.configureModuleHttpClientForTest(httpClient);
  }
  await manager.loadLocalState();
  addTearDown(manager.dispose);
  return manager;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R43-01: R4-01 gzip/magic-byte guard & bodockHttpGet redirect security', () {
    test('bodockHttpGet enforces redirect guards even when maxBytes is null', () async {
      final downgradeClient = MockClient((req) async {
        return http.Response('', 302, headers: {'location': 'http://insecure.example.com/a'});
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://secure.example.com/a'),
          client: downgradeClient,
          retries: 0,
        ),
        throwsA(isA<FormatException>()),
      );

      final schemeClient = MockClient((req) async {
        return http.Response('', 302, headers: {'location': 'file:///etc/passwd'});
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://secure.example.com/a'),
          client: schemeClient,
          retries: 0,
        ),
        throwsA(isA<FormatException>()),
      );

      final loopClient = MockClient((req) async {
        if (req.url.path == '/a') {
          return http.Response('', 302, headers: {'location': 'https://secure.example.com/b'});
        }
        return http.Response('', 302, headers: {'location': 'https://secure.example.com/a'});
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://secure.example.com/a'),
          client: loopClient,
          retries: 0,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('bodockHttpGet strips Authorization and Cookie on cross-origin redirect', () async {
      final seenHeaders = <Map<String, String>>[];
      final client = MockClient((req) async {
        seenHeaders.add(Map<String, String>.from(req.headers));
        if (req.url.host == 'api.example.com') {
          return http.Response('', 302, headers: {'location': 'https://cdn.other.example.com/file'});
        }
        return http.Response('ok', 200);
      });

      final resp = await bodockHttpGet(
        Uri.parse('https://api.example.com/start'),
        headers: const {
          'Authorization': 'Bearer secret-token',
          'Cookie': 'sid=123',
        },
        client: client,
        retries: 0,
      );
      expect(resp.statusCode, 200);
      expect(seenHeaders.length, 2);
      expect(seenHeaders[0]['Authorization'], 'Bearer secret-token');
      expect(seenHeaders[1].keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(seenHeaders[1].keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
    });

    test('ensureBdmStagedForExecution rejects genuine HTML and BOM-prefixed HTML', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_stage_html_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final bomHtml = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('<!DOCTYPE html><html><body>SPA</body></html>')];
      final mockClient = MockClient((req) async {
        expect(req.headers['Accept-Encoding'], equals('identity'));
        return http.Response.bytes(
          bomHtml,
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final manager = await _createManagerWithAbStore(tempDir, httpClient: mockClient);

      const mod = BodockModuleManifest(
        id: 'com.test.stagehtml',
        name: 'StageHtml',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        entry: 'index.html',
        category: 'tools',
        downloadUrl: 'https://example.com/stage.web.BDM',
      );
      await expectLater(
        manager.ensureBdmStagedForExecution(mod),
        throwsA(isA<FormatException>()),
      );
    });

    test('installModule accepts gzip-wrapped valid ZIP even with text/html content-type', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_gzip_zip_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final zipBytes = _buildTestZip({
        'manifest.json': utf8.encode('{"id":"com.test.gzipzip","name":"GzipZip","version":"1.0.0","entry":"index.html"}'),
        'index.html': utf8.encode('<html><body>ok</body></html>'),
      });
      final gzippedZip = gzip.encode(zipBytes);

      final mockClient = MockClient((req) async {
        expect(req.headers['Accept-Encoding'], equals('identity'));
        return http.Response.bytes(
          gzippedZip,
          200,
          headers: {
            'content-type': 'text/html; charset=utf-8',
            'content-encoding': 'gzip',
          },
        );
      });
      final manager = await _createManagerWithAbStore(tempDir, httpClient: mockClient);

      final mod = BodockModuleManifest(
        id: 'com.test.gzipzip',
        name: 'GzipZip',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        entry: 'index.html',
        category: 'tools',
        downloadUrl: 'https://example.com/gzipzip.bodock',
        sha256: BodockModuleCrypto.sha256Hex(zipBytes),
      );
      final installed = await manager.installModule(mod);
      expect(installed.id, 'com.test.gzipzip');
    });

    test('isPlainZipWebBdmBytes accepts PK\\x05\\x06 EOCD magic and rejects 0-byte/truncated', () {
      const mod = BodockModuleManifest(
        id: 'com.test.eocd',
        name: 'Eocd',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        entry: 'index.html',
        category: 'tools',
      );
      expect(
        BodockModuleManager.isPlainZipWebBdmBytes(
          mod,
          Uint8List.fromList([0x50, 0x4B, 0x05, 0x06]),
        ),
        isTrue,
      );
      expect(BodockModuleManager.isPlainZipWebBdmBytes(mod, Uint8List(0)), isFalse);
      expect(
        BodockModuleManager.isPlainZipWebBdmBytes(mod, Uint8List.fromList([0x50, 0x4B])),
        isFalse,
      );
    });
  });

  group('BDK-R43-02: Module SSoT, mod-randomdock, uninstall tombstone & AB store recovery', () {
    test('mod-randomdock requires installed state (no false positive from catalog manifest) and survives disk reconciliation without AB slot', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_randomdock_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final manager = await _createManagerWithAbStore(tempDir);
      final catalogRandom = manager.findModuleById('mod-randomdock');
      expect(catalogRandom, isNotNull);

      // Not installed yet -> must NOT falsely report runnable even when catalog manifest is passed.
      expect(
        manager.isModuleRunnable('mod-randomdock', manifest: catalogRandom),
        isFalse,
      );

      // Install native-integrated mod-randomdock (no ab_slots entry created by design).
      await manager.installModule(catalogRandom!);
      expect(manager.isModuleRunnable('mod-randomdock'), isTrue);

      // Disk reconciliation must NOT prune native-integrated mod-randomdock.
      final pruned = await manager.reconcileInstalledStateWithDisk(pruneMissing: true);
      expect(pruned, isNot(contains('mod-randomdock')));
      expect(manager.isModuleRunnable('mod-randomdock'), isTrue);

      // User intentionally uninstalls mod-randomdock -> tombstone persisted, silentSync does not resurrect it.
      await manager.uninstallModule('mod-randomdock');
      expect(manager.getInstalled('mod-randomdock'), isNull);
      expect(manager.isModuleRunnable('mod-randomdock', manifest: catalogRandom), isFalse);

      final prefs = await SharedPreferences.getInstance();
      final tombstones = prefs.getStringList('bodock_uninstalled_modules_v1') ?? const [];
      expect(tombstones, contains(BodockModuleIds.canonicalize('mod-randomdock')));
    });

    test('BodockAbSlotStore rejects 0-byte slot files, recovers corrupt ab_index.json from .bak, and GCs orphan .tmp', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_abstore_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = BodockAbSlotStore(tempDir);
      await store.init();

      // Create valid ab_index.json + .bak and a 0-byte slot file.
      final validIndex = jsonEncode({
        'webview': {
          'id': 'webview',
          'tier': 'sys',
          'version': '1.0.0',
          'activeSlot': 'a',
          'sha256': 'a' * 64,
          'enabled': true,
        },
      });
      File('${tempDir.path}${Platform.pathSeparator}ab_index.json').writeAsStringSync('{corrupt_json');
      File('${tempDir.path}${Platform.pathSeparator}ab_index.json.bak').writeAsStringSync(validIndex);
      File('${tempDir.path}${Platform.pathSeparator}orphan.123.tmp').writeAsStringSync('leftover');
      final zeroSlot = File('${tempDir.path}${Platform.pathSeparator}webview_slot_a.sys.BDM');
      zeroSlot.writeAsBytesSync(const <int>[]);

      final store2 = BodockAbSlotStore(tempDir);
      await store2.init();

      // Orphan .tmp cleaned up
      expect(File('${tempDir.path}${Platform.pathSeparator}orphan.123.tmp').existsSync(), isFalse);
      // Corrupt ab_index.json quarantined and recovered from .bak
      expect(store2.getRecord('webview'), isNotNull);
      final corruptFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('ab_index.json.corrupt-'))
          .toList();
      expect(corruptFiles, isNotEmpty);

      // 0-byte slot file is rejected as invalid
      expect(await store2.hasValidActiveSlotFile('webview'), isFalse);

      // Non-empty slot file passes
      zeroSlot.writeAsBytesSync(<int>[0x42, 0x44, 0x45, 0x43, 0x01]);
      expect(await store2.hasValidActiveSlotFile('webview'), isTrue);
    });
  });

  group('BDK-R43-03: BodockSafePrefsGuard idempotency, ancestor symlink, profile merge & quarantine cap', () {
    test('no-change pass after initial copy stamps idempotency markers so subsequent OOBE reset is not resurrected', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_sp_idem_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final canonical = '${tempDir.path}/Bo-dock/shared_preferences.json';
      final split = '${tempDir.path}/Bodock/shared_preferences.json';
      Directory('${tempDir.path}/Bodock').createSync(recursive: true);
      File(split).writeAsStringSync(jsonEncode({
        'flutter.bodock_oobe_completed': true,
        'flutter.bodock_school_name': '보독초',
      }));

      // Initial migration copies split -> canonical byte-for-byte (R41 parity)
      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
          writeRecoveryLog: false,
        ),
        isTrue,
      );
      // Second startup no-change path stamps idempotency markers
      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
          writeRecoveryLog: false,
        ),
        isFalse,
      );

      // User resets OOBE in canonical (keeping the idempotency markers)
      final canonMap = Map<String, Object?>.from(
        jsonDecode(File(canonical).readAsStringSync()) as Map,
      );
      expect(canonMap[BodockSafePrefsGuard.splitMergedMtimeKey], isNotNull);
      canonMap['flutter.bodock_oobe_completed'] = false;
      BodockSafePrefsGuard.writeJsonAtomicSync(canonical, jsonEncode(canonMap));

      // Re-running migration must NOT resurrect oobeCompleted=true
      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
          writeRecoveryLog: false,
        ),
        isFalse,
      );
      final after = jsonDecode(File(canonical).readAsStringSync()) as Map;
      expect(after['flutter.bodock_oobe_completed'], isFalse);
    });

    test('refuses migration when grandparent ancestor directory is a symlink', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_sp_anc_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final outsideDir = Directory('${tempDir.path}/outside')..createSync();
      final outsideSplit = Directory('${outsideDir.path}/Bodock')..createSync();
      File('${outsideSplit.path}/shared_preferences.json').writeAsStringSync(
        jsonEncode({'flutter.bodock_oobe_completed': true}),
      );
      final linkParent = Link('${tempDir.path}/com.launcher3')..createSync(outsideDir.path);
      final canonical = '${tempDir.path}/real/Bo-dock/shared_preferences.json';
      final split = '${linkParent.path}/Bodock/shared_preferences.json';

      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
          writeRecoveryLog: false,
        ),
        isFalse,
      );
      expect(File(canonical).existsSync(), isFalse);
    });

    test('deep-merges OOBE profile fields instead of losing unique older fields and caps .corrupt-* files', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_sp_merge_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final canonical = '${tempDir.path}/Bo-dock/shared_preferences.json';
      final split = '${tempDir.path}/Bodock/shared_preferences.json';
      Directory('${tempDir.path}/Bo-dock').createSync(recursive: true);
      Directory('${tempDir.path}/Bodock').createSync(recursive: true);

      File(canonical).writeAsStringSync(jsonEncode({
        'flutter.bodock_oobe_completed': false,
        'flutter.bodock_oobe_profile_v1': jsonEncode({
          'teacherName': '김보독',
          'updatedAtMs': 1000,
        }),
      }));
      File(split).writeAsStringSync(jsonEncode({
        'flutter.bodock_oobe_completed': true,
        'flutter.bodock_oobe_profile_v1': jsonEncode({
          'schoolName': '보독중학교',
          'updatedAtMs': 2000,
        }),
      }));

      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
          writeRecoveryLog: false,
        ),
        isTrue,
      );
      final merged = jsonDecode(File(canonical).readAsStringSync()) as Map;
      final profile = jsonDecode(merged['flutter.bodock_oobe_profile_v1'] as String) as Map;
      expect(profile['schoolName'], '보독중학교');
      expect(profile['teacherName'], '김보독');

      // Quarantine retention cap (keepLatest = 5)
      final qFile = '${tempDir.path}/qtest/shared_preferences.json';
      Directory('${tempDir.path}/qtest').createSync(recursive: true);
      for (var i = 0; i < 8; i++) {
        File(qFile).writeAsStringSync('{corrupt_$i');
        BodockSafePrefsGuard.validateAndQuarantineFileSync(
          qFile,
          now: () => DateTime.utc(2026, 12, 26, 12, 0, i),
          writeRecoveryLog: false,
        );
      }
      final backups = Directory('${tempDir.path}/qtest')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(backups.length, lessThanOrEqualTo(5));
    });
  });

  group('BDK-R43-04: BDM/ZIP parser hardening & Store a11y', () {
    test('preflightBdmZipCentralDirectory allows small (<64KB) high-ratio JSON without false positive', () {
      final repetitiveJson = '{"pad":"${'a' * 12000}"}';
      final zipBytes = _buildTestZip({
        'manifest.json': utf8.encode(repetitiveJson),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(zipBytes),
        returnsNormally,
      );
    });

    test('BodockBdmPackageReader rejects ./ duplicate, trailing dot/space, bidi chars, and invalid UTF-8 HTML', () {
      expect(
        () => BodockBdmPackageReader.validateEntryPath('dir/file.'),
        throwsA(isA<BodockBdmPackageException>()),
      );
      expect(
        () => BodockBdmPackageReader.validateEntryPath('dir/\u202Eevil.js'),
        throwsA(isA<BodockBdmPackageException>()),
      );

      final dupZip = _buildTestZip({
        'a/manifest.json': utf8.encode('{}'),
        'a/./manifest.json': utf8.encode('{}'),
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(dupZip),
        throwsA(isA<BodockBdmPackageException>()),
      );

      final badUtf8WebZip = _buildTestZip({
        'manifest.json': utf8.encode(
          '{"id":"com.test.badutf8","name":"BadUtf8","version":"1.0.0","format":"web.BDM","entry":"index.html"}',
        ),
        'index.html': <int>[0xFF, 0xFE, 0x80, 0x81],
      });
      expect(
        () => BodockBdmPackageReader.readZipBytes(badUtf8WebZip),
        throwsA(isA<BodockBdmPackageException>()),
      );
    });

    testWidgets('BodockStoreView exposes localized Korean close tooltip', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_store_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      late BodockModuleManager manager;
      await tester.runAsync(() async {
        manager = await _createManagerWithAbStore(
          tempDir,
          httpClient: MockClient((_) async => http.Response('{"modules":[]}', 200)),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(seconds: 13));

      final closeBtn = tester.widget<IconButton>(
        find.byKey(const Key('bodock_store_close_button')),
      );
      expect(closeBtn.tooltip, '닫기');
    });
  });

  group('BDK-R43-05: TBP dHash degenerate guard, cleanup flag & LinkStore schema quarantine', () {
    test('BodockTbpPageDHash rejects blank all-zero/non-hex hashes while preserving gradient dHash', () {
      expect(
        BodockTbpPageDHash.hammingDistance('0000000000000000', '0000000000000000'),
        64,
      );
      expect(
        BodockTbpPageDHash.hammingDistance('+0123456789abcde', '0123456789abcdef'),
        64,
      );
      expect(
        BodockTbpPageDHash.hammingDistance('ffffffffffffffff', 'fffffffffffffffe'),
        1,
      );
    });

    test('BodockTbpDhashEngine.__bstCleanup resets __bstMutationObserverBound', () {
      final script = BodockTbpDhashEngine.buildHashJsScript();
      expect(script, contains('window.__bstMutationObserverBound = false;'));
    });

    test('BodockTbpLinkStore quarantines invalid root JSON schema on upsertLink', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_tbp_links_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final linkFile = File('${tempDir.path}${Platform.pathSeparator}tbp_links.json');
      linkFile.writeAsStringSync('{"unexpected": 123}');

      final store = BodockTbpLinkStore(filePathOverride: linkFile.path);
      final res = await store.upsertLink(
        BodockTbpLink(
          id: 'link-1',
          title: 'Test',
          url: 'https://example.com',
          createdAtMs: 1000,
        ),
      );
      expect(res.length, 1);
      final corruptFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('tbp_links.json.corrupt-'))
          .toList();
      expect(corruptFiles, isNotEmpty);
    });
  });

  group('BDK-R43-06: CP949 stray high byte, KST Monday rollover & Comcigan weekOffset bounds', () {
    test('BodockCp949Decoder does not swallow Hangul lead byte after stray 0xFF', () {
      // 0xFF (invalid lead) followed by 0xB0 0xA1 ('가')
      final decoded = BodockCp949Decoder.decodeCp949Only(const [0xFF, 0xB0, 0xA1]);
      expect(decoded, '가');
    });

    test('isTimetableCacheWeekStale rolls over cleanly at KST Monday 00:00 (Sun 15:00 UTC)', () {
      final priorWeekCache = <String, dynamic>{
        'weekFromYmd': '20261221',
        'weekToYmd': '20261225',
      };
      // Sun 2026-12-27 14:59 UTC == Sun 2026-12-27 23:59 KST (still week of 2026-12-21)
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(
          priorWeekCache,
          DateTime.utc(2026, 12, 27, 14, 59),
        ),
        isFalse,
      );
      // Sun 2026-12-27 15:00 UTC == Mon 2026-12-28 00:00 KST (new week 2026-12-28)
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(
          priorWeekCache,
          DateTime.utc(2026, 12, 27, 15, 0),
        ),
        isTrue,
      );
    });

    test('fetchDirectComciganWithFallback short-circuits weekOffset < 0 and > 4 with 0 HTTP calls', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_comcigan_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final manager = await _createManagerWithAbStore(tempDir);
      var calls = 0;
      manager.configureComciganForTest(
        httpClient: MockClient((req) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      final neg = await manager.fetchDirectComciganWithFallback(
        schoolCode: 12345,
        grade: 1,
        classNo: 1,
        weekOffset: -1,
      );
      final high = await manager.fetchDirectComciganWithFallback(
        schoolCode: 12345,
        grade: 1,
        classNo: 1,
        weekOffset: 5,
      );
      expect(neg['degraded'], isTrue);
      expect(high['degraded'], isTrue);
      expect(calls, 0);
    });
  });

  group('BDK-R43-07: Auth generation, disconnectCloudSession cleanup & BodockClassTaskSync commutativity', () {
    test('BodockClassTaskSync.merge is strictly commutative when updatedAt ties but dueDate differs', () {
      final a = <String, dynamic>{
        'id': 'task_tie',
        'title': '수학 과제',
        'subject': '수학',
        'dday': 'D-1',
        'dueDate': '2026-12-27',
        'priority': 'normal',
        'done': false,
        'updatedAt': 1700000000000,
      };
      final b = <String, dynamic>{
        'id': 'task_tie',
        'title': '수학 과제',
        'subject': '수학',
        'dday': 'D-1',
        'dueDate': '2026-12-28',
        'priority': 'normal',
        'done': false,
        'updatedAt': 1700000000000,
      };
      final ab = BodockClassTaskSync.merge(
        localItems: [a],
        localTombstones: const {},
        remote: BodockClassTasksSnapshot(exists: true, items: [b], tombstones: {}),
        nowMs: 1700000000000,
      );
      final ba = BodockClassTaskSync.merge(
        localItems: [b],
        localTombstones: const {},
        remote: BodockClassTasksSnapshot(exists: true, items: [a], tombstones: const {}),
        nowMs: 1700000000000,
      );
      expect(ab.items.first['dueDate'], equals(ba.items.first['dueDate']));
    });

    test('disconnectCloudSession increments generation and clears classroom tasks', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r43_auth_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final manager = await _createManagerWithAbStore(tempDir);
      final genBefore = manager.classroomAuthGeneration;
      await manager.disconnectCloudSession();
      expect(manager.classroomAuthGeneration, greaterThan(genBefore));
      expect(manager.classroomTasks, isEmpty);
    });
  });
}
