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
}
