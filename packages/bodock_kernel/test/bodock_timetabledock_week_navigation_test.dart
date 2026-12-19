import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const timetableManifest = BodockModuleManifest(
    id: 'mod-timetable',
    name: 'TimetableDock',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  testWidgets(
    'TimetableDock navigates previous/next weeks, refetches by week offset, and returns to current week',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Wednesday 2026-12-23 -> week is 12/21 (Mon) ~ 12/25 (Fri)
      const nowIso = '2026-12-23T09:00:00';

      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'grade': 1,
          'classNo': 1,
          'weekday': 3,
          'origin': 'comcigan',
          'schoolName': '양동중학교',
          'days': [
            [
              {'subject': '이번주국어'},
            ],
            [
              {'subject': '이번주영어'},
            ],
            [
              {'subject': '이번주수학'},
            ],
            [
              {'subject': '이번주과학'},
            ],
            [
              {'subject': '이번주체육'},
            ],
          ],
          'periods': [
            {'subject': '이번주수학'},
          ],
        }),
      });

      final fetchedOffsets = <int>[];
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.loadLocalState());

      manager.syscalls.registerService('sys-neis', (method, params) async {
        if (method == 'getTimetable') {
          final offset = (params['offset'] as num?)?.toInt() ?? 0;
          fetchedOffsets.add(offset);
          final prefix = offset > 0 ? '다음주' : (offset < 0 ? '지난주' : '이번주');
          return <String, dynamic>{
            'grade': 1,
            'classNo': 1,
            'weekday': 3,
            'origin': 'comcigan',
            'schoolName': '양동중학교',
            'days': [
              [
                {'subject': '${prefix}물리'},
              ],
              [
                {'subject': '${prefix}화학'},
              ],
              [
                {'subject': '${prefix}정보'},
              ],
              [
                {'subject': '${prefix}미술'},
              ],
              [
                {'subject': '${prefix}음악'},
              ],
            ],
            'periods': [
              {'subject': '${prefix}정보'},
            ],
          };
        }
        return <String, dynamic>{'ok': true};
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: timetableManifest,
              initialParams: const {'nowIso': nowIso},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Default: current week (offset 0)
      expect(
        find.byKey(const Key('bodock_timetable_week_label')),
        findsOneWidget,
      );
      expect(find.text('이번 주 (12/21~12/25)'), findsOneWidget);
      expect(find.text('이번주국어'), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_timetable_this_week_button')),
        findsNothing,
      );

      // Navigate to next week (+1)
      await tester.tap(find.byKey(const Key('bodock_timetable_next_week')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(fetchedOffsets, contains(1));
      expect(find.text('다음 주 (12/28~1/1)'), findsOneWidget);
      expect(find.text('다음주물리'), findsOneWidget);
      expect(find.text('이번주국어'), findsNothing);
      expect(
        find.byKey(const Key('bodock_timetable_this_week_button')),
        findsOneWidget,
      );

      // Return to current week via "이번 주" button
      await tester.tap(
        find.byKey(const Key('bodock_timetable_this_week_button')),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('이번 주 (12/21~12/25)'), findsOneWidget);
      expect(find.text('이번주국어'), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_timetable_this_week_button')),
        findsNothing,
      );

      // Navigate to previous week (-1)
      await tester.tap(find.byKey(const Key('bodock_timetable_prev_week')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(fetchedOffsets, contains(-1));
      expect(find.text('지난 주 (12/14~12/18)'), findsOneWidget);
      expect(find.text('지난주물리'), findsOneWidget);
      expect(
        find.byKey(const Key('bodock_timetable_this_week_button')),
        findsOneWidget,
      );
    },
  );
}
