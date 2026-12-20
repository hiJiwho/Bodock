import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
                          'origin': 'neis',
                          'resultCode': 'INFO-200',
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

  testWidgets(
      'Monthly meal calendar distinguishes offline/error payload from true empty month and retries cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var decAttempts = 0;
    final openedAt = DateTime(2026, 12, 21, 12, 52);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockMonthlyMealCalendarDialog(
            schoolName: '양동중학교',
            initialDate: openedAt,
            today: openedAt,
            onFetchMonth: (year, month) async {
              if (year == 2026 && month == 12) {
                decAttempts++;
                if (decAttempts == 1) {
                  return <String, dynamic>{
                    'ok': false,
                    'year': year,
                    'month': month,
                    'schoolName': '양동중학교',
                    'meals': const <String, dynamic>{},
                    'days': const <Map<String, dynamic>>[],
                    'origin': 'offline',
                    'error': 'NEIS 서버 응답 오류 (HTTP 500)',
                  };
                }
                return <String, dynamic>{
                  'year': year,
                  'month': month,
                  'schoolName': '양동중학교',
                  'origin': 'neis',
                  'meals': <String, dynamic>{
                    '20261221': <String, dynamic>{
                      'ymd': '20261221',
                      'mealType': '중식',
                      'mealCode': '2',
                      'dishes': const <String>['현미밥', '된장국'],
                      'calories': '767.4 Kcal',
                    },
                  },
                  'days': const <Map<String, dynamic>>[],
                };
              }
              return <String, dynamic>{
                'year': year,
                'month': month,
                'schoolName': '양동중학교',
                'origin': 'neis',
                'resultCode': 'INFO-200',
                'meals': const <String, dynamic>{},
                'days': const <Map<String, dynamic>>[],
              };
            },
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Must show error + retry, NEVER "등록된 급식 식단이 없습니다."
    expect(find.byKey(const Key('bodock_month_calendar_error')), findsOneWidget);
    expect(find.text('NEIS 서버 응답 오류 (HTTP 500)'), findsOneWidget);
    expect(find.byKey(const Key('bodock_month_calendar_empty')), findsNothing);
    expect(find.textContaining('등록된 급식 식단이 없습니다.'), findsNothing);

    // Retry must NOT have been poisoned by _monthCache and should load 12/21 meal.
    await tester.tap(
      find.byKey(const Key('bodock_month_calendar_retry_button')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(decAttempts, 2);
    expect(find.byKey(const Key('bodock_month_calendar_error')), findsNothing);
    expect(find.byKey(const Key('bodock_month_calendar_day_21')), findsOneWidget);
    expect(find.text('현미밥'), findsOneWidget);
  });

  group('BodockModuleManager.fetchMonthMeals real NEIS HTTP & IPC fallback', () {
    test('parses NEIS monthly response, prefers lunch, handles INFO-200 vs ERROR-500, and caches safely', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_oobe_profile_v1': jsonEncode(<String, dynamic>{
          'schoolName': '양동중학교',
          'atptCode': 'B10',
          'sdSchulCode': '7010057',
        }),
      });

      final seenUris = <Uri>[];
      var mode = 'ok';
      final client = MockClient((req) async {
        seenUris.add(req.url);
        if (mode == 'ok') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'mealServiceDietInfo': [
                {
                  'head': [
                    {'list_total_count': 2},
                    {
                      'RESULT': {'CODE': 'INFO-000', 'MESSAGE': '정상 처리되었습니다.'},
                    },
                  ],
                },
                {
                  'row': [
                    {
                      'MLSV_YMD': '20261221',
                      'MMEAL_SC_CODE': '1',
                      'MMEAL_SC_NM': '조식',
                      'DDISH_NM': '식빵<br/>우유',
                      'CAL_INFO': '400.0 Kcal',
                    },
                    {
                      'MLSV_YMD': '20261221',
                      'MMEAL_SC_CODE': '2',
                      'MMEAL_SC_NM': '중식',
                      'DDISH_NM': '현미밥<br/>김치찌개',
                      'CAL_INFO': '767.4 Kcal',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (mode == 'info200') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'RESULT': {'CODE': 'INFO-200', 'MESSAGE': '해당하는 데이터가 없습니다.'},
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (mode == 'neis_error') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'RESULT': {'CODE': 'ERROR-500', 'MESSAGE': '서버 오류'},
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('Internal Server Error', 500);
      });

      await http.runWithClient(() async {
        final manager = BodockModuleManager();
        await manager.initialize();

        // 1. Valid December 2026 monthly fetch
        final dec = await manager.fetchMonthMeals(year: 2026, month: 12);
        expect(dec['origin'], 'neis');
        expect(dec['ok'], isNot(false));
        final meals = dec['meals'] as Map<String, dynamic>;
        expect(meals.containsKey('20261221'), isTrue);
        expect((meals['20261221'] as Map)['mealCode'], '2');
        expect((meals['20261221'] as Map)['calories'], '767.4 Kcal');
        final monthUri = seenUris.lastWhere(
          (u) => u.queryParameters['pSize'] == '100',
        );
        expect(monthUri.queryParameters['ATPT_OFCDC_SC_CODE'], 'B10');
        expect(monthUri.queryParameters['SD_SCHUL_CODE'], '7010057');
        expect(monthUri.queryParameters['MLSV_FROM_YMD'], '20261201');
        expect(monthUri.queryParameters['MLSV_TO_YMD'], '20261231');

        // 2. Transient HTTP 500 on already-cached Dec falls back to cached data with fromCache: true
        mode = 'http500';
        final decCached = await manager.fetchMonthMeals(year: 2026, month: 12);
        expect(decCached['fromCache'], isTrue);
        expect((decCached['meals'] as Map).containsKey('20261221'), isTrue);

        // 3. True empty month (NEIS INFO-200) -> origin: neis, no error
        mode = 'info200';
        final jan = await manager.fetchMonthMeals(year: 2027, month: 1);
        expect(jan['origin'], 'neis');
        expect(jan['resultCode'], 'INFO-200');
        expect(jan['error'], isNull);
        expect((jan['meals'] as Map), isEmpty);

        // 4. NEIS ERROR-500 on uncached month -> ok: false + error (NOT cached as empty)
        mode = 'neis_error';
        final feb = await manager.fetchMonthMeals(year: 2027, month: 2);
        expect(feb['ok'], isFalse);
        expect(feb['error'].toString(), contains('ERROR-500'));
      }, () => client);
    });

    test('BodockSyscalls falls back to built-in handler when bridge .sys.BDM returns error or stub for getMonthMeals', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_neis_fb_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final abStore = BodockAbSlotStore(tmp);
      await abStore.init();
      final bridge = BodockRootBridge();
      await bridge.init();
      // Simulate an older neis.sys.BDM registering a stub that lacks meals/days
      bridge.registerIpc('neis.getMonthMeals', (_) {
        return jsonEncode(<String, dynamic>{
          'ok': true,
          'service': 'sys-neis',
          'method': 'getMonthMeals',
        });
      });
      final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
      final syscalls = BodockSyscalls();
      syscalls.attachEvcRuntime(runtime);

      var builtInCalled = false;
      syscalls.registerService('sys-neis', (method, params) async {
        if (method == 'getMonthMeals') {
          builtInCalled = true;
          return <String, dynamic>{
            'origin': 'neis',
            'meals': <String, dynamic>{
              '20261221': <String, dynamic>{
                'ymd': '20261221',
                'dishes': const <String>['현미밥'],
              },
            },
            'days': const <Map<String, dynamic>>[],
          };
        }
        return const <String, dynamic>{};
      });

      final res = await syscalls.ipcCall('sys-neis', 'getMonthMeals', {
        'year': 2026,
        'month': 12,
      });
      expect(builtInCalled, isTrue);
      expect(res, isA<Map>());
      expect((res as Map)['origin'], 'neis');
      expect((res['meals'] as Map).containsKey('20261221'), isTrue);
    });
  });
}
