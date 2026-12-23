import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'T-2: bell schedule settings dialog Reset, Cancel, and Save buttons are hit-testable and responsive even on compact 960x540 viewports',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'origin': 'neis',
          'periods': <String>['국어', '수학'],
        }),
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.initialize());

      const timetableManifest = BodockModuleManifest(
        id: 'mod-timetable',
        name: 'TimetableDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: timetableManifest,
              initialParams: const <String, dynamic>{
                'nowIso': '2026-12-24T09:00:00',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open dialog -> edit field -> tap [기본값] -> restores default 08:40
      await tester.tap(
        find.byKey(const Key('bodock_timetable_settings_button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('bodock_time_settings_dialog')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('bodock_ts_first_period_start')),
        '09:15',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('1교시 09:15~'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('bodock_time_settings_reset_button')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('1교시 08:40~'), findsOneWidget);

      // 2. Tap [취소] -> closes dialog without saving
      await tester.enterText(
        find.byKey(const Key('bodock_ts_first_period_start')),
        '09:30',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('bodock_time_settings_cancel_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_time_settings_dialog')), findsNothing);
      expect(manager.timeSettings['firstPeriodStart'], isNot('09:30'));

      // 3. Reopen -> edit -> tap [저장] -> closes dialog and persists
      await tester.tap(
        find.byKey(const Key('bodock_timetable_settings_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('bodock_ts_first_period_start')),
        '08:50',
      );
      await tester.enterText(
        find.byKey(const Key('bodock_ts_lesson_duration')),
        '50',
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('bodock_time_settings_save_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_time_settings_dialog')), findsNothing);
      expect(manager.timeSettings['firstPeriodStart'], '08:50');
      expect(manager.timeSettings['lessonDuration'], 50);
    },
  );
}
