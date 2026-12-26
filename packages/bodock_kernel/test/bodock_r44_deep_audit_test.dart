@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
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

Future<BodockModuleManager> _createTestManager(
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

class _HangingStreamClient extends http.BaseClient {
  bool cancelled = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onCancel: () {
        cancelled = true;
      },
    );
    controller.add(utf8.encode('partial-chunk'));
    return http.StreamedResponse(controller.stream, 200);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R44-02: HTTP redirect hardening, stream timeout cancel, gzip/0-byte guards', () {
    test('bodockHttpGet strips Host on cross-origin redirect and rejects malformed Location', () async {
      final seenHeaders = <Map<String, String>>[];
      final crossOriginClient = MockClient((req) async {
        seenHeaders.add(Map<String, String>.from(req.headers));
        if (req.url.host == 'a.example.com') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://b.example.com/target'},
          );
        }
        return http.Response('ok', 200);
      });

      final resp = await bodockHttpGet(
        Uri.parse('https://a.example.com/start'),
        headers: const {'Host': 'a.example.com', 'X-Test': '1'},
        client: crossOriginClient,
        retries: 0,
      );
      expect(resp.statusCode, 200);
      expect(seenHeaders.length, 2);
      expect(seenHeaders[1].keys.map((k) => k.toLowerCase()), isNot(contains('host')));

      // Reject userInfo in redirect Location
      final userInfoClient = MockClient((_) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://user:pass@b.example.com/target'},
        );
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://a.example.com/start'),
          client: userInfoClient,
          retries: 0,
        ),
        throwsA(isA<FormatException>()),
      );

      // Reject CRLF in redirect Location
      final crlfClient = MockClient((_) async {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://b.example.com/a\r\nX-Injected: 1'},
        );
      });
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://a.example.com/start'),
          client: crlfClient,
          retries: 0,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('bodockHttpGet cancels hung response stream on timeout (both bounded and unbounded)', () async {
      final unboundedClient = _HangingStreamClient();
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://example.com/hang'),
          client: unboundedClient,
          timeout: const Duration(milliseconds: 80),
          retries: 0,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(unboundedClient.cancelled, isTrue);

      final boundedClient = _HangingStreamClient();
      await expectLater(
        bodockHttpGet(
          Uri.parse('https://example.com/hang2'),
          client: boundedClient,
          timeout: const Duration(milliseconds: 80),
          maxBytes: 1024,
          retries: 0,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(boundedClient.cancelled, isTrue);
    });

    test('ensureBdmStagedForExecution rejects 0-byte body and corrupt gzip fail-closed', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r44_stage_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final emptyClient = MockClient((_) async => http.Response.bytes(const <int>[], 200));
      final managerEmpty = await _createTestManager(tempDir, httpClient: emptyClient);
      const emptyMod = BodockModuleManifest(
        id: 'com.test.r44empty',
        name: 'Empty Test',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        entry: 'index.html',
        category: 'tools',
        downloadUrl: 'https://example.com/empty.web.BDM',
      );
      await expectLater(
        managerEmpty.ensureBdmStagedForExecution(emptyMod),
        throwsA(isA<FormatException>()),
      );

      // Corrupt gzip magic (0x1F 0x8B followed by invalid deflate stream)
      final corruptGzipClient = MockClient(
        (_) async => http.Response.bytes(const <int>[0x1F, 0x8B, 0x08, 0x00, 0xFF, 0xFE, 0xFD], 200),
      );
      final managerCorrupt = await _createTestManager(tempDir, httpClient: corruptGzipClient);
      const corruptMod = BodockModuleManifest(
        id: 'com.test.r44corruptgz',
        name: 'Corrupt Gz Test',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        entry: 'index.html',
        category: 'tools',
        downloadUrl: 'https://example.com/corrupt.web.BDM',
      );
      // Corrupt gzip must fail closed (either returns false or throws FormatException).
      var failedClosed = false;
      try {
        final staged = await managerCorrupt.ensureBdmStagedForExecution(corruptMod);
        failedClosed = !staged;
      } on FormatException {
        failedClosed = true;
      }
      expect(failedClosed, isTrue);
    });
  });

  group('BDK-R44-03: Module SSoT & BodockAbSlotStore hardening', () {
    test('uninstallModule refuses system modules without recording tombstone', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r44_sys_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final manager = await _createTestManager(tempDir);
      await expectLater(
        manager.uninstallModule('sys-auth'),
        throwsA(isA<StateError>()),
      );
      final prefs = await SharedPreferences.getInstance();
      final tombstones = prefs.getStringList('bodock_uninstalled_modules_v1') ?? const <String>[];
      expect(tombstones, isNot(contains('sys-auth')));
    });

    test('BodockAbSlotStore rejects 0-byte payload and caps corrupt backups to 5', () async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r44_ab_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = BodockAbSlotStore(tempDir);
      await store.init();

      await expectLater(
        store.silentAbUpdate(
          moduleId: 'mod-test',
          tier: 'std',
          version: '1.0.1',
          encryptedBytes: Uint8List(0),
        ),
        throwsA(isA<FormatException>()),
      );

      // Simulate 7 corrupt ab_index.json reloads -> must cap .corrupt-* files to <= 5
      final indexFile = File('${tempDir.path}/ab_index.json');
      for (var i = 0; i < 7; i++) {
        indexFile.writeAsStringSync('{corrupt-json-$i');
        final s = BodockAbSlotStore(tempDir);
        await s.init();
      }
      final corruptFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('ab_index.json.corrupt-'))
          .toList();
      expect(corruptFiles.length, lessThanOrEqualTo(5));
    });
  });

  group('BDK-R44-04: SafePrefs symlink guard', () {
    test('hasSymlinkInHierarchySync detects symlinked ancestor and trailing slash', () {
      if (Platform.isWindows) return; // Symlink creation may require elevation on Windows CI.
      final tempDir = Directory.systemTemp.createTempSync('bodock_r44_sym_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final realDir = Directory('${tempDir.path}/real')..createSync();
      final linkDir = Link('${tempDir.path}/link')..createSync(realDir.path);

      expect(BodockSafePrefsGuard.hasSymlinkInHierarchySync(realDir.path), isFalse);
      expect(BodockSafePrefsGuard.hasSymlinkInHierarchySync(linkDir.path), isTrue);
      expect(BodockSafePrefsGuard.hasSymlinkInHierarchySync('${linkDir.path}/'), isTrue);
      expect(
        BodockSafePrefsGuard.hasSymlinkInHierarchySync('${linkDir.path}/nested/prefs.json'),
        isTrue,
      );
    });
  });

  group('BDK-R44-05: BodockBdmPackageReader strict path & ZIP integrity checks', () {
    test('validateEntryPath rejects leading/trailing spaces and BiDi/C1/ZW chars', () {
      expect(() => BodockBdmPackageReader.validateEntryPath('module.html'), returnsNormally);
      for (final bad in const [
        '   ',
        'mod\u200Eule.html',
        'mod\u202Eule.html',
        'mod\u0085ule.html',
        '\uFEFFmodule.html',
      ]) {
        expect(
          () => BodockBdmPackageReader.validateEntryPath(bad),
          throwsA(isA<BodockBdmPackageException>()),
          reason: 'Should reject unsafe path: $bad',
        );
      }
    });

    test('readZipBytes rejects valid ZIP tampered with trailing gap between CD and EOCD', () {
      final zipBytes = _buildTestZip({
        'manifest.json': utf8.encode(
          '{"id":"mod-gap","name":"Gap","version":"1.0.0","format":"web.BDM","entry":"index.html"}',
        ),
        'index.html': utf8.encode('<!doctype html><html><body>hi</body></html>'),
      });
      // Sanity: unmodified archive parses cleanly
      final valid = BodockBdmPackageReader.readZipBytes(zipBytes);
      expect(valid.manifest.id, 'mod-gap');

      // Find EOCD signature 0x06054b50
      var eocdIdx = -1;
      for (var i = zipBytes.length - 22; i >= 0; i--) {
        if (zipBytes[i] == 0x50 &&
            zipBytes[i + 1] == 0x4B &&
            zipBytes[i + 2] == 0x05 &&
            zipBytes[i + 3] == 0x06) {
          eocdIdx = i;
          break;
        }
      }
      expect(eocdIdx, greaterThan(0));

      // Insert 4 junk bytes between central directory end and EOCD
      final tampered = Uint8List(zipBytes.length + 4);
      tampered.setRange(0, eocdIdx, zipBytes);
      tampered.setRange(eocdIdx, eocdIdx + 4, const [0xDE, 0xAD, 0xBE, 0xEF]);
      tampered.setRange(eocdIdx + 4, tampered.length, zipBytes.sublist(eocdIdx));

      expect(
        () => BodockBdmPackageReader.readZipBytes(tampered),
        throwsA(isA<BodockBdmPackageException>()),
      );
    });
  });

  group('BDK-R44-06 & 07: CP949 0xFF trail byte, TaskSync commutativity, Timetable UTC', () {
    test('BodockCp949Decoder treats 0xFF trail byte as invalid without throwing', () {
      // 0xB0 is a valid CP949 lead byte; 0xFF is outside valid trail range [0x41..0xFE].
      final decoded = BodockCp949Decoder.decode(const <int>[0xB0, 0xFF, 0x41]);
      expect(decoded, isNotEmpty);
      expect(decoded.endsWith('A'), isTrue);
    });

    test('BodockClassTaskSync.merge is commutative when items differ only in extra fields', () {
      final itemA = <String, dynamic>{
        'id': 'task-1',
        'title': '숙제',
        'done': false,
        'updatedAt': 1766707200000,
        'extraTag': 'alpha',
      };
      final itemB = <String, dynamic>{
        'id': 'task-1',
        'title': '숙제',
        'done': false,
        'updatedAt': 1766707200000,
        'extraTag': 'beta',
      };

      final ab = BodockClassTaskSync.merge(
        localItems: [itemA],
        localTombstones: const {},
        remote: BodockClassTasksSnapshot(exists: true, items: [itemB], tombstones: const {}),
        nowMs: 1766707200000,
      );
      final ba = BodockClassTaskSync.merge(
        localItems: [itemB],
        localTombstones: const {},
        remote: BodockClassTasksSnapshot(exists: true, items: [itemA], tombstones: const {}),
        nowMs: 1766707200000,
      );
      expect(jsonEncode(ab.items), jsonEncode(ba.items));
    });

    test('isTimetableCacheWeekStale evaluates week boundaries consistently in UTC', () {
      final cached = <String, dynamic>{
        'weekFromYmd': '20261221',
        'weekToYmd': '20261225',
      };
      final fridaySameWeek = DateTime.utc(2026, 12, 25, 9, 0);
      final nextMonday = DateTime.utc(2026, 12, 28, 0, 1);

      expect(
        BodockModuleManager.isTimetableCacheWeekStale(cached, fridaySameWeek),
        isFalse,
      );
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(cached, nextMonday),
        isTrue,
      );
    });
  });

  group('BDK-R44-08: Static empty-catch hygiene guard', () {
    test('packages/bodock_kernel/lib contains zero empty catch blocks', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);
      final emptyCatch = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');
      final violations = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();
        if (emptyCatch.hasMatch(content)) {
          violations.add(entity.path);
        }
      }
      expect(violations, isEmpty, reason: 'Found empty catch blocks in: $violations');
    });
  });
}
