// BDK-R57A-01 / BDK-R57A-02 / BDK-R57A-03 / BDK-R57A-04 regression canon —
// Track 62, Bodock Round 57a (R56 baseline on main@448f0289 + R54 + R55 + R56).
//
//   BDK-R57A-01  sys-auth `getSession` cast the persisted session `expiresAt` raw
//                (`sys-auth/session_v1` KV + mirror): a numeric-string or corrupt
//                expiresAt threw a TypeError out of every auth check.
//   BDK-R57A-02  BodockIntegratedModuleView cast meal-call history / latestCall
//                `grade` / `classNo` raw in the cancel-latest, cancel-item,
//                select-class and fallback-cancel paths: numeric-string values
//                threw TypeError when the user tapped a button (or inside the
//                fallback loop).
//   BDK-R57A-03  sys-rtdb `listOnlineClassrooms` cast each classroom's
//                `registeredAt` raw: one corrupt school classroom entry aborted
//                the whole online classroom listing.
//   BDK-R57A-04  `_executeGetMeal` cast the persisted meal cache `updatedAt` raw
//                and `_isValidMealCacheEntry` never checked its type: a corrupt
//                or numeric-string updatedAt broke the TTL check.
//
// CRLF safety: source reads are newline-normalized; no raw byte hashes are pinned.
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 14}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

http.Response _jsonResponse(Object payload) => http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      200,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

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

