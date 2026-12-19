import 'dart:convert';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PEN-1: BodockPenSlotStore & legacy migration', () {
    test('migrates legacy pendock_doc_v1 JSON into first named slot', () async {
      final legacy = BodockPenController();
      addTearDown(legacy.dispose);
      legacy.beginStroke(const Offset(10, 20));
      legacy.appendPoint(const Offset(50, 60));
      legacy.endStroke();
      legacy.addPage();
      legacy.beginStroke(const Offset(100, 120));
      legacy.appendPoint(const Offset(140, 160));
      legacy.endStroke();

      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockPenDockStorageKey: legacy.exportAllPagesJson(),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);

      final slots = await store.loadSlots();
      expect(slots.length, 1);
      expect(slots.first.name, kBodockPenDockDefaultSlotName);
      expect(slots.first.pageCount, 2);
      expect(store.getActiveSlotId(), slots.first.id);

      final migrated = await store.loadSlot(slots.first.id);
      expect(migrated, isNotNull);
      expect(migrated!.panes.first.pages.length, 2);
      expect(migrated.panes.first.currentPage, 1);
      expect(migrated.panes.first.pages[0].length, 1);
      expect(migrated.panes.first.pages[1].length, 1);
    });

    test('supports saveNew, load, overwrite, rename, delete round-trip', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);

      final docA = BodockPenDocument(
        splitMode: BodockPenSplitMode.split2,
        activePane: 1,
        panes: const <BodockPenPaneDoc>[
          BodockPenPaneDoc(
            background: BodockPenBackground.grid,
            currentPage: 0,
            pages: <List<BodockPenStroke>>[
              <BodockPenStroke>[
                BodockPenStroke(
                  points: <Offset>[Offset(0, 0), Offset(100, 100)],
                  colorValue: 0xFFEF4444,
                  strokeWidth: 4,
                  shapeType: BodockPenShapeType.line,
                ),
              ],
            ],
          ),
          BodockPenPaneDoc(
            background: BodockPenBackground.lined,
            currentPage: 0,
            pages: <List<BodockPenStroke>>[
              <BodockPenStroke>[
                BodockPenStroke(
                  points: <Offset>[Offset(10, 10), Offset(80, 50)],
                  colorValue: 0xFF3B82F6,
                  strokeWidth: 6,
                  shapeType: BodockPenShapeType.rect,
                ),
              ],
            ],
          ),
        ],
      );

      final slotA = await store.saveNewSlot('1교시 수학', docA, nowMs: 1000);
      expect(slotA.name, '1교시 수학');
      expect(slotA.splitCount, 2);
      expect(store.getActiveSlotId(), slotA.id);

      final docB = BodockPenDocument(
        splitMode: BodockPenSplitMode.split4,
        activePane: 3,
        panes: <BodockPenPaneDoc>[
          BodockPenPaneDoc.empty(background: BodockPenBackground.white),
          BodockPenPaneDoc.empty(background: BodockPenBackground.grid),
          BodockPenPaneDoc.empty(background: BodockPenBackground.lined),
          const BodockPenPaneDoc(
            background: BodockPenBackground.chalkboard,
            currentPage: 0,
            pages: <List<BodockPenStroke>>[
              <BodockPenStroke>[
                BodockPenStroke(
                  points: <Offset>[Offset(5, 5), Offset(90, 90)],
                  colorValue: 0xFFFFFFFF,
                  strokeWidth: 3,
                  shapeType: BodockPenShapeType.arrow,
                ),
              ],
            ],
          ),
        ],
      );
      final slotB = await store.saveNewSlot('2교시 과학', docB, nowMs: 2000);
      expect((await store.loadSlots()).length, 2);

      // Load slotA and verify multi-pane + background + shape persisted
      final loadedA = await store.loadSlot(slotA.id);
      expect(loadedA, isNotNull);
      expect(loadedA!.splitMode, BodockPenSplitMode.split2);
      expect(loadedA.activePane, 1);
      expect(loadedA.normalizedPanes[0].background, BodockPenBackground.grid);
      expect(
        loadedA.normalizedPanes[0].pages[0].first.shapeType,
        BodockPenShapeType.line,
      );
      expect(loadedA.normalizedPanes[1].background, BodockPenBackground.lined);
      expect(
        loadedA.normalizedPanes[1].pages[0].first.shapeType,
        BodockPenShapeType.rect,
      );

      // Rename slotA
      final renamed = await store.renameSlot(slotA.id, '1교시 도형');
      expect(renamed?.name, '1교시 도형');

      // Overwrite slotA with docB
      final overwritten = await store.overwriteSlot(slotA.id, docB, nowMs: 3000);
      expect(overwritten.splitCount, 4);
      final loadedA2 = await store.loadSlot(slotA.id);
      expect(loadedA2!.splitMode, BodockPenSplitMode.split4);
      expect(
        loadedA2.normalizedPanes[3].pages[0].first.shapeType,
        BodockPenShapeType.arrow,
      );

      // Delete active slot (slotA) -> falls back to remaining slot (slotB)
      final deleted = await store.deleteSlot(slotA.id);
      expect(deleted, isTrue);
      final remaining = await store.loadSlots();
      expect(remaining.length, 1);
      expect(remaining.first.id, slotB.id);
      expect(store.getActiveSlotId(), slotB.id);

      // Backward compat mirror key still holds valid JSON parseable by controller
      final mirror = prefs.getString(kBodockPenDockStorageKey);
      expect(mirror, isNotNull);
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);
      ctrl.importJson(mirror!);
      expect(ctrl.pageCount, greaterThanOrEqualTo(1));
    });
  });

  group('PEN-2: Pure SVG generation & PNG rendering', () {
    test('buildBodockPenPageSvg emits background, grid/lined, paths, and all shapes', () {
      final strokes = <BodockPenStroke>[
        const BodockPenStroke(
          points: <Offset>[Offset(10, 10), Offset(40, 30), Offset(80, 20)],
          colorValue: 0xFFFFFFFF,
          strokeWidth: 4,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(15, 15)],
          colorValue: 0xFFEF4444,
          strokeWidth: 6,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(20, 40), Offset(100, 90)],
          colorValue: 0xFF22C55E,
          strokeWidth: 12,
          isHighlighter: true,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(0, 0), Offset(200, 50)],
          colorValue: 0xFF3B82F6,
          strokeWidth: 3,
          shapeType: BodockPenShapeType.line,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(10, 20), Offset(110, 90)],
          colorValue: 0xFFF97316,
          strokeWidth: 4,
          shapeType: BodockPenShapeType.rect,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(50, 50), Offset(150, 130)],
          colorValue: 0xFF8B5CF6,
          strokeWidth: 4,
          shapeType: BodockPenShapeType.ellipse,
        ),
        const BodockPenStroke(
          points: <Offset>[Offset(20, 100), Offset(180, 140)],
          colorValue: 0xFFEAB308,
          strokeWidth: 5,
          shapeType: BodockPenShapeType.arrow,
        ),
      ];

      final svgGrid = buildBodockPenPageSvg(
        strokes: strokes,
        background: BodockPenBackground.grid,
        width: 800,
        height: 600,
        title: '테스트 <판서> & "샘플"',
      );

      expect(svgGrid, contains('xmlns="http://www.w3.org/2000/svg"'));
      expect(svgGrid, contains('viewBox="0 0 800 600"'));
      expect(svgGrid, contains('<title>테스트 &lt;판서&gt; &amp; &quot;샘플&quot;</title>'));
      expect(svgGrid, contains('fill="#FAFAFC"'));
      expect(svgGrid, contains('stroke="#CBD5E1"'));
      expect(svgGrid, contains('<path d="M 10 10'));
      expect(svgGrid, contains('<circle cx="15" cy="15"'));
      expect(svgGrid, contains('stroke-opacity="0.400"'));
      expect(svgGrid, contains('<line x1="0" y1="0" x2="200" y2="50"'));
      expect(svgGrid, contains('<rect x="10" y="20" width="100" height="70"'));
      expect(svgGrid, contains('<ellipse cx="100" cy="90" rx="50" ry="40"'));
      expect(svgGrid, contains('<polyline points='));

      final svgLined = buildBodockPenPageSvg(
        strokes: const <BodockPenStroke>[],
        background: BodockPenBackground.lined,
        width: 400,
        height: 300,
      );
      expect(svgLined, contains('fill="#FFFDF7"'));
      expect(svgLined, contains('stroke="#EF4444"'));
    });

    test('buildBodockPenAllPagesSvg stacks pages with transforms', () {
      final svg = buildBodockPenAllPagesSvg(
        pages: const <List<BodockPenStroke>>[
          <BodockPenStroke>[
            BodockPenStroke(
              points: <Offset>[Offset(10, 10), Offset(50, 50)],
              colorValue: 0xFFFFFFFF,
              strokeWidth: 4,
              shapeType: BodockPenShapeType.line,
            ),
          ],
          <BodockPenStroke>[
            BodockPenStroke(
              points: <Offset>[Offset(20, 20), Offset(90, 90)],
              colorValue: 0xFFEF4444,
              strokeWidth: 4,
              shapeType: BodockPenShapeType.rect,
            ),
          ],
        ],
        background: BodockPenBackground.chalkboard,
        width: 400,
        height: 200,
        pageGap: 20,
      );

      expect(svg, contains('viewBox="0 0 400 420"'));
      expect(svg, contains('<g id="page-1" transform="translate(0, 0)">'));
      expect(svg, contains('<g id="page-2" transform="translate(0, 220)">'));
      expect(svg, contains('fill="#14352A"'));
    });

    test('renderBodockPenPagePng returns valid PNG header bytes', () async {
      final bytes = await renderBodockPenPagePng(
        strokes: const <BodockPenStroke>[
          BodockPenStroke(
            points: <Offset>[Offset(10, 10), Offset(90, 60)],
            colorValue: 0xFFFFFFFF,
            strokeWidth: 4,
            shapeType: BodockPenShapeType.arrow,
          ),
        ],
        background: BodockPenBackground.chalkboard,
        width: 160,
        height: 120,
      );
      expect(bytes.length, greaterThan(32));
      // PNG magic bytes: 89 50 4E 47 0D 0A 1A 0A
      expect(
        bytes.sublist(0, 8),
        equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );
    });
  });

  group('Shapes & laser controller behavior', () {
    test('shape strokes support undo/redo, clear, hit-test erase, and JSON round-trip', () {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);

      // Draw a line from (0,0) to (100,0)
      ctrl.setShapeMode(BodockPenShapeType.line);
      ctrl.beginStroke(const Offset(0, 0));
      ctrl.appendPoint(const Offset(50, 50));
      ctrl.appendPoint(const Offset(100, 0));
      ctrl.endStroke();

      expect(ctrl.strokes.length, 1);
      final line = ctrl.strokes.first;
      expect(line.shapeType, BodockPenShapeType.line);
      expect(line.points, equals(const <Offset>[Offset(0, 0), Offset(100, 0)]));

      // Undo / redo
      ctrl.undo();
      expect(ctrl.strokes, isEmpty);
      ctrl.redo();
      expect(ctrl.strokes.length, 1);

      // Draw a rect (20,20)-(120,100) and ellipse (150,20)-(250,100) and arrow
      ctrl.setShapeMode(BodockPenShapeType.rect);
      ctrl.beginStroke(const Offset(20, 20));
      ctrl.appendPoint(const Offset(120, 100));
      ctrl.endStroke();

      ctrl.setShapeMode(BodockPenShapeType.ellipse);
      ctrl.beginStroke(const Offset(150, 20));
      ctrl.appendPoint(const Offset(250, 100));
      ctrl.endStroke();

      ctrl.setShapeMode(BodockPenShapeType.arrow);
      ctrl.beginStroke(const Offset(10, 150));
      ctrl.appendPoint(const Offset(150, 150));
      ctrl.endStroke();

      expect(ctrl.strokes.length, 4);

      // JSON round-trip preserves shapeType
      final json = ctrl.exportAllPagesJson();
      final restored = BodockPenController();
      addTearDown(restored.dispose);
      restored.importJson(json);
      expect(
        restored.strokes.map((s) => s.shapeType).toList(),
        equals(const <BodockPenShapeType>[
          BodockPenShapeType.line,
          BodockPenShapeType.rect,
          BodockPenShapeType.ellipse,
          BodockPenShapeType.arrow,
        ]),
      );

      // Partial eraser hits midpoint of the line (far from endpoints!)
      ctrl.setPartialEraser(true);
      ctrl.eraseAt(const Offset(50, 0), radius: 10);
      expect(ctrl.strokes.length, 3);
      expect(ctrl.strokes.any((s) => s.shapeType == BodockPenShapeType.line), isFalse);

      // Laser mode does not add any strokes
      ctrl.setLaser(true);
      ctrl.beginStroke(const Offset(10, 10));
      ctrl.appendPoint(const Offset(50, 50));
      ctrl.endStroke();
      expect(ctrl.strokes.length, 3);
    });
  });

  group('BodockPenDockView 4B widget integration', () {
    testWidgets('supports 1/2/4 split panes, laser exclusion, shapes, export, and web popup inline toast',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final exportedFiles = <({String fileName, String mimeType, Uint8List bytes})>[];
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);

      // Host WITHOUT Scaffold to verify PR #92 inline toast fallback still works!
      await tester.pumpWidget(
        MaterialApp(
          home: BodockPenDockView(
            controller: ctrl,
            autoLoad: false,
            exportSaver: ({required bytes, required fileName, required mimeType}) async {
              exportedFiles.add((fileName: fileName, mimeType: mimeType, bytes: bytes));
              return fileName;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toolbar controls present
      expect(find.byKey(const Key('pendock_tool_line')), findsOneWidget);
      expect(find.byKey(const Key('pendock_tool_rect')), findsOneWidget);
      expect(find.byKey(const Key('pendock_tool_ellipse')), findsOneWidget);
      expect(find.byKey(const Key('pendock_tool_arrow')), findsOneWidget);
      expect(find.byKey(const Key('pendock_tool_laser')), findsOneWidget);
      expect(find.byKey(const Key('pendock_split_1')), findsOneWidget);
      expect(find.byKey(const Key('pendock_split_2')), findsOneWidget);
      expect(find.byKey(const Key('pendock_split_4')), findsOneWidget);
      expect(find.byKey(const Key('pendock_slots_btn')), findsOneWidget);
      expect(find.byKey(const Key('pendock_export_menu')), findsOneWidget);

      // Draw a rectangle via controller after tapping shape tool
      await tester.tap(find.byKey(const Key('pendock_tool_rect')));
      await tester.pump();
      expect(ctrl.shapeMode, BodockPenShapeType.rect);
      ctrl.beginStroke(const Offset(30, 30));
      ctrl.appendPoint(const Offset(140, 100));
      ctrl.endStroke();
      expect(ctrl.strokes.length, 1);

      // Laser pointer drag does not persist to strokes and fades out cleanly
      await tester.tap(find.byKey(const Key('pendock_tool_laser')));
      await tester.pump();
      expect(ctrl.laserMode, isTrue);
      await tester.dragFrom(const Offset(200, 350), const Offset(80, 40));
      await tester.pump(const Duration(milliseconds: 100));
      expect(ctrl.strokes.length, 1);
      // Advance past 1.4s fade so laser timer cancels cleanly
      await tester.pump(const Duration(milliseconds: 1800));

      // Switch to 2-split and 4-split panes
      await tester.tap(find.byKey(const Key('pendock_split_2')));
      await tester.pump();
      expect(find.byKey(const Key('pendock_pane_0')), findsOneWidget);
      expect(find.byKey(const Key('pendock_pane_1')), findsOneWidget);
      expect(find.byKey(const Key('pendock_pane_2')), findsNothing);

      await tester.tap(find.byKey(const Key('pendock_split_4')));
      await tester.pump();
      expect(find.byKey(const Key('pendock_pane_3')), findsOneWidget);

      // Save triggers inline toast fallback (PR #92 regression guard)
      await tester.tap(find.byKey(const Key('pendock_save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('pendock_inline_toast')), findsOneWidget);

      // Export SVG current page via menu
      await tester.tap(find.byKey(const Key('pendock_export_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pendock_export_svg_current')));
      await tester.pumpAndSettle();
      expect(exportedFiles.length, 1);
      expect(exportedFiles.first.mimeType, contains('image/svg+xml'));
      expect(exportedFiles.first.fileName, endsWith('.svg'));
      final svgText = utf8.decode(exportedFiles.first.bytes);
      expect(svgText, contains('<rect x="30" y="30" width="110" height="70"'));

      // Export PNG current page via menu (ui.Image.toByteData runs off FakeAsync)
      await tester.tap(find.byKey(const Key('pendock_export_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pendock_export_png_current')));
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && exportedFiles.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pumpAndSettle();
      expect(exportedFiles.length, 2);
      expect(exportedFiles.last.mimeType, 'image/png');
      expect(exportedFiles.last.fileName, endsWith('.png'));

      // Open slots dialog, create a new named slot, rename & close
      await tester.tap(find.byKey(const Key('pendock_slots_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pendock_slots_dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('pendock_slot_save_new_input')),
        '모둠토론',
      );
      await tester.tap(find.byKey(const Key('pendock_slot_save_new_btn')));
      await tester.pumpAndSettle();
      expect(find.text('모둠토론'), findsWidgets);

      // Flush pending auto-save / toast timers
      await tester.pump(const Duration(seconds: 3));
    });

    test('PenDock module description matches implemented capabilities (WEB-13)', () {
      final manifest = BodockModuleManager.builtInCatalogModules
          .firstWhere((m) => m.id == 'mod-pendock');
      expect(manifest.description, contains('1·2·4분할'));
      expect(manifest.description, contains('도형'));
      expect(manifest.description, contains('레이저'));
      expect(manifest.description, contains('PNG/SVG'));
    });
  });
}
