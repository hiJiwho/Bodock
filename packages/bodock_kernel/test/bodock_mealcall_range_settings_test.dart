import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mealCallManifest = BodockModuleManifest(
    id: 'meal-call',
    name: 'MealCallDock',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  testWidgets(
    'MealCallDock preserves 1~6 grade & 1~15 class defaults, configures/saves custom range, and restores it',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: mealCallManifest,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default compatibility: grades 1..6 and classes 1..15 exist
      expect(find.byKey(const Key('bodock_mealcall_grade_1')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_grade_6')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_class_1')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_class_15')), findsOneWidget);

      // Select grade 5 and class 12 before narrowing range to verify clamping
      await tester.tap(find.byKey(const Key('bodock_mealcall_grade_5')));
      await tester.tap(find.byKey(const Key('bodock_mealcall_class_12')));
      await tester.pump();
      expect(find.text('5학년 12반 급식 호출 보내기'), findsOneWidget);

      // Open range settings dialog -> select middle/high school (1~3) & max 8 classes
      await tester.tap(
        find.byKey(const Key('bodock_mealcall_range_settings_button')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('bodock_mealcall_preset_secondary')),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const Key('bodock_mealcall_max_class_input')),
        '8',
      );
      await tester.tap(
        find.byKey(const Key('bodock_mealcall_range_save_button')),
      );
      await tester.pumpAndSettle();

      // Only grades 1..3 and classes 1..8 are shown; selection clamped to 3학년 8반
      expect(find.byKey(const Key('bodock_mealcall_grade_1')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_grade_3')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_grade_4')), findsNothing);
      expect(find.byKey(const Key('bodock_mealcall_grade_6')), findsNothing);
      expect(find.byKey(const Key('bodock_mealcall_class_8')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_class_9')), findsNothing);
      expect(find.text('3학년 8반 급식 호출 보내기'), findsOneWidget);

      // "다음 반" wraps from 8반 -> 1반
      await tester.tap(
        find.byKey(const Key('bodock_mealcall_next_class_button')),
      );
      await tester.pump();
      expect(find.text('3학년 1반 급식 호출 보내기'), findsOneWidget);

      // Verify KV persistence
      final stored = await tester.runAsync(
        () => manager.syscalls.kvGet('sys-school', 'meal_call_range_settings'),
      );
      expect(stored, isA<Map>());
      expect((stored as Map)['minGrade'], 1);
      expect(stored['maxGrade'], 3);
      expect(stored['maxClass'], 8);

      // Re-mount fresh widget with same manager/KV -> restores saved 1~3학년 · 1~8반
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              key: const ValueKey('remounted_mealcall'),
              manager: manager,
              module: mealCallManifest,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_mealcall_grade_3')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_grade_4')), findsNothing);
      expect(find.byKey(const Key('bodock_mealcall_class_8')), findsOneWidget);
      expect(find.byKey(const Key('bodock_mealcall_class_9')), findsNothing);
    },
  );
}
