// BDK-R54-01 / BDK-R54-02 regression canon — Track 49, Bodock Round 54 (main@448f0289, R53 merged).
//
//   BDK-R54-01 [X30]  BodockNoiseMeterPanel._loadState cast the saved JSON fields with
//                     raw as-num casts: one numeric-string or corrupt value (e.g. `"72.5"`) threw a
//                     TypeError inside setState, the outer catch swallowed it and the WHOLE saved
//                     state (threshold / peak / over-limit count / peak log) fell back to defaults.
//                     Same class as BDK-R51-03 (clock timer) / BDK-R51-04 (random dice), missed in
//                     the noise meter panel.
//   BDK-R54-02 [X31]  BodockTbpViewerStateData.fromJson / BodockTbpBookmark.fromJson /
//                     BodockTbpHotspot.fromJson cast persisted fields with raw as-num casts. A single
//                     numeric-string field made BodockTbpAnnotationStore.load throw → it returned an
//                     EMPTY default state, silently discarding every saved stroke / bookmark /
//                     hotspot for that textbook (and the next save overwrote them for good).
//
// CRLF safety: source reads are newline-normalized; no raw byte hashes are pinned.
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 10}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String readLf(String rel) => File('${repoRoot.path}/$rel')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');
  final emptyCatchRe = RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}');
  final rawNumCastRe = RegExp(r'as\s+num\??');

  group('BDK-R54-01 [X30] BodockNoiseMeterPanel restore type safety', () {
    const prefsKey = 'bodock_noise_meter_state_v1';

    testWidgets('numeric-string noise meter fields still restore the saved state',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{
        prefsKey: jsonEncode(<String, dynamic>{
          'thresholdDb': '72.5',
          'peakDb': '88',
          'overLimitCount': '3',
          'peakLog': <dynamic>['09:10:00 · 88 dB (기준 72 dB 초과)'],
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockNoiseMeterPanel())),
      );
      await _pumpBounded(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('경고 기준 73 dB · 최고 88 dB · 초과 3회'),
        findsOneWidget,
        reason: 'numeric-string fields must restore threshold/peak/over-limit',
      );
      expect(
        find.text('• 09:10:00 · 88 dB (기준 72 dB 초과)'),
        findsOneWidget,
        reason: 'the saved peak log must survive too',
      );
    });

    testWidgets('wrong-typed noise fields fall back without losing the rest of the restore',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{
        prefsKey: jsonEncode(<String, dynamic>{
          'thresholdDb': <String, dynamic>{'bad': true},
          'peakDb': 'nope',
          'overLimitCount': <dynamic>[1, 2],
          'peakLog': <dynamic>['08:00:00 · 70 dB (기준 65 dB 초과)'],
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockNoiseMeterPanel())),
      );
      await _pumpBounded(tester);

      expect(tester.takeException(), isNull);
      // Broken numeric fields keep their defaults, but the valid peak log still restores.
      expect(find.textContaining('경고 기준 65 dB · 최고 30 dB · 초과 0회'),
          findsOneWidget);
      expect(
        find.text('• 08:00:00 · 70 dB (기준 65 dB 초과)'),
        findsOneWidget,
      );
    });

    test('noise meter restore uses defensive numeric helpers and sanitized logging', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/ui/bodock_noise_meter_panel.dart',
      );
      expect(src, contains('static double? _asDoubleValue(dynamic raw)'));
      expect(src, contains('static int? _asIntValue(dynamic raw)'));
      expect(src, contains('BodockErrorSanitizer.sanitize'));
      expect(rawNumCastRe.hasMatch(src), isFalse,
          reason: 'raw as-num casts on persisted JSON must be gone');
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R54-02 [X31] TBP annotation state restore type safety', () {
    test('BodockTbpViewerStateData.fromJson accepts numeric-string fields', () {
      final state = BodockTbpViewerStateData.fromJson(<String, dynamic>{
        'currentPage': '3',
        'currentDhash': 'hashA',
        'selectedClass': '1반',
        'availableClasses': <dynamic>['1반', '2반'],
        'pages': <String, dynamic>{'2': '[{"tool":"pen"}]'},
        'hashStrokes': <String, dynamic>{'hashA': '[{"tool":"pen","p":1}]'},
        'bookmarks': <dynamic>[
          <String, dynamic>{
            'page': '2',
            'label': '시험 범위',
            'createdAtMs': '1700000000000',
          },
        ],
        'hotspots': <dynamic>[
          <String, dynamic>{
            'id': 'hs1',
            'page': '2',
            'title': '자료',
            'url': 'https://example.com/a',
            'rx': '0.5',
            'ry': '0.25',
            'createdAtMs': '1700000000001',
          },
        ],
      });

      expect(state.currentPage, 3);
      expect(state.currentDhash, 'hashA');
      expect(state.selectedClass, '1반');
      expect(state.pageStrokesJson[2], '[{"tool":"pen"}]');
      expect(state.hashStrokesJson['hashA'], '[{"tool":"pen","p":1}]');
      expect(state.bookmarks.single.page, 2);
      expect(state.bookmarks.single.label, '시험 범위');
      expect(state.bookmarks.single.createdAtMs, 1700000000000);
      expect(state.hotspots.single.page, 2);
      expect(state.hotspots.single.rx, 0.5);
      expect(state.hotspots.single.ry, 0.25);
      expect(state.hotspots.single.createdAtMs, 1700000000001);
    });

    test('wrong-typed state fields fall back without discarding the rest', () {
      final state = BodockTbpViewerStateData.fromJson(<String, dynamic>{
        'currentPage': <String, dynamic>{'bad': true},
        'pages': <String, dynamic>{'2': '[{"tool":"pen"}]'},
        'bookmarks': <dynamic>[
          <String, dynamic>{
            'page': 'not-a-number',
            'label': '버림',
            'createdAtMs': <dynamic>[1],
          },
          <String, dynamic>{'page': 4, 'label': '유지', 'createdAtMs': 5},
        ],
        'hotspots': <dynamic>[
          <String, dynamic>{
            'page': 2,
            'title': '자료',
            'url': 'https://example.com/a',
            'rx': 'bad',
            'ry': <dynamic>[1],
          },
        ],
      });

      expect(state.currentPage, 1, reason: 'invalid page falls back to 1');
      expect(state.pageStrokesJson[2], '[{"tool":"pen"}]');
      expect(state.bookmarks.single.page, 4);
      expect(state.bookmarks.single.label, '유지');
      expect(state.hotspots.single.rx, isNull);
      expect(state.hotspots.single.ry, isNull);
    });

    test('BodockTbpAnnotationStore.load restores numeric-string state instead of dropping it',
        () async {
      const url = 'https://example.com/textbook/1';
      SharedPreferences.setMockInitialValues(<String, Object>{
        BodockTbpAnnotationStore.storageKeyForUrl(url):
            jsonEncode(<String, dynamic>{
          'currentPage': '4',
          'pages': <String, dynamic>{'4': '[{"tool":"pen"}]'},
          'bookmarks': <dynamic>[
            <String, dynamic>{'page': '4', 'label': '여기', 'createdAtMs': '1'},
          ],
          'hotspots': <dynamic>[],
        }),
      });

      final state = await BodockTbpAnnotationStore.load(url);
      expect(state.currentPage, 4,
          reason: 'a numeric-string page must not wipe the whole saved state');
      expect(state.pageStrokesJson[4], '[{"tool":"pen"}]');
      expect(state.bookmarks.single.page, 4);
      expect(state.bookmarks.single.label, '여기');
    });

    test('annotation state parsers avoid raw as-num casts and log sanitized', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      );
      expect(src, contains('static int _stateIntValue('));
      expect(src, contains('static double? _stateDoubleValue('));
      expect(rawNumCastRe.hasMatch(src), isFalse,
          reason: 'raw as-num casts on persisted JSON must be gone');
      expect(src, contains('BodockErrorSanitizer.sanitize'));
    });
  });
}
