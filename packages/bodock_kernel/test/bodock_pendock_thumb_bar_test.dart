import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('BodockPenController strokesOfPage & removePage', () {
    test('strokesOfPage returns per-page strokes and empty list for out-of-range', () {
      final controller = BodockPenController();
      addTearDown(controller.dispose);

      // Draw a stroke on page 0.
      controller.beginStroke(const Offset(10, 10));
      controller.appendPoint(const Offset(50, 50));
      controller.endStroke();

      // Add page 1 (leave empty) and page 2 (draw highlighter stroke).
      controller.addPage();
      controller.addPage();
      controller.setHighlighter(true);
      controller.beginStroke(const Offset(20, 30));
      controller.appendPoint(const Offset(120, 40));
      controller.endStroke();

      expect(controller.pageCount, 3);
      expect(controller.strokesOfPage(0).length, 1);
      expect(controller.strokesOfPage(1), isEmpty);
      expect(controller.strokesOfPage(2).length, 1);
      expect(controller.strokesOfPage(2).first.isHighlighter, isTrue);
      expect(controller.strokesOfPage(-1), isEmpty);
      expect(controller.strokesOfPage(99), isEmpty);
    });

    test('removePage preserves at least 1 page, adjusts currentPage, and preserves JSON format', () {
      final controller = BodockPenController();
      addTearDown(controller.dispose);

      // Cannot remove the only page.
      controller.removePage(0);
      expect(controller.pageCount, 1);
      expect(controller.currentPage, 0);

      // Page 0: red stroke.
      controller.colorValue = 0xFFEF4444;
      controller.beginStroke(const Offset(10, 10));
      controller.appendPoint(const Offset(30, 30));
      controller.endStroke();

      // Page 1: green stroke.
      controller.addPage();
      controller.colorValue = 0xFF22C55E;
      controller.beginStroke(const Offset(40, 40));
      controller.appendPoint(const Offset(80, 80));
      controller.endStroke();

      // Page 2: blue stroke.
      controller.addPage();
      controller.colorValue = 0xFF3B82F6;
      controller.beginStroke(const Offset(100, 100));
      controller.appendPoint(const Offset(140, 140));
      controller.endStroke();

      expect(controller.currentPage, 2);

      // Remove page 1 while on page 2 -> currentPage shifts to 1 (still blue).
      controller.removePage(1);
      expect(controller.pageCount, 2);
      expect(controller.currentPage, 1);
      expect(controller.strokes.first.colorValue, 0xFF3B82F6);

      // Export and re-import into a fresh controller to verify JSON compatibility.
      final exported = controller.exportAllPagesJson();
      final restored = BodockPenController();
      addTearDown(restored.dispose);
      restored.importJson(exported);
      expect(restored.pageCount, 2);
      expect(restored.currentPage, 1);
      expect(restored.strokesOfPage(0).first.colorValue, 0xFFEF4444);
      expect(restored.strokesOfPage(1).first.colorValue, 0xFF3B82F6);

      // Remove last page (index 1) -> currentPage clamps to 0.
      controller.removePage(1);
      expect(controller.pageCount, 1);
      expect(controller.currentPage, 0);
      expect(controller.strokes.first.colorValue, 0xFFEF4444);

      // Further removePage is a no-op (minimum 1 page).
      controller.removePage(0);
      expect(controller.pageCount, 1);
      expect(controller.strokes.first.colorValue, 0xFFEF4444);
    });
  });

  group('BodockPenDockView page thumbnail bar widget', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'displays thumbnail bar, switches pages on tap, adds/deletes pages, and preserves minimum 1 page',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = BodockPenController();
        addTearDown(controller.dispose);

        // Draw an initial stroke on page 1.
        controller.colorValue = 0xFFFFFFFF;
        controller.beginStroke(const Offset(30, 30));
        controller.appendPoint(const Offset(180, 120));
        controller.endStroke();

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

        // Thumbnail bar and page 1 thumbnail + add tile are visible; no delete button on single page.
        expect(find.byKey(const Key('pendock_page_thumb_bar')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_thumb_0')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_thumb_add')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_delete_0')), findsNothing);

        // Tap '+ 페이지 추가' tile -> adds page 2 and selects it.
        await tester.tap(find.byKey(const Key('pendock_page_thumb_add')));
        await tester.pumpAndSettle();

        expect(controller.pageCount, 2);
        expect(controller.currentPage, 1);
        expect(find.byKey(const Key('pendock_page_thumb_1')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_delete_1')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_delete_0')), findsNothing);

        // Draw highlighter stroke on page 2.
        controller.setHighlighter(true);
        controller.colorValue = 0xFFEAB308;
        controller.beginStroke(const Offset(60, 60));
        controller.appendPoint(const Offset(240, 160));
        controller.endStroke();
        await tester.pumpAndSettle();

        // Tap page 1 thumbnail -> switches back to page 0.
        await tester.tap(find.byKey(const Key('pendock_page_thumb_0')));
        await tester.pumpAndSettle();

        expect(controller.currentPage, 0);
        expect(find.byKey(const Key('pendock_page_delete_0')), findsOneWidget);
        expect(find.byKey(const Key('pendock_page_delete_1')), findsNothing);

        // Tap delete button on page 0 -> removes page 0, leaves 1 page (former page 1), hides delete button.
        await tester.tap(find.byKey(const Key('pendock_page_delete_0')));
        await tester.pumpAndSettle();

        expect(controller.pageCount, 1);
        expect(controller.currentPage, 0);
        expect(controller.strokes.first.isHighlighter, isTrue);
        expect(find.byKey(const Key('pendock_page_delete_0')), findsNothing);
        expect(find.byKey(const Key('pendock_page_thumb_1')), findsNothing);
      },
    );
  });
}
