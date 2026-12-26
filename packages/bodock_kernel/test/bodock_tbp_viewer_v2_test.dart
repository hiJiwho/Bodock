@Timeout(Duration(seconds: 60))
library;

import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kSampleTbpUrl =
    'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
  });

  tearDown(() {
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
  });

  group('CloudDock TBP persistence & CRUD', () {
    test('saveTbpLink persists offline local-cache across manager instances',
        () async {
      final manager1 = BodockModuleManager();
      addTearDown(manager1.dispose);

      final saveRes = await manager1.syscalls.ipcCall(
        'sys-cloud',
        'saveTbpLink',
        <String, dynamic>{
          'title': '영속화 테스트 교과서',
          'url': _kSampleTbpUrl,
        },
      );
      expect(saveRes, isA<Map>());
      expect((saveRes as Map)['ok'], isTrue);
      expect(saveRes['origin'], 'local-cache');
      final savedId = (saveRes['file'] as Map)['id'] as String;

      // New manager instance should restore from SharedPreferences.
      final manager2 = BodockModuleManager();
      addTearDown(manager2.dispose);
      final listRes = await manager2.syscalls.ipcCall(
        'sys-cloud',
        'listFiles',
        <String, dynamic>{'folder': 'bst-textbookpro'},
      );
      final files = ((listRes as Map)['files'] as List)
          .cast<Map<String, dynamic>>();
      expect(files.any((f) => f['id'] == savedId), isTrue);
      expect(
        files.firstWhere((f) => f['id'] == savedId)['tbpUrl'],
        _kSampleTbpUrl,
      );

      // Update
      final updatedUrl = '$_kSampleTbpUrl?unit=2';
      final updateRes = await manager2.syscalls.ipcCall(
        'sys-cloud',
        'updateTbpLink',
        <String, dynamic>{
          'id': savedId,
          'title': '수정된 교과서',
          'url': updatedUrl,
        },
      );
      expect((updateRes as Map)['ok'], isTrue);
      expect((updateRes['file'] as Map)['tbpUrl'], updatedUrl);

      // Delete
      final deleteRes = await manager2.syscalls.ipcCall(
        'sys-cloud',
        'deleteTbpLink',
        <String, dynamic>{'id': savedId},
      );
      expect((deleteRes as Map)['ok'], isTrue);

      final listAfterDelete = await manager2.syscalls.ipcCall(
        'sys-cloud',
        'listFiles',
        <String, dynamic>{'folder': 'bst-textbookpro'},
      );
      final filesAfter = ((listAfterDelete as Map)['files'] as List)
          .cast<Map<String, dynamic>>();
      expect(filesAfter.any((f) => f['id'] == savedId), isFalse);
    });

    testWidgets('CloudDock UI supports editing and deleting a TBP link',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await manager.syscalls.ipcCall(
        'sys-cloud',
        'saveTbpLink',
        <String, dynamic>{
          'title': '초기 교과서',
          'url': _kSampleTbpUrl,
        },
      );
      final listRes = await manager.syscalls.ipcCall(
        'sys-cloud',
        'listSavedTbpLinks',
        const <String, dynamic>{},
      ) as Map;
      final savedId =
          ((listRes['files'] as List).first as Map)['id'] as String;

      const cloudMod = BodockModuleManifest(
        id: 'mod-cloud',
        name: 'CloudDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'cloud.flutter.BDM',
      );

      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(manager: manager, module: cloudMod),
          ),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text('초기 교과서.tbp'), findsOneWidget);

      // Edit TBP link
      await tester.tap(find.byKey(Key('bodock_tbp_edit_button_$savedId')));
      await _pumpBounded(tester);
      await tester.enterText(
        find.byKey(const Key('bodock_tbp_title_input')),
        '개정 교과서',
      );
      await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
      await _pumpBounded(tester);

      expect(find.text('개정 교과서.tbp'), findsOneWidget);

      // Delete TBP link
      await tester.tap(find.byKey(Key('bodock_tbp_delete_button_$savedId')));
      await _pumpBounded(tester);
      await tester.tap(find.byKey(const Key('bodock_tbp_confirm_delete_button')));
      await _pumpBounded(tester);

      expect(find.text('개정 교과서.tbp'), findsNothing);
    });
  });

  group('Web browser TBP blocking', () {
    testWidgets(
      'On Web, opening a TBP link shows desktop-only notice without embed viewer or pen overlay',
      (tester) async {
        BodockTbpViewerDialog.debugForceWebTbpBlock = true;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await manager.syscalls.ipcCall(
          'sys-cloud',
          'saveTbpLink',
          <String, dynamic>{
            'title': '웹 차단 테스트 교과서',
            'url': _kSampleTbpUrl,
          },
        );

        const cloudMod = BodockModuleManifest(
          id: 'mod-cloud',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'cloud.flutter.BDM',
        );

        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(manager: manager, module: cloudMod),
            ),
          ),
        );
        await _pumpBounded(tester);

        await tester.tap(find.text('웹 차단 테스트 교과서.tbp'));
        await _pumpBounded(tester);

        expect(
          find.byKey(const Key('bodock_tbp_web_blocked_dialog')),
          findsOneWidget,
        );
        expect(find.text('데스크탑 앱 전용 기능'), findsOneWidget);
        expect(find.text('새 탭에서 원본 URL 열기'), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsNothing);
        expect(find.byKey(const Key('bodock_tbp_pen_overlay')), findsNothing);
        expect(find.byKey(const Key('bodock_tbp_sidebar')), findsNothing);
      },
    );
  });

  group('Desktop TBP Viewer v2: sidebar, annotations, bookmarks & BBplus dHash hotspots',
      () {
    test('BodockTbpPageDHash computes deterministic 64-bit dHash and Hamming distance',
        () {
      // 9x8 gradient increasing left to right -> all bits 1 -> ffffffffffffffff
      final rgbaInc = Uint8List(9 * 8 * 4);
      for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 9; x++) {
          final v = x * 25;
          final idx = (y * 9 + x) * 4;
          rgbaInc[idx] = v;
          rgbaInc[idx + 1] = v;
          rgbaInc[idx + 2] = v;
          rgbaInc[idx + 3] = 255;
        }
      }
      final hashInc = BodockTbpPageDHash.computeFromRgba(rgbaInc, 9, 8);
      expect(hashInc, 'ffffffffffffffff');
      expect(BodockTbpPageDHash.hammingDistance(hashInc, hashInc), 0);

      final rgbaDec = Uint8List(9 * 8 * 4);
      for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 9; x++) {
          final v = (8 - x) * 25;
          final idx = (y * 9 + x) * 4;
          rgbaDec[idx] = v;
          rgbaDec[idx + 1] = v;
          rgbaDec[idx + 2] = v;
          rgbaDec[idx + 3] = 255;
        }
      }
      final hashDec = BodockTbpPageDHash.computeFromRgba(rgbaDec, 9, 8);
      expect(hashDec, '0000000000000000');
      expect(BodockTbpPageDHash.hammingDistance(hashInc, hashDec), 64);
    });

    test('BodockTbpAnnotationStore round-trips per-page strokes, bookmarks & hotspots',
        () async {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);
      ctrl.beginStroke(const Offset(10, 10));
      ctrl.appendPoint(const Offset(40, 40));
      ctrl.endStroke();

      final data = BodockTbpViewerStateData(
        currentPage: 2,
        pageStrokesJson: <int, String>{1: ctrl.exportJson()},
        bookmarks: const <BodockTbpBookmark>[
          BodockTbpBookmark(page: 1, label: '1 쪽', createdAtMs: 1000),
        ],
        hotspots: const <BodockTbpHotspot>[
          BodockTbpHotspot(
            id: 'hs_1',
            page: 1,
            pageHash: 'ffffffffffffffff',
            title: '활동지 PDF',
            url: 'https://example.com/worksheet.pdf',
          ),
        ],
      );
      await BodockTbpAnnotationStore.save(_kSampleTbpUrl, data);

      final loaded = await BodockTbpAnnotationStore.load(_kSampleTbpUrl);
      expect(loaded.currentPage, 2);
      expect(loaded.pageStrokesJson[1], isNotEmpty);
      expect(loaded.bookmarks.length, 1);
      expect(loaded.bookmarks.first.page, 1);
      expect(loaded.hotspots.length, 1);
      expect(loaded.hotspots.first.title, '활동지 PDF');
      expect(
        loaded.hotspots.first.matchesPage(99, 'fffffffffffffffe'),
        isTrue,
      );
    });

    testWidgets(
      'Desktop TBP Viewer v2 has vertical sidebar, defaults to interaction mode, draws, switches pages, bookmarks, hotspots, and toggles fullscreen',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '중2 국어 2-1',
                url: _kSampleTbpUrl,
                onOpenExternal: () async {},
                penController: penCtrl,
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        // Vertical BBSidebar & default interaction mode
        expect(find.byKey(const Key('bodock_tbp_sidebar')), findsOneWidget);
        expect(penCtrl.passThrough, isTrue);
        expect(find.text('조작 모드'), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_pen_overlay')), findsOneWidget);

        // Toggle to annotation mode
        await tester.tap(find.byKey(const Key('bodock_tbp_mode_toggle_button')));
        await _pumpBounded(tester);
        expect(penCtrl.passThrough, isFalse);
        expect(find.text('판서 모드'), findsOneWidget);

        // Draw a stroke on page 1
        final overlay = find.byKey(const Key('bodock_tbp_pen_overlay'));
        final center = tester.getCenter(overlay);
        await tester.dragFrom(center, const Offset(60, 40));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 1);

        // Undo and Redo
        await tester.tap(find.byKey(const Key('bodock_tbp_undo_button')));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 0);
        await tester.tap(find.byKey(const Key('bodock_tbp_redo_button')));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 1);

        // Select highlighter & color
        await tester.tap(find.byKey(const Key('bodock_tbp_tool_highlighter')));
        await _pumpBounded(tester);
        expect(penCtrl.highlighterMode, isTrue);
        await tester.tap(find.byKey(const Key('bodock_tbp_color_1')));
        await _pumpBounded(tester);
        expect(penCtrl.colorValue, 0xFFEF4444);

        // Register a BBplus hotspot on page 1
        final hotspotBtn = find.byKey(const Key('bodock_tbp_hotspot_button'));
        await tester.ensureVisible(hotspotBtn);
        await tester.tap(hotspotBtn);
        await _pumpBounded(tester);
        expect(
          find.byKey(const Key('bodock_tbp_hotspots_dialog')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_hotspot_title_input')),
          '1쪽 참고 영상',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_hotspot_url_input')),
          'https://example.com/video',
        );
        await tester.tap(
          find.byKey(const Key('bodock_tbp_hotspot_add_button')),
        );
        await _pumpBounded(tester);
        await tester.tap(find.text('닫기').last);
        await _pumpBounded(tester);
        expect(find.byKey(const Key('bodock_tbp_hotspot_bar')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('bodock_tbp_hotspot_bar')),
            matching: find.text('1쪽 참고 영상'),
          ),
          findsOneWidget,
        );

        // Bookmark page 1
        final bmToggle =
            find.byKey(const Key('bodock_tbp_bookmark_toggle_button'));
        await tester.ensureVisible(bmToggle);
        await tester.tap(bmToggle);
        await _pumpBounded(tester);

        // Navigate to page 2 (strokes & page-1 hotspot should not show on page 2)
        await tester.tap(find.byKey(const Key('bodock_tbp_next_page_button')));
        await _pumpBounded(tester);
        expect(find.text('2 쪽'), findsOneWidget);
        expect(penCtrl.strokes.length, 0);

        // Open bookmark list and jump back to page 1 (strokes restored!)
        final bmList = find.byKey(const Key('bodock_tbp_bookmark_list_button'));
        await tester.ensureVisible(bmList);
        await tester.tap(bmList);
        await _pumpBounded(tester);
        expect(
          find.byKey(const Key('bodock_tbp_bookmarks_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.text('1 쪽').last);
        await _pumpBounded(tester);
        expect(find.text('1 쪽'), findsOneWidget);
        expect(penCtrl.strokes.length, 1);

        // Fullscreen toggle
        final beforeSize = tester.getSize(
          find.byKey(const Key('bodock_tbp_viewer_dialog')),
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_fullscreen_button')));
        await _pumpBounded(tester);
        final afterSize = tester.getSize(
          find.byKey(const Key('bodock_tbp_viewer_dialog')),
        );
        expect(afterSize.width, greaterThanOrEqualTo(beforeSize.width));
      },
    );
  });
}
