// BDK-R56-01 / BDK-R56-02 / BDK-R56-03 regression canon — Track 58, Bodock Round 56
// (R55 baseline on main@448f0289, R54 + R55 hardening applied).
//
//   BDK-R56-01 [X35]  BodockModuleManager._reconcileTimetableCacheForDate cast the persisted
//                     timetable cache `weekday` (`bodock_cache_today_timetable_v1`) with a raw
//                     as-num cast. A numeric-string or non-numeric weekday made the whole
//                     loadLocalState() / loadLocalStateForSubWindow() flow throw a TypeError (those
//                     call sites sit outside try/catch) and made the cachedTodayTimetable getter
//                     throw. The in-memory timetable fallback also cast cached grade/classNo raw.
//   BDK-R56-02 [X36]  BodockIntegratedModuleView._loadMealCallHistory cast the persisted
//                     `meal_call_range_settings` KV fields (minGrade/maxGrade/maxClass) with raw
//                     as-num casts, so a numeric-string range threw and aborted loading the saved
//                     range, message and history (all fell back to defaults).
//   BDK-R56-03 [X37]  Remote RTDB class-session meta (createdAt/updatedAt) in _fetchPublicSession
//                     and the module registry `schemaVersion` in BodockRegistry.fromJson were cast
//                     raw: numeric-string metadata threw the whole public session fetch / registry
//                     parse (same file already used _parseInt for other meta fields).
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

