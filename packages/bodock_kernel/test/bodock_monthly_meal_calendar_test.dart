import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mealManifest = BodockModuleManifest(
    id: 'mod-meal',
    name: 'EatDock',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  final todayMeal = <String, dynamic>{
    'ymd': '20261223',
    'requestedYmd': '20261223',
    'isExactDate': true,
    'schoolName': '양동중학교',
    'dateLabel': '12월 23일 (수) 급식',
    'calories': '790.0 Kcal',
    'origin': 'neis',
    'dishes': ['현미밥', '미역국 (5.6)'],
  };

  Map<String, dynamic> buildMonthPayload(int year, int month) {
    if (year == 2026 && month == 12) {
      final meals = <String, dynamic>{
        '20261223': <String, dynamic>{
          'ymd': '20261223',
          'mealType': '중식',
          'mealCode': '2',
          'dishes': [
            '현미밥',
            '미역국 (5.6)',
            '돈육김치볶음 (5.6.9.10)',
            '계란말이 (1)',
            '배추김치 (9)',
            '제철과일',
          ],
          'calories': '790.0 Kcal',
        },
        '20261224': <String, dynamic>{
          'ymd': '20261224',
          'mealType': '중식',
          'mealCode': '2',
          'dishes': ['잡곡밥', '김치찌개 (9.10)'],
          'calories': '805.0 Kcal',
        },
      };
      return <String, dynamic>{
        'year': 2026,
        'month': 12,
        'ym': '202612',
        'schoolName': '양동중학교',
        'meals': meals,
        'days': meals.values.toList(),
        'origin': 'neis',
      };
    }
    if (year == 2026 && month == 11) {
      final meals = <String, dynamic>{
        '20261102': <String, dynamic>{
          'ymd': '20261102',
          'mealType': '중식',
          'mealCode': '2',
          'dishes': ['시금치된장국 (5.6)', '흑미밥'],
          'calories': '700.0 Kcal',
        },
      };
      return <String, dynamic>{
        'year': 2026,
        'month': 11,
        'ym': '202611',
        'schoolName': '양동중학교',
        'meals': meals,
        'days': meals.values.toList(),
        'origin': 'neis',
      };
    }
    return <String, dynamic>{
      'year': year,
      'month': month,
      'schoolName': '양동중학교',
      'meals': const <String, dynamic>{},
      'days': const <Map<String, dynamic>>[],
      'origin': 'offline',
    };
  }

  test(
      'bodockParseMonthMealDays merges meals map and days list, filters other months and raw JSON dishes',
      () {
    final parsed = bodockParseMonthMealDays(
      <String, dynamic>{
        'meals': <String, dynamic>{
          '20261223': <String, dynamic>{
            'ymd': '20261223',
            'mealType': '중식',
            'dishes': ['현미밥', '미역국 (5.6)', '{"raw":"bad"}'],
            'calories': '790.0 Kcal',
          },
          '20261130': <String, dynamic>{
            'ymd': '20261130',
            'dishes': ['지난달 메뉴'],
            'calories': '600.0 Kcal',
          },
        },
        'days': <Map<String, dynamic>>[
          <String, dynamic>{
            'ymd': '20261224',
            'mealType': '중식',
            'dishes': ['잡곡밥', '김치찌개 (9.10)'],
            'calories': '805.0 Kcal',
          },
        ],
      },
      year: 2026,
      month: 12,
    );

    expect(parsed.keys.toSet(), <int>{23, 24});
    expect(parsed.containsKey(30), isFalse);
    final dec23 = parsed[23]!;
    expect(dec23.mealType, '중식');
    expect(dec23.calories, '790.0 Kcal');
    expect(dec23.dishes.map((d) => d.name).toList(), <String>['현미밥', '미역국']);
    expect(dec23.containsAllergy(6), isTrue);
    expect(dec23.containsAllergy(1), isFalse);

    final dec24 = parsed[24]!;
    expect(dec24.dishes.map((d) => d.name).toList(), <String>['잡곡밥', '김치찌개']);
    expect(dec24.containsAllergy(9), isTrue);
    expect(dec24.containsAllergy(6), isFalse);
  });

  testWidgets(
      'EatDock opens monthly meal calendar, shows month grid, allergen highlight, day detail sheet, and month navigation',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues(<String, Object>{
      'bodock_oobe_profile_v1': jsonEncode(<String, dynamic>{
        'role': 'class',
        'schoolId': 'ydms',
        'schoolName': '양동중학교',
        'atptCode': 'B10',
        'sdSchulCode': '2000000',
        'grade': 2,
        'classNo': 1,
        'oobeCompleted': true,
      }),
      'bodock_cache_today_meal_v1': jsonEncode(todayMeal),
    });

    final monthCalls = <String>[];
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);
    await tester.runAsync(() => manager.loadLocalState());

    manager.syscalls.registerService('sys-neis', (method, params) async {
      if (method == 'getMeal') {
        return todayMeal;
      }
      if (method == 'getMonthMeals') {
        final year = (params['year'] as num?)?.toInt() ?? 2026;
        final month = (params['month'] as num?)?.toInt() ?? 12;
        monthCalls.add('$year-$month');
        return buildMonthPayload(year, month);
      }
      return <String, dynamic>{'ok': true};
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockModuleView(
            manager: manager,
            module: mealManifest,
            initialParams: const {'nowIso': '2026-12-23T09:00:00'},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const Key('bodock_meal_month_calendar_button')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('bodock_meal_month_calendar_button')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final dialog = find.byKey(const Key('bodock_month_calendar_dialog'));
    expect(dialog, findsOneWidget);
    expect(monthCalls, <String>['2026-12']);
    expect(
      find.descendant(of: dialog, matching: find.text('양동중학교 월간 급식 달력')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('2026년 12월')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.byKey(const Key('bodock_month_calendar_grid')),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('bodock_month_calendar_day_31')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('bodock_month_calendar_day_32')),
      findsNothing,
    );
    expect(find.byKey(const Key('bodock_month_calendar_empty')), findsNothing);

    final day23 = find.byKey(const Key('bodock_month_calendar_day_23'));
    final day24 = find.byKey(const Key('bodock_month_calendar_day_24'));
    expect(
      find.descendant(of: day23, matching: find.text('오늘')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: day23, matching: find.text('현미밥')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: day24, matching: find.text('805.0 kcal')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: day24, matching: find.text('잡곡밥')),
      findsOneWidget,
    );
    // Weekday without a registered meal shows the empty label.
    expect(
      find.descendant(
        of: find.byKey(const Key('bodock_month_calendar_day_22')),
        matching: find.text('급식 없음'),
      ),
      findsOneWidget,
    );

    // Highlight statutory allergen #6 (밀) and verify only matching days flag.
    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_allergy_6')),
    );
    await tester.pump();
    expect(
      find.descendant(
        of: day23,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: day24,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsNothing,
    );

    // Open the day detail bottom sheet for Dec 23.
    await tester.tap(day23);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final detail = find.byKey(const Key('bodock_month_calendar_day_detail'));
    expect(detail, findsOneWidget);
    expect(
      find.descendant(of: detail, matching: find.text('12월 23일 급식 상세')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('790.0 Kcal')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('현미밥')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('미역국')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('제철과일')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_day_detail_close')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(detail, findsNothing);

    // Navigate to the previous month (Nov 2026) and back with "이번 달".
    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_prev_month')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(monthCalls, <String>['2026-12', '2026-11']);
    expect(
      find.descendant(of: dialog, matching: find.text('2026년 11월')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('bodock_month_calendar_day_2')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('bodock_month_calendar_day_2')),
        matching: find.text('흑미밥'),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_today_button')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(of: dialog, matching: find.text('2026년 12월')),
      findsOneWidget,
    );
    // December is served from the in-memory month cache.
    expect(monthCalls, <String>['2026-12', '2026-11']);
    expect(
      find.descendant(of: day23, matching: find.text('현미밥')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('bodock_month_calendar_close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(dialog, findsNothing);
  });

  testWidgets(
      'Monthly meal calendar handles error + retry, compact 390px layout, day detail sheet, and offline empty month',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var attempts = 0;
    final calls = <String>[];
    final openedAt = DateTime(2026, 12, 23, 9);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const Key('open_month_calendar'),
                onPressed: () {
                  unawaited(
                    BodockMonthlyMealCalendarDialog.show(
                      context,
                      schoolName: '양동중학교',
                      initialDate: openedAt,
                      today: openedAt,
                      onFetchMonth: (year, month) async {
                        attempts++;
                        calls.add('$year-$month');
                        if (attempts == 1) {
                          throw Exception('NEIS offline');
                        }
                        if (year == 2026 && month == 12) {
                          return buildMonthPayload(year, month);
                        }
                        return <String, dynamic>{
                          'year': year,
                          'month': month,
                          'schoolName': '양동중학교',
                          'meals': const <String, dynamic>{},
                          'days': const <Map<String, dynamic>>[],
                          'origin': 'offline',
                        };
                      },
                    ),
                  );
                },
                child: const Text('월간 달력 열기'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_month_calendar')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final dialog = find.byKey(const Key('bodock_month_calendar_dialog'));
    expect(dialog, findsOneWidget);
    expect(attempts, 1);
    expect(
      find.byKey(const Key('bodock_month_calendar_error')),
      findsOneWidget,
    );
    expect(find.text('월간 급식 정보를 불러오지 못했습니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_retry_button')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(attempts, 2);
    expect(
      find.byKey(const Key('bodock_month_calendar_error')),
      findsNothing,
    );
    expect(find.byKey(const Key('bodock_month_calendar_empty')), findsNothing);
    expect(
      find.descendant(of: dialog, matching: find.text('2026년 12월')),
      findsOneWidget,
    );

    // Compact 390px cell shows the day number and a meal dot (no dish preview).
    final day23 = find.byKey(const Key('bodock_month_calendar_day_23'));
    expect(day23, findsOneWidget);
    expect(
      find.descendant(of: day23, matching: find.text('23')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: day23, matching: find.text('현미밥')),
      findsNothing,
    );

    // Tapping the compact cell still opens the day detail sheet.
    await tester.tap(day23);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final detail = find.byKey(const Key('bodock_month_calendar_day_detail'));
    expect(detail, findsOneWidget);
    expect(
      find.descendant(of: detail, matching: find.text('12월 23일 급식 상세')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('현미밥')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_day_detail_close')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(detail, findsNothing);

    // Next month (Jan 2027) returns an offline empty payload -> empty notice.
    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_next_month')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(calls, <String>['2026-12', '2026-12', '2027-1']);
    expect(
      find.descendant(of: dialog, matching: find.text('2027년 1월')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('bodock_month_calendar_empty')),
      findsOneWidget,
    );
    expect(find.text('1월에 등록된 급식 식단이 없습니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
