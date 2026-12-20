import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _neisMealJson(List<Map<String, dynamic>> rows) {
  return jsonEncode(<String, dynamic>{
    'mealServiceDietInfo': <dynamic>[
      <String, dynamic>{
        'head': <dynamic>[
          <String, dynamic>{'list_total_count': rows.length},
          <String, dynamic>{
            'RESULT': <String, dynamic>{'CODE': 'INFO-000', 'MESSAGE': '정상'},
          },
        ],
      },
      <String, dynamic>{'row': rows},
    ],
  });
}

Map<String, dynamic> _row({
  required String ymd,
  String mealCode = '2',
  String mealName = '중식',
  String dishes = '현미밥<br/>미역국 (5.6)<br/>불고기 (5.6.10)',
  String calories = '720.0 Kcal',
  String ntrInfo = '탄수화물(g) : 102.0<br/>단백질(g) : 34.5<br/>지방(g) : 18.2',
}) {
  return <String, dynamic>{
    'MLSV_YMD': ymd,
    'MMEAL_SC_CODE': mealCode,
    'MMEAL_SC_NM': mealName,
    'DDISH_NM': dishes,
    'CAL_INFO': calories,
    'NTR_INFO': ntrInfo,
  };
}

Map<String, Object> _profilePrefs() => <String, Object>{
      'bodock_oobe_profile_v1': jsonEncode(<String, dynamic>{
        'role': 'class',
        'schoolId': 'test',
        'schoolName': '테스트고등학교',
        'atptCode': 'B10',
        'sdSchulCode': '7010057',
        'grade': 2,
        'classNo': 1,
        'oobeCompleted': true,
      }),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Track F-2: neis.sys.BDM v2.0.0 stub fallback hardening', () {
    test(
      'BodockSyscalls falls back to L0 for getMeal stubs, errors, empty payloads, and thrown exceptions',
      () async {
        final tmp = await Directory.systemTemp.createTemp('bodock_neis_f2_meal_');
        addTearDown(() async {
          if (await tmp.exists()) await tmp.delete(recursive: true);
        });
        final abStore = BodockAbSlotStore(tmp);
        await abStore.init();
        final bridge = BodockRootBridge();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
        final syscalls = BodockSyscalls();
        syscalls.attachEvcRuntime(runtime);

        var l0Calls = 0;
        syscalls.registerService('sys-neis', (method, params) async {
          l0Calls++;
          return <String, dynamic>{
            'origin': 'neis',
            'dishes': const <String>['L0 현미밥'],
            'calories': '700 Kcal',
            'nutritionItems': const <Map<String, String>>[
              {'label': '탄수화물(g)', 'value': '100.0'},
            ],
          };
        });

        final stubPayloads = <String>[
          jsonEncode(<String, dynamic>{
            'ok': true,
            'service': 'sys-neis',
            'method': 'getMeal',
          }),
          '{}',
          '',
          '   ',
          'neis.sys.BDM v2.0.0 stub',
          '[]',
          jsonEncode(<String, dynamic>{'ok': false, 'dishes': ['x']}),
          jsonEncode(<String, dynamic>{'ok': 'false', 'dishes': ['x']}),
          jsonEncode(<String, dynamic>{'ok': 0, 'dishes': ['x']}),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'stub': true,
            'origin': 'neis',
            'dishes': ['스텁 밥'],
          }),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'stub',
            'dishes': ['스텁 밥'],
          }),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'fallback',
            'dishes': ['폴백 밥'],
          }),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'neis',
            'resultCode': 'ERROR-500',
            'dishes': <String>[],
          }),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'neis',
            'dishes': <String>[],
          }),
          jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'neis',
            'dishes': ['밥'],
            'nutritionItems': 'not-a-list',
          }),
        ];

        for (var i = 0; i < stubPayloads.length; i++) {
          final payload = stubPayloads[i];
          bridge.registerIpc('neis.getMeal', (_) => payload);
          final res = await syscalls.ipcCall('sys-neis', 'getMeal', const {});
          expect(res, isA<Map<String, dynamic>>(), reason: 'case #$i');
          expect(
            (res as Map)['dishes'],
            equals(const ['L0 현미밥']),
            reason: 'case #$i',
          );
        }
        expect(l0Calls, stubPayloads.length);

        // Thrown exception in bridge handler also falls back cleanly.
        bridge.registerIpc(
          'neis.getMeal',
          (_) => throw StateError('v2.0.0 bridge crash'),
        );
        final afterThrow = await syscalls.ipcCall('sys-neis', 'getMeal', const {});
        expect((afterThrow as Map)['dishes'], equals(const ['L0 현미밥']));
        expect(l0Calls, stubPayloads.length + 1);

        // Valid NEIS payload from .sys.BDM is accepted without L0 fallback.
        bridge.registerIpc(
          'neis.getMeal',
          (_) => jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'dishes': const <String>['BDM 정상 밥'],
            'calories': '680 Kcal',
            'nutritionItems': const <Map<String, String>>[
              {'label': '단백질(g)', 'value': '30.0'},
            ],
          }),
        );
        final valid = await syscalls.ipcCall('sys-neis', 'getMeal', const {});
        expect((valid as Map)['dishes'], equals(const ['BDM 정상 밥']));
        expect(l0Calls, stubPayloads.length + 1);
      },
    );

    test(
      'BodockSyscalls falls back for getMonthMeals stub/mock/malformed payloads and accepts INFO-200',
      () async {
        final tmp = await Directory.systemTemp.createTemp('bodock_neis_f2_month_');
        addTearDown(() async {
          if (await tmp.exists()) await tmp.delete(recursive: true);
        });
        final abStore = BodockAbSlotStore(tmp);
        await abStore.init();
        final bridge = BodockRootBridge();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
        final syscalls = BodockSyscalls();
        syscalls.attachEvcRuntime(runtime);

        var l0Calls = 0;
        syscalls.registerService('sys-neis', (method, params) async {
          l0Calls++;
          return <String, dynamic>{
            'origin': 'neis',
            'meals': <String, dynamic>{
              '20261221': <String, dynamic>{
                'ymd': '20261221',
                'dishes': ['L0 월간밥'],
              },
            },
          };
        });

        final badMonthPayloads = <String>[
          jsonEncode(<String, dynamic>{
            'origin': 'stub',
            'meals': const <String, dynamic>{},
            'days': const <dynamic>[],
          }),
          jsonEncode(<String, dynamic>{
            'origin': 'mock',
            'meals': const <String, dynamic>{},
            'days': const <dynamic>[],
          }),
          jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'meals': const <String, dynamic>{},
            'days': const <dynamic>[],
          }), // missing INFO-200
          jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'meals': <String, dynamic>{'20261221': 'malformed'},
            'days': const <String>['malformed'],
          }),
        ];

        for (final p in badMonthPayloads) {
          bridge.registerIpc('neis.getMonthMeals', (_) => p);
          final res = await syscalls.ipcCall('sys-neis', 'getMonthMeals', const {
            'year': 2026,
            'month': 12,
          });
          expect(((res as Map)['meals'] as Map).containsKey('20261221'), isTrue);
        }
        expect(l0Calls, badMonthPayloads.length);

        // Legitimate empty month (origin: neis + resultCode: INFO-200) does NOT fall back.
        bridge.registerIpc(
          'neis.getMonthMeals',
          (_) => jsonEncode(<String, dynamic>{
            'ok': true,
            'origin': 'neis',
            'resultCode': 'INFO-200',
            'meals': const <String, dynamic>{},
            'days': const <dynamic>[],
          }),
        );
        final emptyOk = await syscalls.ipcCall('sys-neis', 'getMonthMeals', const {
          'year': 2027,
          'month': 1,
        });
        expect((emptyOk as Map)['resultCode'], 'INFO-200');
        expect(l0Calls, badMonthPayloads.length);
      },
    );
  });

  group('Track F-2: Nutrition cache TTL, boundaries, poisoning & concurrency', () {
    test(
      'TTL hit within window, refresh after expiry, forceRefresh, and mealCode/date/school isolation',
      () async {
        SharedPreferences.setMockInitialValues(_profilePrefs());

        var now = DateTime.utc(2026, 12, 21, 1, 0); // 2026-12-21 10:00 KST
        var httpCalls = 0;
        var caloriesVersion = 1;

        final client = MockClient((request) async {
          if (request.url.path.contains('mealServiceDietInfo')) {
            httpCalls++;
            final school = request.url.queryParameters['SD_SCHUL_CODE'] ?? '';
            return http.Response(
              _neisMealJson(<Map<String, dynamic>>[
                _row(
                  ymd: '20261221',
                  mealCode: '2',
                  mealName: '중식',
                  dishes: '$school 중식 v$caloriesVersion',
                  calories: '${700 + caloriesVersion}.0 Kcal',
                  ntrInfo:
                      '탄수화물(g)：${100 + caloriesVersion}.0<br/>단백질(g) : 32.0',
                ),
                _row(
                  ymd: '20261221',
                  mealCode: '3',
                  mealName: '석식',
                  dishes: '$school 석식 v$caloriesVersion',
                  calories: '${620 + caloriesVersion}.0 Kcal',
                  ntrInfo: '탄수화물(g) : 88.0<br/>단백질(g) : 28.0',
                ),
                _row(
                  ymd: '20261222',
                  mealCode: '2',
                  mealName: '중식',
                  dishes: '$school 다음날 중식',
                  calories: '750.0 Kcal',
                ),
              ]),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('Not Found', 404);
        });

        await http.runWithClient(() async {
          final manager = BodockModuleManager();
          addTearDown(manager.dispose);
          manager.configureMealForTest(
            now: () => now,
            cacheTtl: const Duration(hours: 2),
          );
          await manager.loadLocalState();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          // Clear any background preload from loadLocalState() so we test fresh fetch.
          await manager.syscalls.kvRemove('sys-neis', 'neis_meal_B10_7010057_20261221');
          httpCalls = 0;

          // 1. Initial lunch fetch populates cache & parses full-width colon nutrition.
          final first = await manager.fetchMeal(ymd: '20261221', mealCode: '2');
          expect(first['origin'], 'neis');
          expect(first['fromCache'], isNot(true));
          expect(first['calories'], '701.0 Kcal');
          expect(
            (first['nutritionItems'] as List).first,
            equals({'label': '탄수화물(g)', 'value': '101.0'}),
          );
          expect(httpCalls, 1);

          // 2. Re-query within TTL (1h later) returns cached value with 0 HTTP calls.
          now = now.add(const Duration(hours: 1));
          caloriesVersion = 2;
          final hit = await manager.fetchMeal(ymd: '20261221', mealCode: '2');
          expect(hit['fromCache'], isTrue);
          expect(hit['calories'], '701.0 Kcal');
          expect(httpCalls, 1);

          // 3. Different meal type (석식) uses its own cache key and fetches fresh data.
          final dinner = await manager.fetchMeal(ymd: '20261221', mealCode: '3');
          expect(dinner['mealCode'], '3');
          expect(dinner['calories'], '622.0 Kcal');
          expect(httpCalls, 2);

          // 4. forceRefresh within TTL bypasses cache and updates nutrition.
          caloriesVersion = 3;
          final forced = await manager.fetchMeal(
            ymd: '20261221',
            mealCode: '2',
            forceRefresh: true,
          );
          expect(forced['fromCache'], isNot(true));
          expect(forced['calories'], '703.0 Kcal');
          expect(httpCalls, 3);

          // 5. After TTL expiry (+3h), cache refreshes automatically.
          now = now.add(const Duration(hours: 3));
          caloriesVersion = 4;
          final refreshed = await manager.fetchMeal(ymd: '20261221', mealCode: '2');
          expect(refreshed['fromCache'], isNot(true));
          expect(refreshed['calories'], '704.0 Kcal');
          expect(httpCalls, 4);

          // 6. Different date (20261222) fetches independently.
          final nextDay = await manager.fetchMeal(ymd: '20261222', mealCode: '2');
          expect(nextDay['dishes'], equals(const ['7010057 다음날 중식']));
          expect(httpCalls, 5);

          // 7. Different school code via params uses separate cache key.
          final otherSchool = await manager.syscalls.ipcCall('sys-neis', 'getMeal', {
            'ymd': '20261221',
            'mealCode': '2',
            'officeCode': 'B10',
            'schoolCode': '9999999',
          });
          expect(
            (otherSchool as Map)['dishes'],
            equals(const ['9999999 중식 v4']),
          );
          expect(httpCalls, 6);
        }, () => client);
      },
    );

    test(
      'KST midnight rollover, month boundary, year-end (12/31 -> 1/1), and vacation INFO-200 -> next school day',
      () async {
        SharedPreferences.setMockInitialValues(_profilePrefs());

        var now = DateTime.utc(2026, 12, 31, 14, 59, 50); // 2026-12-31 23:59:50 KST
        var vacationMode = false;

        final client = MockClient((request) async {
          if (request.url.path.contains('mealServiceDietInfo')) {
            if (vacationMode) {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'RESULT': {'CODE': 'INFO-200', 'MESSAGE': '해당하는 데이터가 없습니다.'},
                }),
                200,
                headers: const {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              _neisMealJson(<Map<String, dynamic>>[
                _row(ymd: '20261231', dishes: '연말 떡국', calories: '710 Kcal'),
                _row(ymd: '20270101', dishes: '새해 떡만둣국', calories: '730 Kcal'),
                _row(ymd: '20270104', dishes: '개학 비빔밥', calories: '760 Kcal'),
              ]),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('Not Found', 404);
        });

        await http.runWithClient(() async {
          final manager = BodockModuleManager();
          addTearDown(manager.dispose);
          manager.configureMealForTest(
            now: () => now,
            cacheTtl: const Duration(hours: 6),
          );
          await manager.loadLocalState();

          // 2026-12-31 23:59:50 KST -> fetches 20261231
          final dec31 = await manager.fetchMeal(offsetDays: 0);
          expect(dec31['requestedYmd'], '20261231');
          expect(dec31['dishes'], equals(const ['연말 떡국']));

          // Roll over KST midnight into 2027-01-01 00:00:05 KST
          now = DateTime.utc(2026, 12, 31, 15, 0, 5);
          final jan1 = await manager.fetchMeal(offsetDays: 0);
          expect(jan1['requestedYmd'], '20270101');
          expect(jan1['dishes'], equals(const ['새해 떡만둣국']));

          // Vacation INFO-200 on 2027-01-02 -> clean empty meal (no fake fallback)
          vacationMode = true;
          now = DateTime.utc(2027, 1, 2, 1, 0); // 10:00 KST Saturday
          final vac = await manager.fetchMeal(offsetDays: 0);
          expect(vac['origin'], 'neis');
          expect(vac['resultCode'], 'INFO-200');
          expect(vac['dishes'], isEmpty);
          expect(vac['nutritionItems'], isEmpty);

          // Next school day 2027-01-04 -> refreshes real meal cleanly
          vacationMode = false;
          now = DateTime.utc(2027, 1, 4, 1, 0);
          final nextSchoolDay = await manager.fetchMeal(offsetDays: 0);
          expect(nextSchoolDay['requestedYmd'], '20270104');
          expect(nextSchoolDay['dishes'], equals(const ['개학 비빔밥']));
        }, () => client);
      },
    );

    test(
      'Poisoned KV cache is ignored/evicted, concurrent calls coalesce, and retry-after-failure caches cleanly',
      () async {
        SharedPreferences.setMockInitialValues(_profilePrefs());

        var now = DateTime.utc(2026, 12, 21, 1, 0);
        var failNext = true;
        var dailyCalls = 0;
        var monthCalls = 0;
        var gate = Completer<void>();

        final client = MockClient((request) async {
          if (request.url.path.contains('mealServiceDietInfo')) {
            final isMonth = request.url.queryParameters['pSize'] == '100';
            if (isMonth) {
              monthCalls++;
            } else {
              dailyCalls++;
            }
            if (!gate.isCompleted) {
              await gate.future;
            }
            if (failNext) {
              return http.Response(
                jsonEncode(<String, dynamic>{
                  'RESULT': {'CODE': 'ERROR-500', 'MESSAGE': '서버 오류'},
                }),
                200,
                headers: const {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              _neisMealJson(<Map<String, dynamic>>[
                _row(ymd: '20261221', dishes: '복구된 정상 급식', calories: '745 Kcal'),
              ]),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('Not Found', 404);
        });

        await http.runWithClient(() async {
          final manager = BodockModuleManager();
          addTearDown(manager.dispose);
          manager.configureMealForTest(now: () => now);
          await manager.loadLocalState();
          gate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          dailyCalls = 0;
          monthCalls = 0;

          // Seed poisoned entries in KV for both daily and monthly.
          await manager.syscalls.kvSet('sys-neis', 'neis_meal_B10_7010057_20261221', {
            'origin': 'fallback',
            'ok': false,
            'dishes': const ['오염된 스텁'],
            'updatedAt': now.millisecondsSinceEpoch,
          });
          await manager.syscalls.kvSet('sys-neis', 'neis_month_meals_B10_7010057_202612', {
            'origin': 'stub',
            'ym': '202612',
            'meals': <String, dynamic>{
              '20261221': <String, dynamic>{'dishes': ['오염']},
            },
          });

          // Concurrent double-tap during failure coalesces to 1 HTTP call,
          // does NOT cache error, and evicts poisoned cache.
          gate = Completer<void>();
          final f1 = manager.fetchMeal(ymd: '20261221');
          final f2 = manager.fetchMeal(ymd: '20261221');
          final m1 = manager.fetchMonthMeals(year: 2026, month: 12);
          final m2 = manager.fetchMonthMeals(year: 2026, month: 12);
          gate.complete();

          final dailyResults = await Future.wait([f1, f2]);
          final monthResults = await Future.wait([m1, m2]);

          expect(dailyCalls, 1);
          expect(monthCalls, 1);
          expect(dailyResults[0]['dishes'], isNot(equals(const ['오염된 스텁'])));
          expect(monthResults[0]['ok'], isFalse);

          // Poisoned KV entries were evicted.
          expect(
            await manager.syscalls.kvGet('sys-neis', 'neis_meal_B10_7010057_20261221'),
            isNull,
          );
          expect(
            await manager.syscalls.kvGet('sys-neis', 'neis_month_meals_B10_7010057_202612'),
            isNull,
          );

          // Retry succeeds -> stores valid entries in KV cache cleanly.
          failNext = false;
          final retryDaily = await manager.fetchMeal(ymd: '20261221');
          final retryMonth = await manager.fetchMonthMeals(year: 2026, month: 12);
          expect(retryDaily['origin'], 'neis');
          expect(retryDaily['dishes'], equals(const ['복구된 정상 급식']));
          expect(retryMonth['origin'], 'neis');
          expect(
            await manager.syscalls.kvGet('sys-neis', 'neis_meal_B10_7010057_20261221'),
            isNotNull,
          );
          expect(
            await manager.syscalls.kvGet('sys-neis', 'neis_month_meals_B10_7010057_202612'),
            isNotNull,
          );
        }, () => client);
      },
    );
  });

  group('Track F-2: EatDock UI partial failure & PR #120 dinner-empty regression', () {
    testWidgets(
      'Switching from lunch to empty dinner clears nutrition/allergens/timestamp and partial monthly failure keeps daily card intact',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final todayMeal = <String, dynamic>{
          'ymd': '20261221',
          'requestedYmd': '20261221',
          'isExactDate': true,
          'dateLabel': '12/21 (월) 급식',
          'schoolName': '테스트고등학교',
          'dishes': const <String>['현미밥', '미역국 (5.6)', '불고기 (5.6.10)'],
          'calories': '720.0 Kcal',
          'ntrInfo': '탄수화물(g) : 102.0<br/>단백질(g) : 34.5',
          'nutrition': '탄수화물(g) 102.0 · 단백질(g) 34.5',
          'origin': 'neis',
          'updatedAt': DateTime(2026, 12, 21, 8, 40).millisecondsSinceEpoch,
        };

        SharedPreferences.setMockInitialValues(<String, Object>{
          ..._profilePrefs(),
          'bodock_cache_today_meal_v1': jsonEncode(todayMeal),
        });

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.loadLocalState());

        var monthAttempt = 0;
        manager.syscalls.registerService('sys-neis', (method, params) async {
          if (method == 'getMonthMeals') {
            monthAttempt++;
            if (monthAttempt == 1) {
              return <String, dynamic>{
                'ok': false,
                'origin': 'offline',
                'error': 'SocketException: Failed host lookup',
                'meals': const <String, dynamic>{},
                'days': const <dynamic>[],
              };
            }
            return <String, dynamic>{
              'ok': true,
              'origin': 'neis',
              'year': 2026,
              'month': 12,
              'ym': '202612',
              'meals': <String, dynamic>{
                '20261221': <String, dynamic>{
                  'ymd': '20261221',
                  'mealType': '중식',
                  'dishes': const <String>['현미밥', '미역국 (5.6)'],
                  'calories': '720.0 Kcal',
                },
                '20261299': <String, dynamic>{
                  'ymd': '20261299',
                  'mealType': '중식',
                  'dishes': const <String>['잘못된 날짜'],
                },
              },
            };
          }
          if (method == 'getMeal') {
            throw StateError('daily offset network failure');
          }
          return const <String, dynamic>{};
        });

        final manifest = BodockModuleManifest.fromJson(const <String, dynamic>{
          'id': 'mod-eatdock',
          'name': 'EatDock',
          'tier': 'app',
          'entry': 'native',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: manifest,
                manager: manager,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-21T09:00:00',
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Lunch tab shows nutrition toggle, origin badge, and updatedAt timestamp.
        expect(find.text('현미밥'), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_nutrition_toggle')), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_updated_at')), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_origin_badge')), findsOneWidget);

        // Expand nutrition on lunch.
        await tester.tap(find.byKey(const Key('bodock_meal_nutrition_toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byKey(const Key('bodock_meal_nutrition_section')), findsOneWidget);

        // 2. Switch to 석식 (empty) -> nutrition, allergens, origin, timestamp must NOT linger.
        await tester.tap(find.text('석식'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('등록된 석식 식단이 없습니다.'), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_nutrition_toggle')), findsNothing);
        expect(find.byKey(const Key('bodock_meal_nutrition_section')), findsNothing);
        expect(find.byKey(const Key('bodock_meal_updated_at')), findsNothing);
        expect(find.byKey(const Key('bodock_meal_origin_badge')), findsNothing);
        expect(find.text('720.0 Kcal'), findsNothing);

        // Switch back to 중식 -> lunch data cleanly restored.
        await tester.tap(find.text('중식'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('현미밥'), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_updated_at')), findsOneWidget);

        // 3. Partial failure: open monthly calendar (fails first with raw SocketException),
        // verify friendly Korean message (no raw SocketException leaked), retry succeeds,
        // and underlying daily meal remains intact.
        await tester.tap(find.byKey(const Key('bodock_meal_month_calendar_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('bodock_month_calendar_error')), findsOneWidget);
        expect(find.textContaining('SocketException'), findsNothing);
        expect(find.text('월간 급식 정보를 불러오지 못했습니다.'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_month_calendar_retry_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('bodock_month_calendar_error')), findsNothing);
        expect(find.byKey(const Key('bodock_month_calendar_day_21')), findsOneWidget);

        // Close dialog -> daily card still intact.
        await tester.tap(find.byIcon(Icons.close_rounded).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('현미밥'), findsOneWidget);

        // Verify bodockParseMonthMealDays discards out-of-range day 99.
        final parsed = bodockParseMonthMealDays(
          const <String, dynamic>{
            'meals': <String, dynamic>{
              '20261299': <String, dynamic>{
                'ymd': '20261299',
                'dishes': <String>['잘못된 날짜'],
              },
            },
          },
          year: 2026,
          month: 12,
        );
        expect(parsed, isEmpty);
      },
    );
  });
}
