@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/models/classroom_routine_preset.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpHome(
    WidgetTester tester, {
    Size viewportSize = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          engineClient: engine,
          fixedClock: DateTime(2026, 12, 21, 9, 0),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  group('Home bottom 「수업 루틴」 button regression', () {
    testWidgets(
      'single tap opens RoutinePresetSheet, supports apply/undo and custom preset save/delete',
      (tester) async {
        await pumpHome(tester);

        final routineBtn = find.byKey(const Key('routine_preset_button'));
        expect(routineBtn, findsOneWidget);
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // Single tap opens sheet immediately.
        await tester.tap(routineBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        // Save current layout as a custom preset.
        await tester.tap(find.byKey(const Key('routine_preset_save_current_button')));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        await tester.enterText(
          find.byKey(const Key('routine_preset_save_name_field')),
          '수학 모둠 수업',
        );
        await tester.tap(
          find.byKey(const Key('routine_preset_save_confirm_button')),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        final sheetScrollable = find.descendant(
          of: find.byType(RoutinePresetSheet),
          matching: find.byType(Scrollable),
        ).first;
        await tester.scrollUntilVisible(
          find.text('수학 모둠 수업'),
          200,
          scrollable: sheetScrollable,
        );
        expect(find.text('수학 모둠 수업'), findsOneWidget);

        // Delete the custom preset and verify it disappears cleanly.
        final deleteBtn = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('routine_preset_delete_custom_'),
        );
        expect(deleteBtn, findsOneWidget);
        await tester.ensureVisible(deleteBtn);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(deleteBtn);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(
          find.byKey(const Key('routine_preset_delete_confirm_button')),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('수학 모둠 수업'), findsNothing);

        // Apply a built-in preset (closes sheet and shows Undo snackbar).
        final firstBuiltInId = ClassroomRoutinePreset.builtInPresets.first.id;
        final applyBtn = find.byKey(Key('routine_preset_apply_$firstBuiltInId'));
        await tester.scrollUntilVisible(
          applyBtn,
          -200,
          scrollable: sheetScrollable,
        );
        await tester.ensureVisible(applyBtn);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(applyBtn);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsNothing);
        expect(find.text('되돌리기'), findsOneWidget);

        // Reopen sheet, undo last apply, and verify confirmation.
        await tester.tap(routineBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);
        final undoBtn = find.byKey(const Key('routine_preset_undo_button'));
        expect(undoBtn, findsOneWidget);
        await tester.tap(undoBtn);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('이전 화면 배치로 되돌렸습니다.'), findsOneWidget);
      },
    );

    testWidgets(
      'keyboard Enter and Space activate focused routine_preset_button',
      (tester) async {
        await pumpHome(tester);

        final routineBtn = find.byKey(const Key('routine_preset_button'));
        expect(routineBtn, findsOneWidget);

        // Focus the InkWell's live FocusNode via descendant element and press Enter.
        final labelElement = tester.element(
          find.descendant(of: routineBtn, matching: find.text('수업 루틴')),
        );
        final targetNode = Focus.of(labelElement);
        targetNode.requestFocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        // Dismiss with Escape, re-focus, and activate with Space.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsNothing);

        targetNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);
      },
    );

    testWidgets(
      'dismissing RoutinePresetSheet resets open guard so button reopens cleanly without stalling',
      (tester) async {
        await pumpHome(tester);

        final routineBtn = find.byKey(const Key('routine_preset_button'));
        expect(routineBtn, findsOneWidget);

        // Open, dismiss, and immediately reopen to ensure finally resets _isRoutinePresetSheetOpen.
        await tester.tap(routineBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsNothing);

        await tester.tap(routineBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(RoutinePresetSheet), findsOneWidget);
      },
    );
  });
}
