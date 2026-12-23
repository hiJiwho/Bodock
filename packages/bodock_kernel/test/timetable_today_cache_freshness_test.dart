import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'T-1: loadLocalState invalidates and removes last-week cached today timetable (weekFromMd/weekFromYmd mismatch)',
    () async {
      // Exact QA2 Sp scenario: Thu 2026-12-24 with stale last-week weekend cache (12/14~12/18)
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'grade': 1,
          'classNo': 1,
          'weekday': 1,
          'isWeekend': true,
          'weekFromMd': '20261214',
          'weekToMd': '20261218',
          'origin': 'neis',
          'periods': [
            {'period': 1, 'subject': '음악'},
          ],
        }),
      });

      final manager = BodockModuleManager()
        ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu 2026-12-24
      addTearDown(manager.dispose);

      await manager.loadLocalState();

      expect(manager.cachedTodayTimetable, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bodock_cache_today_timetable_v1'), isNull);
    },
  );

  test(
    'T-1: same-week weekday/weekend rollover reconciles periods from days matrix to today',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'grade': 1,
          'classNo': 1,
          'weekday': 1,
          'isWeekend': true,
          'weekFromYmd': '20261221',
          'weekToYmd': '20261225',
          'origin': 'comcigan',
          'days': [
            [
              {'period': 1, 'subject': '음악'},
            ],
            [
              {'period': 1, 'subject': '국어'},
            ],
            [
              {'period': 1, 'subject': '수학'},
            ],
            [
              {'period': 1, 'subject': '물리'},
            ],
            [
              {'period': 1, 'subject': '체육'},
            ],
          ],
          'periods': [
            {'period': 1, 'subject': '음악'},
          ],
        }),
      });

      final manager = BodockModuleManager()
        ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu (weekday 4)
      addTearDown(manager.dispose);

      await manager.loadLocalState();

      final tt = manager.cachedTodayTimetable;
      expect(tt, isNotNull);
      expect(tt!['weekday'], 4);
      expect(tt['isWeekend'], isFalse);
      final periods = tt['periods'] as List;
      expect(periods, hasLength(1));
      expect((periods.first as Map)['subject'], '물리');
    },
  );

  test(
    'T-1: cachedTodayTimetable turns null when app stays open across week boundary',
    () async {
      var currentNow = DateTime(2026, 12, 18, 14, 0); // Fri of 12/14~12/18
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
          'grade': 1,
          'classNo': 1,
          'weekday': 5,
          'isWeekend': false,
          'weekFromYmd': '20261214',
          'weekToYmd': '20261218',
          'origin': 'neis',
          'periods': [
            {'period': 1, 'subject': '지난주음악'},
          ],
        }),
      });

      final manager = BodockModuleManager()..nowOverride = () => currentNow;
      addTearDown(manager.dispose);
      await manager.loadLocalState();

      expect(manager.cachedTodayTimetable, isNotNull);

      // Clock crosses into next week (Thu 2026-12-24).
      currentNow = DateTime(2026, 12, 24, 8, 30);
      expect(manager.cachedTodayTimetable, isNull);
    },
  );

  test(
    'T-1: refreshSchoolWidgets sends forceRefresh=true to sys-neis/getTimetable',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager()
        ..nowOverride = () => DateTime(2026, 12, 24, 8, 30);
      addTearDown(manager.dispose);
      await manager.loadLocalState();

      Map<String, dynamic>? capturedParams;
      manager.syscalls.registerService('sys-neis', (method, params) async {
        if (method == 'getTimetable') {
          capturedParams = Map<String, dynamic>.from(params);
          return <String, dynamic>{'ok': true, 'periods': const []};
        }
        return <String, dynamic>{'ok': true};
      });

      await manager.refreshSchoolWidgets();
      expect(capturedParams, isNotNull);
      expect(capturedParams!['forceRefresh'], isTrue);
    },
  );
}
