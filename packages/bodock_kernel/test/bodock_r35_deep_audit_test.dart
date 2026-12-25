import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R35-14: E2E TBP right-click hotspot cloud sync (Steps 3-4 -> 7-8)', () {
    test('mergeWithCloud preserves teacher right-click hotspots and bookmarks across devices', () {
      const teacherHotspot = BodockTbpHotspot(
        id: 'hs_right_click_01',
        page: 3,
        rx: 0.42,
        ry: 0.68,
        title: '심화 문제 링크',
        url: 'https://example.edu/math-unit3',
        dhash: 'p3_hash_abc',
      );
      const localEmpty = BodockTbpViewerStateData(
        currentPage: 1,
        hotspots: <BodockTbpHotspot>[],
        bookmarks: <BodockTbpBookmark>[],
      );
      const cloudFromTeacher = BodockTbpViewerStateData(
        currentPage: 3,
        currentDhash: 'p3_hash_abc',
        hotspots: <BodockTbpHotspot>[teacherHotspot],
        bookmarks: <BodockTbpBookmark>[
          BodockTbpBookmark(page: 3, label: '3단원 핵심', createdAtMs: 1700000000000),
        ],
        pageStrokesJson: <int, String>{3: '[{"points":[]}]'},
      );

      final merged = BodockTbpViewerStateData.mergeWithCloud(
        localEmpty,
        cloudFromTeacher,
      );
      expect(merged.hotspots.length, 1);
      expect(merged.hotspots.first.id, 'hs_right_click_01');
      expect(merged.hotspots.first.title, '심화 문제 링크');
      expect(merged.hotspots.first.url, 'https://example.edu/math-unit3');
      expect(merged.hotspots.first.rx, closeTo(0.42, 0.0001));
      expect(merged.hotspots.first.ry, closeTo(0.68, 0.0001));
      expect(merged.bookmarks.length, 1);
      expect(merged.pageStrokesJson[3], '[{"points":[]}]');
    });

    test('sys-cloud saveTbpState -> loadTbpState round-trip preserves right-click hotspot payload', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      await manager.initialize();

      const tbpUrl = 'https://tbp.example.edu/textbook/math2';
      const payload = BodockTbpViewerStateData(
        currentPage: 5,
        hotspots: <BodockTbpHotspot>[
          BodockTbpHotspot(
            id: 'hs_rc_99',
            page: 5,
            rx: 0.25,
            ry: 0.75,
            title: '우클릭 핫스팟',
            url: 'https://tbp.example.edu/video/1',
          ),
        ],
      );

      final saveRes = await manager.syscalls.ipcCall('sys-cloud', 'saveTbpState', {
        'storageKeyUrl': tbpUrl,
        'state': payload.toJson(),
      });
      expect(saveRes, isA<Map>());
      expect((saveRes as Map)['ok'], isTrue);

      final loadRes = await manager.syscalls.ipcCall('sys-cloud', 'loadTbpState', {
        'storageKeyUrl': tbpUrl,
      });
      expect(loadRes, isA<Map>());
      expect((loadRes as Map)['ok'], isTrue);
      final restored = BodockTbpViewerStateData.fromJson(
        Map<String, dynamic>.from(loadRes['state'] as Map),
      );
      expect(restored.hotspots.length, 1);
      expect(restored.hotspots.first.id, 'hs_rc_99');
      expect(restored.hotspots.first.title, '우클릭 핫스팟');
      expect(restored.hotspots.first.url, 'https://tbp.example.edu/video/1');
    });
  });

  group('BDK-R35-05: ZIP Central Directory preflight security guard', () {
    test('accepts valid ZIP archive and rejects truncated / traversal / symlink entries', () {
      final goodArchive = Archive()
        ..addFile(ArchiveFile('index.html', 12, utf8.encode('<h1>ok</h1>\n')));
      final goodBytes = ZipEncoder().encode(goodArchive);
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(goodBytes),
        returnsNormally,
      );

      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(<int>[1, 2, 3]),
        throwsFormatException,
      );

      final traversalArchive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 4, utf8.encode('evil')));
      final traversalBytes = ZipEncoder().encode(traversalArchive);
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(traversalBytes),
        throwsFormatException,
      );

      // Construct ZIP with Unix symlink external attribute (0xA000 << 16) in CD
      final baseZip = List<int>.from(goodBytes);
      // Locate Central Directory entry signature 0x02014b50 and set extAttr upper 16 bits to 0xA1FF
      for (var i = 0; i <= baseZip.length - 46; i++) {
        if (baseZip[i] == 0x50 &&
            baseZip[i + 1] == 0x4b &&
            baseZip[i + 2] == 0x01 &&
            baseZip[i + 3] == 0x02) {
          baseZip[i + 40] = 0xFF;
          baseZip[i + 41] = 0xA1;
          break;
        }
      }
      final symlinkBytes = baseZip;
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(symlinkBytes),
        throwsFormatException,
      );
    });
  });

  group('BDK-R35-10: Web OAuth popup-only contract', () {
    test('bodock_web_platform_web.dart defaults usePopup=true with no redirect fallback', () {
      final f = File('lib/src/runtime/bodock_web_platform_web.dart');
      expect(f.existsSync(), isTrue);
      final src = f.readAsStringSync();
      expect(src.contains('bool usePopup = true'), isTrue);
      expect(src.contains('html.window.location.assign(loginUrl)'), isFalse);
    });
  });
}