Map<String, dynamic> _validMealCacheEntry({
  required Object? updatedAt,
  String requestedYmd = '20261221',
}) =>
    <String, dynamic>{
      'ok': true,
      'origin': 'neis',
      'officeCode': 'B10',
      'schoolCode': '7010057',
      'ymd': requestedYmd,
      'requestedYmd': requestedYmd,
      'mealCode': '2',
      'resultCode': 'INFO-000',
      'dishes': <String>['현미밥', '된장찌개'],
      'calories': '720.0 Kcal',
      'updatedAt': updatedAt,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String readLf(String rel) => File('${repoRoot.path}/$rel')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final rawNumCastRe = RegExp(r'as\s+(?:num|int|double|bool)\??');

  group('BDK-R57A-01 sys-auth getSession expiresAt defensive parse', () {
    test(
      'getSession reads numeric-string expiresAt from primary and mirror session KV',
      () async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final futureMs = nowMs + 3600000;
        final pastMs = nowMs - 3600000;
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_kv_sys-auth_session_v1': jsonEncode(<String, dynamic>{
            'accessToken': 'tok_r57a_primary',
            'provider': 'google',
            'expiresAt': '$futureMs',
          }),
        });
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        // 1) numeric-string future expiry -> authenticated, not expired.
        final live =
            await manager.syscalls.ipcCall('sys-auth', 'getSession', {}) as Map;
        expect(live['authenticated'], isTrue);
        expect(live['expired'], isFalse);
        expect(
          (live['session'] as Map)['accessToken'],
          'tok_r57a_primary',
          reason: 'a numeric-string expiresAt must not abort getSession',
        );

        // 2) numeric-string past expiry -> expired.
        await manager.syscalls.kvSet('sys-auth', 'session_v1', <String, dynamic>{
          'accessToken': 'tok_r57a_expired',
          'expiresAt': '$pastMs',
        });
        final expired =
            await manager.syscalls.ipcCall('sys-auth', 'getSession', {}) as Map;
        expect(expired['authenticated'], isFalse);
        expect(expired['expired'], isTrue);
        expect(expired['session'], isNull);

        // 3) corrupt expiresAt values -> 0 fallback (no expiry), never throw.
        for (final corrupt in <dynamic>[
          'not-a-number',
          <String, dynamic>{'bad': 1},
          true,
        ]) {
          await manager.syscalls.kvSet('sys-auth', 'session_v1', <String, dynamic>{
            'accessToken': 'tok_r57a_corrupt',
            'expiresAt': corrupt,
          });
          final res =
              await manager.syscalls.ipcCall('sys-auth', 'getSession', {}) as Map;
          expect(res['authenticated'], isTrue, reason: 'expiresAt: $corrupt');
          expect(res['expired'], isFalse, reason: 'expiresAt: $corrupt');
        }

        // 4) primary missing -> mirror KV with numeric-string expiresAt.
        await manager.syscalls.kvRemove('sys-auth', 'session_v1');
        await manager.syscalls.kvSet(
          'sys-auth',
          'sys_auth_session_v1',
          <String, dynamic>{
            'accessToken': 'tok_r57a_mirror',
            'expiresAt': '$futureMs',
          },
        );
        final mirror =
            await manager.syscalls.ipcCall('sys-auth', 'getSession', {}) as Map;
        expect(mirror['authenticated'], isTrue);
        expect(mirror['expired'], isFalse);
        expect((mirror['session'] as Map)['accessToken'], 'tok_r57a_mirror');
      },
    );
  });

  group('BDK-R57A-03 listOnlineClassrooms registeredAt defensive parse', () {
    test(
      'listOnlineClassrooms keeps valid classrooms and survives corrupt or non-map entries',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final payload = <String, dynamic>{
          'class-1-1': <String, dynamic>{
            'registeredAt': nowMs - 60000,
            'status': 'online',
            'label': '정상 정수',
          },
          'class-1-2': <String, dynamic>{
            'registeredAt': '${nowMs - 120000}',
            'status': 'online',
            'label': 'numeric-string',
          },
          'class-1-3': <String, dynamic>{
            'registeredAt': 'bad-timestamp',
            'status': 'online',
            'label': '손상',
          },
          'class-1-4': <String, dynamic>{
            'status': 'online',
            'label': 'registeredAt 없음',
          },
          'class-1-5': 'not-a-map',
        };
        manager.syscalls.httpClientOverride =
            MockClient((request) async => _jsonResponse(payload));

        final res = await manager.syscalls.ipcCall(
          'sys-rtdb',
          'listOnlineClassrooms',
          <String, dynamic>{'schoolCode': 'S1'},
        ) as Map;
        expect(res['schoolCode'], 'S1');
        final online = (res['online'] as List).cast<Map>();
        final ids = online.map((e) => e['classId']).toList();
        expect(
          ids,
          containsAll(<String>['class-1-1', 'class-1-2']),
          reason: 'int and numeric-string registeredAt entries stay listed',
        );
        expect(ids, isNot(contains('class-1-3')));
        expect(ids, isNot(contains('class-1-4')));
        expect(ids, isNot(contains('class-1-5')));
      },
    );
  });

  group('BDK-R57A-04 meal cache updatedAt defensive parse', () {
    test(
      'cached meal with numeric-string updatedAt is served from cache with zero HTTP',
      () async {
        final now = DateTime.utc(2026, 12, 21, 1, 0); // 2026-12-21 10:00 KST
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.configureMealForTest(now: () => now);

        await manager.syscalls.kvSet(
          'sys-neis',
          'neis_meal_B10_7010057_20261221',
          _validMealCacheEntry(
            updatedAt: '${now.millisecondsSinceEpoch - 60000}',
          ),
        );

        var httpCalls = 0;
        final client = MockClient((request) async {
          httpCalls++;
          return http.Response('unexpected', 500);
        });

        await http.runWithClient(() async {
          final res = await manager.syscalls.ipcCall(
            'sys-neis',
            'getMeal',
            <String, dynamic>{
              'ymd': '20261221',
              'mealCode': '2',
              'atptCode': 'B10',
              'sdSchulCode': '7010057',
            },
          ) as Map;
          expect(res['fromCache'], isTrue);
          expect(res['dishes'], contains('현미밥'));
          expect(httpCalls, 0);
        }, () => client);
      },
    );

    test(
      'cached meal with a corrupt updatedAt is evicted and refetched from NEIS',
      () async {
        final now = DateTime.utc(2026, 12, 21, 1, 0); // 2026-12-21 10:00 KST
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.configureMealForTest(now: () => now);

        await manager.syscalls.kvSet(
          'sys-neis',
          'neis_meal_B10_7010057_20261221',
          _validMealCacheEntry(updatedAt: 'not-a-number'),
        );

        var dailyCalls = 0;
        final client = MockClient((request) async {
          if (request.url.path.contains('mealServiceDietInfo')) {
            dailyCalls++;
            return http.Response(
              _neisMealJson(<Map<String, dynamic>>[
                <String, dynamic>{
                  'MLSV_YMD': '20261221',
                  'MMEAL_SC_CODE': '2',
                  'MMEAL_SC_NM': '중식',
                  'DDISH_NM': '복구된 현미밥<br/>된장국',
                  'CAL_INFO': '730 Kcal',
                  'NTR_INFO': '탄수화물(g) : 100',
                },
              ]),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          return http.Response('Not Found', 404);
        });

        await http.runWithClient(() async {
          final res = await manager.syscalls.ipcCall(
            'sys-neis',
            'getMeal',
            <String, dynamic>{
              'ymd': '20261221',
              'mealCode': '2',
              'atptCode': 'B10',
              'sdSchulCode': '7010057',
            },
          ) as Map;
          expect(dailyCalls, 1);
          expect(res['origin'], 'neis');
          expect(res['fromCache'], isNot(true));
          expect(res['dishes'], contains('복구된 현미밥'));
          final stored = await manager.syscalls.kvGet(
            'sys-neis',
            'neis_meal_B10_7010057_20261221',
          ) as Map;
          expect(stored['updatedAt'], isA<int>());
        }, () => client);
      },
    );
  });

  group('BDK-R57A-02 meal call history grade/classNo defensive parse', () {
    const mealCallManifest = BodockModuleManifest(
      id: 'meal-call',
      name: 'MealCallDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );

    testWidgets(
      'meal call view tolerates numeric-string and null grade/classNo on build and button taps',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_kv_sys-school_meal_call_history': jsonEncode(<dynamic>[
            <String, dynamic>{
              'grade': '2',
              'classNo': '3',
              'sender': '교사',
              'time': '12:00',
              'message': '급식 왔습니다',
            },
            <String, dynamic>{
              'grade': '1',
              'classNo': '2',
              'sender': '교사',
              'time': '11:50',
              'message': '둘째 호출',
            },
            <String, dynamic>{
              'grade': '2',
              'classNo': null,
              'sender': '교사',
              'time': '11:40',
              'message': 'classNo 없음',
            },
          ]),
        });
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final rtdbCalls = <Map<String, dynamic>>[];
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          rtdbCalls.add(
            <String, dynamic>{
              'method': method,
              'params': Map<String, dynamic>.from(params),
            },
          );
          return <String, dynamic>{'ok': true, 'status': 200};
        });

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
        await _pumpBounded(tester, ticks: 16);

        expect(tester.takeException(), isNull);
        expect(find.textContaining('2학년 3반 급식 호출'), findsWidgets);
        expect(find.textContaining('1학년 2반 급식 호출'), findsWidgets);
        expect(find.textContaining('2학년 null반 급식 호출'), findsWidgets);

        // 1) cancel latest (latestCall numeric-string grade/classNo).
        final cancelLatest =
            find.byKey(const Key('bodock_mealcall_cancel_latest_button'));
        await tester.ensureVisible(cancelLatest);
        await tester.pump();
        await tester.tap(cancelLatest);
        await _pumpBounded(tester, ticks: 8);
        expect(tester.takeException(), isNull);
        expect(rtdbCalls.last['method'], 'cancelMealCall');
        expect(rtdbCalls.last['params']['grade'], 2);
        expect(rtdbCalls.last['params']['classNo'], 3);
        expect(find.textContaining('호출 취소됨: 2학년 3반'), findsWidgets);

        // 2) cancel a history item (numeric-string grade/classNo).
        final cancelItem1 =
            find.byKey(const Key('bodock_mealcall_cancel_item_1'));
        await tester.ensureVisible(cancelItem1);
        await tester.pump();
        await tester.tap(cancelItem1);
        await _pumpBounded(tester, ticks: 8);
        expect(tester.takeException(), isNull);
        expect(rtdbCalls.last['method'], 'cancelMealCall');
        expect(rtdbCalls.last['params']['grade'], 1);
        expect(rtdbCalls.last['params']['classNo'], 2);
        expect(find.textContaining('1학년 2반 급식 호출 (취소됨)'), findsOneWidget);

        // 3) cancel an item whose classNo is null -> ignored, no exception.
        final callsBeforeNullItem = rtdbCalls.length;
        final cancelItem2 =
            find.byKey(const Key('bodock_mealcall_cancel_item_2'));
        await tester.ensureVisible(cancelItem2);
        await tester.pump();
        await tester.tap(cancelItem2);
        await _pumpBounded(tester, ticks: 8);
        expect(tester.takeException(), isNull);
        expect(rtdbCalls.length, callsBeforeNullItem);

        // 4) select-from-history button applies the numeric-string grade/classNo.
        final selectButtons = find.text('선택');
        await tester.ensureVisible(selectButtons.first);
        await tester.pump();
        await tester.tap(selectButtons.first);
        await _pumpBounded(tester, ticks: 6);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('2학년 3반 급식 호출 보내기'), findsOneWidget);
      },
    );
  });

  group('BDK-R57A source contracts', () {
    test(
      'all four R57a anchors use defensive int parsers and keep no raw numeric casts',
      () {
        final managerSrc = readLf(
          'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
        );
        final viewSrc = readLf(
          'packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart',
        );

        // 1) getSession
        final getSessionStart = managerSrc.indexOf("case 'getSession':");
        final getSessionEnd =
            managerSrc.indexOf("case 'setSession':", getSessionStart);
        expect(getSessionStart, greaterThan(0));
        expect(getSessionEnd, greaterThan(getSessionStart));
        final getSessionRegion =
            managerSrc.substring(getSessionStart, getSessionEnd);
        expect(
          getSessionRegion,
          contains("_parseNullableIntValue(sessionMap?['expiresAt'])"),
        );
        expect(
          RegExp(r"\['expiresAt'\]\s+as\s+").hasMatch(getSessionRegion),
          isFalse,
          reason: 'getSession expiresAt cast must be gone',
        );
        expect(rawNumCastRe.hasMatch(getSessionRegion), isFalse);

        // 3) listOnlineClassrooms
        final listStart = managerSrc.indexOf("case 'listOnlineClassrooms':");
        final listEnd = managerSrc.indexOf("case 'sendMealCall':", listStart);
        expect(listStart, greaterThan(0));
        expect(listEnd, greaterThan(listStart));
        final listRegion = managerSrc.substring(listStart, listEnd);
        expect(listRegion, contains('if (v is! Map) continue;'));
        expect(
          listRegion,
          contains("_parseNullableIntValue(v['registeredAt'])"),
        );
        expect(
          RegExp(r"\['registeredAt'\]\s+as\s+").hasMatch(listRegion),
          isFalse,
          reason: 'registeredAt cast must be gone',
        );
        expect(rawNumCastRe.hasMatch(listRegion), isFalse);

        // 4) _isValidMealCacheEntry + _executeGetMeal
        final validatorStart =
            managerSrc.indexOf('static bool _isValidMealCacheEntry(');
        final validatorEnd = managerSrc.indexOf(
          'static bool _isValidMonthMealsCacheEntry(',
          validatorStart,
        );
        expect(validatorStart, greaterThan(0));
        expect(validatorEnd, greaterThan(validatorStart));
        final validatorRegion =
            managerSrc.substring(validatorStart, validatorEnd);
        expect(
          validatorRegion,
          contains("_parseNullableIntValue(map['updatedAt'])"),
        );
        expect(rawNumCastRe.hasMatch(validatorRegion), isFalse);

        final executeStart =
            managerSrc.indexOf('Future<Map<String, dynamic>> _executeGetMeal(');
        final executeEnd = managerSrc.indexOf(
          'static List<Map<String, String>> _parseNeisNutritionItems(',
          executeStart,
        );
        expect(executeStart, greaterThan(0));
        expect(executeEnd, greaterThan(executeStart));
        final executeRegion = managerSrc.substring(executeStart, executeEnd);
        expect(
          executeRegion,
          contains("_parseNullableIntValue(cachedMap['updatedAt'])"),
        );
        expect(
          RegExp(r"\['updatedAt'\]\s+as\s+").hasMatch(executeRegion),
          isFalse,
          reason: 'meal cache updatedAt cast must be gone',
        );
        expect(rawNumCastRe.hasMatch(executeRegion), isFalse);

        // 2) integrated view grade / classNo
        expect(viewSrc, contains('int? _bodockMealCallAsInt(dynamic raw)'));
        expect(
          RegExp(r"\['grade'\]\s+as\s+").hasMatch(viewSrc),
          isFalse,
          reason: 'grade raw cast must be gone',
        );
        expect(
          RegExp(r"\['classNo'\]\s+as\s+").hasMatch(viewSrc),
          isFalse,
          reason: 'classNo raw cast must be gone',
        );
        expect(
          '_bodockMealCallAsInt('.allMatches(viewSrc).length,
          greaterThanOrEqualTo(9),
          reason: '1 helper definition + 8 call sites (4 places x grade/classNo)',
        );
      },
    );
  });
}
