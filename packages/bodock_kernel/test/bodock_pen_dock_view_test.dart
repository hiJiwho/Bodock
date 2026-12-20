import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('PenDock toolbar renders all required controls and 8 colors',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = BodockPenController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockPenDockView(
            controller: controller,
            autoLoad: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pendock_tool_pen')), findsOneWidget);
    expect(find.byKey(const Key('pendock_tool_highlighter')), findsOneWidget);
    expect(find.byKey(const Key('pendock_tool_eraser')), findsOneWidget);
    expect(find.byKey(const Key('pendock_tool_clear')), findsOneWidget);
    expect(find.byKey(const Key('pendock_tool_undo')), findsOneWidget);
    expect(find.byKey(const Key('pendock_tool_redo')), findsOneWidget);
    expect(find.byKey(const Key('pendock_bg_toggle')), findsOneWidget);
    expect(find.byKey(const Key('pendock_page_prev')), findsOneWidget);
    expect(find.byKey(const Key('pendock_page_next')), findsOneWidget);
    expect(find.byKey(const Key('pendock_page_add')), findsOneWidget);
    expect(find.byKey(const Key('pendock_save')), findsOneWidget);
    expect(find.byKey(const Key('pendock_load')), findsOneWidget);
    expect(find.byKey(const Key('pendock_canvas')), findsOneWidget);

    for (var i = 0; i < 8; i++) {
      expect(find.byKey(Key('pendock_color_$i')), findsOneWidget);
    }
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(Key('pendock_width_$i')), findsOneWidget);
    }
  });

  testWidgets('PenDock stroke add -> undo decreases strokes and highlighter x4',
      (tester) async {
    final controller = BodockPenController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockPenDockView(
            controller: controller,
            autoLoad: false,
            autoSaveDebounce: const Duration(milliseconds: 50),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller.strokeWidth = 6.0;
    controller.beginStroke(const Offset(10, 10));
    controller.appendPoint(const Offset(40, 40));
    controller.endStroke();
    expect(controller.strokes.length, 1);
    expect(controller.strokes.last.strokeWidth, 6.0);
    expect(controller.strokes.last.isHighlighter, isFalse);

    // Switch to highlighter: width x4 and alpha 0x66
    await tester.tap(find.byKey(const Key('pendock_tool_highlighter')));
    await tester.pump();
    controller.beginStroke(const Offset(20, 20));
    controller.appendPoint(const Offset(80, 20));
    controller.endStroke();
    expect(controller.strokes.length, 2);
    expect(controller.strokes.last.isHighlighter, isTrue);
    expect(controller.strokes.last.strokeWidth, 24.0);
    expect(controller.highlighterAlpha, 0x66);

    // Undo via toolbar button
    await tester.pump();
    await tester.tap(find.byKey(const Key('pendock_tool_undo')));
    await tester.pump();
    expect(controller.strokes.length, 1);

    // Wait past debounce so no pending timer remains
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('PenDock saves and restores all pages via pendock_doc_v1 JSON',
      (tester) async {
    final writer = BodockPenController();
    addTearDown(writer.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockPenDockView(
            controller: writer,
            autoLoad: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    writer.beginStroke(const Offset(12, 18));
    writer.appendPoint(const Offset(60, 80));
    writer.endStroke();
    writer.addPage();
    writer.beginStroke(const Offset(100, 120));
    writer.appendPoint(const Offset(160, 180));
    writer.endStroke();

    await tester.tap(find.byKey(const Key('pendock_save')));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final savedJson = prefs.getString(kBodockPenDockStorageKey);
    expect(savedJson, isNotNull);
    expect(savedJson, isNotEmpty);

    // Restore into a fresh controller via Load button
    final reader = BodockPenController();
    addTearDown(reader.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockPenDockView(
            controller: reader,
            autoLoad: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(reader.pageCount, 1);
    expect(reader.strokes, isEmpty);

    await tester.tap(find.byKey(const Key('pendock_load')));
    await tester.pumpAndSettle();

    expect(reader.pageCount, 2);
    expect(reader.currentPage, 1);
    expect(reader.strokes.length, 1);
    reader.setPage(0);
    expect(reader.strokes.length, 1);
  });

  group('Defect #2: PenDock clear confirmation & undoable clear', () {
    testWidgets(
      'clear button is disabled on empty page and opens confirmation dialog when strokes exist',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final controller = BodockPenController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockPenDockView(
                controller: controller,
                autoLoad: false,
                autoSaveDebounce: const Duration(milliseconds: 50),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty page: clear button disabled, no dialog on tap
        final emptyClearInkWell = tester.widget<InkWell>(
          find.byKey(const Key('pendock_tool_clear')),
        );
        expect(emptyClearInkWell.onTap, isNull);
        await tester.tap(
          find.byKey(const Key('pendock_tool_clear')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);

        // Add 2 strokes
        controller.beginStroke(const Offset(20, 20));
        controller.appendPoint(const Offset(120, 80));
        controller.endStroke();
        controller.beginStroke(const Offset(40, 100));
        controller.appendPoint(const Offset(180, 140));
        controller.endStroke();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(controller.strokes.length, 2);

        // Tap clear -> opens confirmation dialog, strokes NOT deleted yet
        await tester.tap(find.byKey(const Key('pendock_tool_clear')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('pendock_clear_confirm_dialog')),
          findsOneWidget,
        );
        expect(find.text('현재 페이지의 판서를 모두 지울까요?'), findsOneWidget);
        expect(controller.strokes.length, 2);

        // Cancel -> dialog closes, strokes preserved
        await tester.tap(find.byKey(const Key('pendock_clear_cancel')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(controller.strokes.length, 2);
        expect(controller.canRedo, isFalse);

        // Tap clear again & Confirm -> clears strokes AND keeps Undo enabled
        await tester.tap(find.byKey(const Key('pendock_tool_clear')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('pendock_clear_confirm')));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(AlertDialog), findsNothing);
        expect(controller.strokes, isEmpty);
        expect(controller.canUndo, isTrue);
        expect(
          tester.widget<InkWell>(find.byKey(const Key('pendock_tool_undo'))).onTap,
          isNotNull,
        );
        expect(
          tester.widget<InkWell>(find.byKey(const Key('pendock_tool_clear'))).onTap,
          isNull,
        );

        // Undo restores all cleared strokes & enables Redo
        await tester.tap(find.byKey(const Key('pendock_tool_undo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(controller.strokes.length, 2);
        expect(controller.canRedo, isTrue);

        // Redo clears strokes again
        await tester.tap(find.byKey(const Key('pendock_tool_redo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(controller.strokes, isEmpty);
        expect(controller.canUndo, isTrue);
      },
    );

    test('clear undo/redo history is isolated per page', () {
      final controller = BodockPenController();
      addTearDown(controller.dispose);

      // Page 0: 1 stroke
      controller.beginStroke(const Offset(10, 10));
      controller.appendPoint(const Offset(50, 50));
      controller.endStroke();

      // Page 1: 2 strokes
      controller.addPage();
      controller.beginStroke(const Offset(15, 15));
      controller.appendPoint(const Offset(60, 60));
      controller.endStroke();
      controller.beginStroke(const Offset(25, 25));
      controller.appendPoint(const Offset(70, 70));
      controller.endStroke();

      controller.clear();
      expect(controller.strokes, isEmpty);
      expect(controller.canUndo, isTrue);
      expect(controller.strokesOfPage(0).length, 1);

      controller.undo();
      expect(controller.strokes.length, 2);
      expect(controller.strokesOfPage(0).length, 1);

      controller.redo();
      expect(controller.strokes, isEmpty);
      expect(controller.strokesOfPage(0).length, 1);
    });
  });
}