List<List<Map<String, dynamic>>> _fiveDaysMatrix() =>
    <List<Map<String, dynamic>>>[
      <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '음악'},
      ],
      <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '국어'},
      ],
      <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '수학'},
      ],
      <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '물리'},
      ],
      <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '체육'},
      ],
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String readLf(String rel) => File('${repoRoot.path}/$rel')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  final rawNumCastRe = RegExp(r'as\s+(?:num|int|double|bool)\??');

  group('BDK-R56-01 [X35] Timetable cache weekday defensive parse', () {
    test(
      'loadLocalState restores a same-week timetable cache whose weekday is a numeric string',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'grade': 1,
            'classNo': 1,
            'weekday': '1',
            'isWeekend': true,
            'weekFromYmd': '20261221',
            'weekToYmd': '20261225',
            'origin': 'comcigan',
            'days': _fiveDaysMatrix(),
            'periods': <dynamic>[
              <String, dynamic>{'period': 1, 'subject': '음악'},
            ],
          }),
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'ymd': '20261224',
            'dishes': <dynamic>['현미밥', '된장찌개'],
          }),
        });

        final manager = BodockModuleManager()
          ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu
        addTearDown(manager.dispose);

        await manager.loadLocalState();

        final tt = manager.cachedTodayTimetable;
        expect(
          tt,
          isNotNull,
          reason: 'a numeric-string weekday must not abort loadLocalState',
        );
        expect(tt!['weekday'], 4);
        expect(tt['isWeekend'], isFalse);
        final periods = tt['periods'] as List;
        expect((periods.first as Map)['subject'], '물리');
        expect(
          manager.cachedTodayMeal,
          isNotNull,
          reason: 'loadLocalState must continue past the timetable cache',
        );
        expect(manager.cachedTodayMeal!['dishes'], contains('현미밥'));
      },
    );

    test(
      'loadLocalStateForSubWindow and cachedTodayTimetable getter tolerate a corrupt weekday object',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'grade': 1,
            'classNo': 1,
            'weekday': <String, dynamic>{'oops': 1},
            'isWeekend': false,
            'weekFromYmd': '20261221',
            'weekToYmd': '20261225',
            'origin': 'comcigan',
            'days': _fiveDaysMatrix(),
            'periods': <dynamic>[
              <String, dynamic>{'period': 1, 'subject': '음악'},
            ],
          }),
        });

        final manager = BodockModuleManager()
          ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu
        addTearDown(manager.dispose);

        await manager.loadLocalStateForSubWindow(roleOverride: 'class');

        final tt = manager.cachedTodayTimetable;
        expect(tt, isNotNull);
        expect(tt!['weekday'], 4);
        expect(tt['isWeekend'], isFalse);
        expect(((tt['periods'] as List).first as Map)['subject'], '물리');
      },
    );

    test(
      'cachedTodayTimetable getter reconciles same-week rollover when weekday is a numeric string',
      () async {
        var now = DateTime(2026, 12, 21, 8, 0); // Mon
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'grade': 1,
            'classNo': 1,
            'weekday': '1',
            'isWeekend': false,
            'weekFromYmd': '20261221',
            'weekToYmd': '20261225',
            'origin': 'comcigan',
            'days': _fiveDaysMatrix(),
            'periods': <dynamic>[
              <String, dynamic>{'period': 1, 'subject': '음악'},
            ],
          }),
        });

        final manager = BodockModuleManager()..nowOverride = () => now;
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        var tt = manager.cachedTodayTimetable;
        expect(tt, isNotNull);
        expect(((tt!['periods'] as List).first as Map)['subject'], '음악');

        now = DateTime(2026, 12, 24, 8, 10); // Thu, same week
        tt = manager.cachedTodayTimetable;
        expect(tt, isNotNull);
        expect(tt!['weekday'], 4);
        expect(tt['isWeekend'], isFalse);
        expect(((tt['periods'] as List).first as Map)['subject'], '물리');
      },
    );

    test(
      'invalid weekday without a days matrix returns the cached timetable instead of throwing',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'grade': 1,
            'classNo': 1,
            'weekday': 'unknown',
            'isWeekend': false,
            'weekFromYmd': '20261221',
            'weekToYmd': '20261225',
            'origin': 'neis',
            'periods': <dynamic>[
              <String, dynamic>{'period': 1, 'subject': '국어'},
            ],
          }),
        });

        final manager = BodockModuleManager()
          ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu
        addTearDown(manager.dispose);

        await manager.loadLocalState();

        final tt = manager.cachedTodayTimetable;
        expect(tt, isNotNull);
        final periods = tt!['periods'] as List;
        expect(periods, hasLength(1));
        expect((periods.first as Map)['subject'], '국어');
      },
    );

    test(
      'timetable memory fallback reads numeric-string grade/classNo from the cached map',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager()
          ..nowOverride = () => DateTime(2026, 12, 24, 8, 10); // Thu
        addTearDown(manager.dispose);
        manager.configureComciganForTest(
          httpClient: MockClient(
            (req) async => http.Response('offline', 503),
          ),
          timeout: const Duration(seconds: 1),
          cachedTodayTimetable: <String, dynamic>{
            'grade': '1',
            'classNo': '1',
            'weekday': 4,
            'isWeekend': false,
            'weekFromYmd': '20261221',
            'weekToYmd': '20261225',
            'origin': 'neis',
            'schoolName': '',
            'periods': <dynamic>[
              <String, dynamic>{'period': 1, 'subject': '물리'},
            ],
          },
        );

        final res = await manager.fetchTimetable(
          grade: 1,
          classNo: 1,
          forceRefresh: true,
        );
        expect(res['ok'], isTrue);
        expect(res['fallback'], isTrue);
        expect(res['source'], 'comcigan-cache-fallback');
        expect(((res['periods'] as List).first as Map)['subject'], '물리');
      },
    );

    test('timetable cache parser uses defensive int helper and no raw numeric casts', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      );
      expect(src, contains('int? _parseNullableIntValue(dynamic value)'));
      final start = src.indexOf(
        'Map<String, dynamic>? _reconcileTimetableCacheForDate(',
      );
      final end = src.indexOf(
        'Map<String, dynamic>? get cachedTodayTimetable',
        start,
      );
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final region = src.substring(start, end);
      expect(
        rawNumCastRe.hasMatch(region),
        isFalse,
        reason: 'reconcile must not cast cached timetable fields raw',
      );
      expect(
        RegExp(r"cached\['weekday'\]\s+as\s+").hasMatch(src),
        isFalse,
        reason: 'cached weekday cast must be gone',
      );
      expect(
        RegExp(r"reconciledMem\['grade'\]\s+as\s+").hasMatch(src),
        isFalse,
        reason: 'cached grade cast must be gone',
      );
      expect(
        RegExp(r"reconciledMem\['classNo'\]\s+as\s+").hasMatch(src),
        isFalse,
        reason: 'cached classNo cast must be gone',
      );
    });
  });

  group('BDK-R56-02 [X36] meal_call_range_settings KV defensive parse', () {
    const mealCallManifest = BodockModuleManifest(
      id: 'meal-call',
      name: 'MealCallDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );

    testWidgets(
      'numeric-string meal call range restores the saved range and keeps loading history',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_kv_sys-school_meal_call_range_settings':
              jsonEncode(<String, dynamic>{
            'minGrade': '2',
            'maxGrade': '4',
            'maxClass': '10',
          }),
          'bodock_kv_sys-school_meal_call_history': jsonEncode(<dynamic>[
            <String, dynamic>{
              'grade': 2,
              'classNo': 3,
              'sender': '교사',
              'time': '12:00',
              'message': '급식 왔습니다',
            },
          ]),
        });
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
        await _pumpBounded(tester, ticks: 16);

        expect(find.byKey(const Key('bodock_mealcall_grade_2')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_grade_4')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_grade_1')), findsNothing);
        expect(find.byKey(const Key('bodock_mealcall_grade_5')), findsNothing);
        expect(find.byKey(const Key('bodock_mealcall_class_10')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_class_11')), findsNothing);
        expect(
          find.text('최근 급식 호출 내역 (1)'),
          findsOneWidget,
          reason: 'the history load must not be aborted by the range parse',
        );
      },
    );

    testWidgets(
      'corrupt meal call range fields fall back per field without aborting the load',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_kv_sys-school_meal_call_range_settings':
              jsonEncode(<String, dynamic>{
            'minGrade': '2',
            'maxGrade': <String, dynamic>{'bad': 1},
            'maxClass': 9,
          }),
        });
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
        await _pumpBounded(tester, ticks: 16);

        expect(find.byKey(const Key('bodock_mealcall_grade_2')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_grade_1')), findsNothing);
        expect(find.byKey(const Key('bodock_mealcall_grade_6')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_class_9')), findsOneWidget);
        expect(find.byKey(const Key('bodock_mealcall_class_10')), findsNothing);
      },
    );

    test('meal call range parser uses defensive int helper and no raw numeric casts', () {
      final src = readLf(
        'packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart',
      );
      expect(src, contains('int? _bodockMealRangeAsInt(dynamic raw)'));
      final start = src.indexOf('Future<void> _loadMealCallHistory()');
      final end = src.indexOf('Future<void> _saveMealCallRangeSettings(', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final region = src.substring(start, end);
      expect(
        rawNumCastRe.hasMatch(region),
        isFalse,
        reason: 'meal call range KV fields must not be cast raw',
      );
    });
  });

  group('BDK-R56-03 [X37] remote RTDB meta + registry defensive parse', () {
    test('public class-session fetch parses numeric-string meta timestamps', () async {
      final nowMs = DateTime(2026, 12, 26, 12, 0).millisecondsSinceEpoch;
      final createdMs = nowMs - 3600000;
      final updatedMs = nowMs - 60000;
      final expiresMs = nowMs + 3600000;
      final client = MockClient((req) async {
        final uri = req.url.toString();
        if (uri.contains('class_session_codes/')) {
          return _jsonResponse(<String, dynamic>{
            'status': 'active',
            'expiresAt': expiresMs,
            'schoolCode': 'S1',
            'classKey': '3-1',
          });
        }
        if (uri.contains('/meta')) {
          return _jsonResponse(<String, dynamic>{
            'status': 'active',
            'expiresAt': expiresMs,
            'createdAt': '$createdMs',
            'updatedAt': '$updatedMs',
            'schoolCode': 'S1',
            'classKey': '3-1',
            'sessionId': 'sess-1',
            'joinCode': '123456',
            'title': '수학 3단원 퀴즈',
          });
        }
        return http.Response('null', 200);
      });
      final svc = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      addTearDown(svc.dispose);

      final snap = await svc.fetchSessionByCode('123456');
      expect(snap, isNotNull);
      expect(snap!.title, '수학 3단원 퀴즈');
      expect(snap.sessionId, 'sess-1');
      expect(snap.createdAt, createdMs);
      expect(snap.updatedAt, updatedMs);
    });

    test('registry fetch survives a numeric-string schemaVersion and keeps its modules',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final payload = <String, dynamic>{
        'schemaVersion': '3',
        'modules': <dynamic>[
          <String, dynamic>{
            'id': 'clock',
            'name': '시계',
            'version': '1.0.0',
            'layer': 'firstmod',
            'entry': 'logic.js',
          },
        ],
      };
      final client =
          MockClient((req) async => _jsonResponse(payload));
      final manager = BodockModuleManager(
        registryUrl: 'https://example.test/registry.json',
      )..configureModuleHttpClientForTest(client);
      addTearDown(manager.dispose);

      final registry = await manager.fetchRegistry(force: true);
      expect(registry.schemaVersion, 3);
      expect(registry.modules.map((m) => m.id), contains('clock'));
    });

    test('BodockRegistry.fromJson defensively reads schemaVersion', () {
      final registry = BodockRegistry.fromJson(<String, dynamic>{
        'schemaVersion': '3',
        'modules': <dynamic>[
          <String, dynamic>{
            'id': 'memo',
            'name': '메모',
            'version': '1.0.0',
            'layer': 'firstmod',
            'entry': 'logic.js',
          },
        ],
      });
      expect(registry.schemaVersion, 3);
      expect(registry.modules.single.id, 'memo');
      expect(
        BodockRegistry.fromJson(<String, dynamic>{
          'schemaVersion': <String, dynamic>{'v': 3},
        }).schemaVersion,
        2,
      );
    });

    test('session meta and registry schemaVersion parsers use defensive int reads', () {
      final sessionSrc = readLf(
        'packages/bodock_kernel/lib/src/services/bodock_class_session_service.dart',
      );
      final start = sessionSrc.indexOf(
        'Future<BodockClassSessionSnapshot?> _fetchPublicSession(',
      );
      final end = sessionSrc.indexOf(
        'Future<BodockClassSessionSnapshot?> fetchSession(',
        start,
      );
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final sessionRegion = sessionSrc.substring(start, end);
      expect(
        RegExp(r"\['createdAt'\]\s+as\s+").hasMatch(sessionRegion),
        isFalse,
        reason: '_fetchPublicSession createdAt cast must be gone',
      );
      expect(
        RegExp(r"\['updatedAt'\]\s+as\s+").hasMatch(sessionRegion),
        isFalse,
        reason: '_fetchPublicSession updatedAt cast must be gone',
      );
      expect(sessionRegion, contains('_parseInt(meta['));

      final moduleSrc = readLf(
        'packages/bodock_kernel/lib/src/models/bodock_module.dart',
      );
      expect(moduleSrc, contains('int? _bodockRegistryAsInt(dynamic raw)'));
      expect(
        RegExp(r"schemaVersion.*\s+as\s+num").hasMatch(moduleSrc),
        isFalse,
        reason: 'registry schemaVersion cast must be gone',
      );
    });
  });
}
