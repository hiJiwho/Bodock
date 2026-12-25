import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/evc/bodock_bdm_spec.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _buildMinimalZip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R36 Store UI Overhaul & team-scoreboard canonicalization', () {
    test('BodockBdmSpec.canonicalModuleId maps team-scoreboard to scoreboard', () {
      expect(BodockModuleIds.canonicalize('team-scoreboard'), 'scoreboard');
      expect(BodockModuleIds.canonicalize('mod-team-scoreboard'), 'scoreboard');
    });

    testWidgets(
      'BodockStoreView renders zero duplicate module cards and wraps purpose chips at 1368x912',
      (tester) async {
        tester.view.physicalSize = const Size(1368, 912);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(
                manager: manager,
                onOpenModule: (_) {},
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Purpose tags row uses Wrap on wide screens (>= 600px) so chips never clip.
        final tagsFinder = find.byKey(const Key('bodock_store_purpose_tags_row'));
        expect(tagsFinder, findsOneWidget);
        expect(find.descendant(of: tagsFinder, matching: find.byType(Wrap)), findsOneWidget);

        // Verify no duplicate quick-card / catalog-card keys for the same module ID.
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
              reason: 'Module $id appeared more than once in BodockStoreView',
            );
          }
        }
      },
    );
  });

  group('R36 Timetable UI Overhaul (period alignment & responsive grid)', () {
    testWidgets(
      'Weekly and daily timetable index by explicit period number without shifting on free periods',
      (tester) async {
        tester.view.physicalSize = const Size(1368, 912);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
                manager.configureComciganForTest(
          cachedTodayTimetable: {
            'origin': 'comcigan',
            'periods': [
              {'period': 1, 'subject': '국어', 'teacher': '김선생'},
              // Period 2 intentionally omitted (공강)
              {'period': 3, 'subject': '수2', 'teacher': '이선생'},
            ],
            'days': [
              [
                {'period': 1, 'subject': '국어', 'teacher': '김선생'},
                {'period': 3, 'subject': '수2', 'teacher': '이선생'},
              ],
              [
                {'period': 1, 'subject': '영어', 'teacher': '박선생'},
                {'period': 2, 'subject': '과학', 'teacher': '최선생'},
              ],
              const [],
              const [],
              const [],
            ],
          },
        );

        const timetableMod = BodockModuleManifest(
          id: 'mod-timetable',
          name: 'TimetableDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'internal://timetable',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                module: timetableMod,
                manager: manager,
                initialParams: const {'nowIso': '2026-12-21T09:10:00'},
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        // Weekly grid: Monday (d=0) period 2 should be '-' (free), period 3 should be '수2'.
        final monP2 = find.byKey(const Key('bodock_timetable_cell_0_2'));
        final monP3 = find.byKey(const Key('bodock_timetable_cell_0_3'));
        expect(monP2, findsOneWidget);
        expect(monP3, findsOneWidget);
        expect(find.descendant(of: monP2, matching: find.text('-')), findsOneWidget);
        expect(find.descendant(of: monP3, matching: find.text('수2')), findsOneWidget);
        expect(find.descendant(of: monP3, matching: find.text('이선생')), findsOneWidget);

        // Switch to Daily tab and verify row 2 is 공강 and row 3 is 수2.
        await tester.tap(find.byKey(const Key('bodock_timetable_daily_tab')));
        await tester.pump(const Duration(milliseconds: 200));

        final dailyRow2 = find.byKey(const Key('bodock_timetable_daily_row_2'));
        final dailyRow3 = find.byKey(const Key('bodock_timetable_daily_row_3'));
        expect(dailyRow2, findsOneWidget);
        expect(dailyRow3, findsOneWidget);
        expect(
          find.descendant(of: dailyRow2, matching: find.text('2교시 공강')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dailyRow3, matching: find.text('수2')),
          findsOneWidget,
        );
      },
    );
  });

  group('R36 ZIP Central Directory Preflight Hardening (BDK-R36-Z1..Z9)', () {
    test('accepts valid minimal web BDM ZIP archive', () {
      final bytes = _buildMinimalZip({
        'manifest.json': utf8.encode('{"id":"demo","name":"Demo","version":"1.0.0"}'),
        'index.html': utf8.encode('<h1>ok</h1>'),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(bytes),
        returnsNormally,
      );
    });

    test('rejects trailing data after EOCD (BDK-R36-Z1)', () {
      final valid = _buildMinimalZip({
        'manifest.json': utf8.encode('{}'),
      });
      final tampered = Uint8List.fromList([...valid, 0x50, 0x4b, 0x05, 0x06, 0x00]);
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(tampered),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects Windows reserved filename in archive (BDK-R36-Z6)', () {
      final bad = _buildMinimalZip({
        'sub/CON.txt': utf8.encode('evil'),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(bad),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects Windows drive-letter path in archive (BDK-R36-Z6)', () {
      final bad = _buildMinimalZip({
        'C:evil.html': utf8.encode('evil'),
      });
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(bad),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects duplicate normalized entry paths (BDK-R36-Z4)', () {
      final archive = Archive()
        ..addFile(ArchiveFile('index.html', 2, utf8.encode('a1')))
        ..addFile(ArchiveFile('./INDEX.HTML', 2, utf8.encode('a2')));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      expect(
        () => BodockModuleManager.preflightBdmZipCentralDirectory(bytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('extractInlineHtmlFromWebBdmBytes fails closed on malicious ZIP / polyglot (BDK-R36-Z8)', () {
      final bad = _buildMinimalZip({
        'NUL.html': utf8.encode('<h1>x</h1>'),
      });
      final polyglot = Uint8List.fromList([...bad, ...utf8.encode('<html><body>evil</body></html>')]);
      expect(BodockModuleManager.extractInlineHtmlFromWebBdmBytes(bad), isNull);
      expect(BodockModuleManager.extractInlineHtmlFromWebBdmBytes(polyglot), isNull);
    });
  });

  group('R36 TBP dHash, Cloud Merge & Sp10 Bugs (BDK-R36-C5..C13, 13, 14)', () {
    test('hammingDistance rejects non-hex, signed, and degenerate hashes (BDK-R36-C9/C10)', () {
      expect(BodockTbpPageDHash.hammingDistance('0000000000000000', '0000000000000000'), 64);
            expect(BodockTbpPageDHash.hammingDistance('-1', '0000000000000001'), 64);
      expect(BodockTbpPageDHash.hammingDistance('zzzzzzzzzzzzzzzz', '1234567890abcdef'), 64);
      expect(
        BodockTbpPageDHash.hammingDistance('1234567890abcdef', '1234567890abcdee'),
        1,
      );
    });

    test('hotspot matchesPage requires hash match when both hashes present (BDK-R36-C11)', () {
      final hs = BodockTbpHotspot(
        id: 'h1',
        page: 5,
        pageHash: '1234567890abcdef',
        rx: 0.4,
        ry: 0.5,
        title: '링크',
        url: 'https://example.com',
      );
      expect(hs.matchesPage(5, 'fedcba0987654321'), isFalse);
      expect(hs.matchesPage(9, '1234567890abcdee'), isTrue);
      expect(hs.matchesPage(5, null), isTrue);
    });

    test('hotspot fromJson guards non-finite rx/ry (BDK-R36-C13)', () {
      final hs = BodockTbpHotspot.fromJson({
        'id': 'h2',
        'page': 1,
        'rx': double.nan,
        'ry': double.infinity,
        'title': 't',
        'url': 'https://example.com',
      });
      expect(hs, isNotNull);
      expect(hs!.rx?.isFinite ?? true, isTrue);
      expect(hs.ry?.isFinite ?? true, isTrue);
    });

    test('TBP capture script uses pointer fallback and CSS viewport coordinates (BDK-R36-13)', () {
      final script = BodockTbpDhashEngine.buildHashJsScript();
      expect(script, contains('pointerdown'));
      expect(script, contains('window.innerWidth'));
      expect(script, contains('window.innerHeight'));
      expect(script, contains('__bstLastPointer'));
    });

    testWidgets(
      'TBP viewer dialog closes cleanly via 닫기 button (BDK-R36-14)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => BodockTbpViewerDialog(
                      title: '수학 교과서',
                      url: 'https://example.com/book',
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

        final closeBtn = find.text('닫기').first;
        expect(closeBtn, findsOneWidget);
        await tester.tap(closeBtn);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
      },
    );
  });

  group('R36 Sp10-9th Core System Services Upgrade & Store Label (BDK-R36-16, 17)', () {
    test('ensureWebViewHostSystemModuleOnce registers core system services on upgraded install (BDK-R36-16)', () async {
      final manager = BodockModuleManager();
      await manager.ensureWebViewHostSystemModuleOnce();
      final installedIds = manager.installedModules.map((m) => m.id).toSet();
      expect(installedIds, contains('files-core'));
      expect(installedIds, contains('pen-tools'));
      expect(installedIds, contains('scheduler'));
      expect(installedIds, contains('class-messaging'));
    });
  });

  group('R36 RTDB Path Traversal Guard (BDK-R36-N7)', () {
    test('buildBodockRtdbUri rejects dot segments and query/fragment injection', () {
      const base = 'https://bodock-test.firebasedatabase.app';
      expect(
        () => buildBodockRtdbUri(base, 'cloud_notes/../users'),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => buildBodockRtdbUri(base, 'cloud_notes/room?auth=x'),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => buildBodockRtdbUri(base, 'cloud_notes/room#frag'),
        throwsA(isA<ArgumentError>()),
      );
      final ok = buildBodockRtdbUri(base, 'cloud_notes/room_101');
      expect(ok.path, contains('cloud_notes/room_101.json'));
    });
  });
}
