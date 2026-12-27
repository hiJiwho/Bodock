import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Track R-1: Low-spec / performance mode & offline cache timestamps', () {
    test('setLowSpecMode persists to SharedPreferences and adjusts rtdbPollInterval', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      expect(manager.lowSpecMode, isFalse);
      expect(manager.rtdbPollInterval, const Duration(seconds: 6));

      await manager.setLowSpecMode(true);
      expect(manager.lowSpecMode, isTrue);
      expect(manager.rtdbPollInterval, const Duration(seconds: 20));

      // Verify persistence across a fresh manager instance.
      final restored = BodockModuleManager();
      addTearDown(restored.dispose);
      await restored.loadLocalState();
      expect(restored.lowSpecMode, isTrue);
      expect(restored.rtdbPollInterval, const Duration(seconds: 20));
    });

    test('lastSyncAt exposes latest cached timestamp from timetable and meal caches', () async {
      // Seed timestamps relative to the KST Monday of the pinned "now" so the
      // cache never rolls into last week after a Sunday→Monday boundary.
      final nowUtc = DateTime.now().toUtc();
      final kstNow = nowUtc.add(const Duration(hours: 9));
      final mondayKst = DateTime.utc(
        kstNow.year,
        kstNow.month,
        kstNow.day - (kstNow.weekday - 1),
      );
      int kstMsOnMonday(int hour, int minute) => DateTime.utc(
            mondayKst.year,
            mondayKst.month,
            mondayKst.day,
            hour,
            minute,
          ).subtract(const Duration(hours: 9)).millisecondsSinceEpoch;
      final ttTs = kstMsOnMonday(8, 15);
      final mealTs = kstMsOnMonday(8, 45);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'updatedAt': ttTs,
          'periods': <Map<String, dynamic>>[],
        }),
        'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
          'updatedAt': mealTs,
          'dishes': <String>['현미밥'],
        }),
      });

      final manager = BodockModuleManager()..nowOverride = () => nowUtc;
      addTearDown(manager.dispose);
      await manager.loadLocalState();

      expect(manager.todayTimetableLastSyncAt?.millisecondsSinceEpoch, ttTs);
      expect(manager.todayMealLastSyncAt?.millisecondsSinceEpoch, mealTs);
      expect(manager.lastSyncAt?.millisecondsSinceEpoch, mealTs);
    });

    testWidgets('BodockLowSpecScope propagates to bodockLowSpecModeOf and bodockDisableAnimationsOf', (tester) async {
      bool? lowSpec;
      bool? disableAnim;
      Duration? motionDur;

      await tester.pumpWidget(
        MaterialApp(
          home: BodockLowSpecScope(
            enabled: true,
            child: Builder(
              builder: (context) {
                lowSpec = bodockLowSpecModeOf(context);
                disableAnim = bodockDisableAnimationsOf(context);
                motionDur = bodockMotionDuration(
                  context,
                  const Duration(milliseconds: 280),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(lowSpec, isTrue);
      expect(disableAnim, isTrue);
      expect(motionDur, Duration.zero);
    });
  });

  group('Track R-2: TimetableDock deterministic across all clock regimes', () {
    Future<void> pumpTimetableAt(
      WidgetTester tester, {
      required String nowIso,
    }) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'origin': 'comcigan',
          'grade': 1,
          'classNo': 1,
          'periods': <Map<String, dynamic>>[
            {'period': 1, 'subject': '국어', 'teacher': '김교사'},
            {'period': 2, 'subject': '수학', 'teacher': '이교사'},
          ],
          'days': <List<Map<String, dynamic>>>[
            <Map<String, dynamic>>[
              {'period': 1, 'subject': '국어', 'teacher': '김교사'},
              {'period': 2, 'subject': '수학', 'teacher': '이교사'},
            ],
            <Map<String, dynamic>>[],
            <Map<String, dynamic>>[],
            <Map<String, dynamic>>[],
            <Map<String, dynamic>>[
              {'period': 1, 'subject': '영어', 'teacher': '박교사'},
            ],
          ],
        }),
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.initialize());

      const manifest = BodockModuleManifest(
        id: 'mod-timetable',
        name: 'TimetableDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 700,
              child: BodockModuleView(
                manager: manager,
                module: manifest,
                initialParams: <String, dynamic>{'nowIso': nowIso},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
    }

    testWidgets('Monday pre-1st period (08:00) shows next-class banner AND unique grid cell', (tester) async {
      await pumpTimetableAt(tester, nowIso: '2026-12-21T08:00:00');
      final weeklyGrid = find.byKey(const Key('bodock_timetable_weekly_grid'));
      expect(weeklyGrid, findsOneWidget);
      expect(find.byKey(const Key('bodock_timetable_next_class_card')), findsOneWidget);
      expect(find.descendant(of: weeklyGrid, matching: find.textContaining('국어')), findsOneWidget);
    });

    testWidgets('Monday midnight (00:05) shows next-class banner deterministically', (tester) async {
      await pumpTimetableAt(tester, nowIso: '2026-12-21T00:05:00');
      expect(find.byKey(const Key('bodock_timetable_next_class_card')), findsOneWidget);
    });

    testWidgets('Monday afternoon (14:00) hides next-class banner after last period', (tester) async {
      await pumpTimetableAt(tester, nowIso: '2026-12-21T14:00:00');
      expect(find.byKey(const Key('bodock_timetable_next_class_card')), findsNothing);
    });

    testWidgets('Sunday weekend (10:00) hides next-class banner', (tester) async {
      await pumpTimetableAt(tester, nowIso: '2026-12-20T10:00:00');
      expect(find.byKey(const Key('bodock_timetable_next_class_card')), findsNothing);
    });
  });
}
