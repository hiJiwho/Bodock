// BDK-R57B-01 ~ BDK-R57B-08 regression canon — Track 66, Bodock Round 57b
// (R57a + clock_test_fix baseline).
//
//   BDK-R57B-01  sys-auth `decodeOtp` cast `minuteOffset` raw.
//   BDK-R57B-02  sys-rtdb `setClassTasks` cast `updatedAt` raw.
//   BDK-R57B-03  sys-neis `getMeal` cast `offsetDays` raw.
//   BDK-R57B-04  sys-neis `getSchedule` cast `year` / `month` raw.
//   BDK-R57B-05  sys-neis `getTimetable` cast `grade` / `classNo` / `offset` /
//                `weekday` / `comciganCode` raw.
//   BDK-R57B-06  `fetchTeacherPersonalTimetable` cast worker timetable item
//                `grade` / `classNum` / `period` raw.
//   BDK-R57B-07  `_DirectComciganClient.parseWeeklyDays` cast Comcigan raw JSON
//                `분리` / homeroom teacher index raw.
//   BDK-R57B-08  `BodockRootBridge` `os.windowOverlay` cast `opacity` /
//                `alwaysOnTop` / `passThrough` raw.
//
// CRLF safety: source reads are newline-normalized; no raw byte hashes are pinned.
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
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

  group('BDK-R57B-01 decodeOtp minuteOffset defensive parse', () {
    test('numeric-string and corrupt minuteOffset do not throw', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final otp = await manager.syscalls.ipcCall(
        'sys-auth',
        'encodeOtp',
        <String, dynamic>{'cloudId': '07', 'totp': '4821'},
      ) as Map;
      final code = otp['code'] as String;
      expect(code.length, 6);

      final decodedString = await manager.syscalls.ipcCall(
        'sys-auth',
        'decodeOtp',
        <String, dynamic>{'code': code, 'minuteOffset': '0'},
      ) as Map;
      expect(decodedString['cloudId'], '07');
      expect(decodedString['totp'], '4821');

      final decodedCorrupt = await manager.syscalls.ipcCall(
        'sys-auth',
        'decodeOtp',
        <String, dynamic>{'code': code, 'minuteOffset': 'not-a-number'},
      ) as Map;
      expect(decodedCorrupt['cloudId'], '07');
      expect(decodedCorrupt['totp'], '4821');
    });
  });

  group('BDK-R57B-02 setClassTasks updatedAt defensive parse', () {
    test('numeric-string updatedAt flows into RTDB payload; corrupt falls back',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final requestedBodies = <Map<String, dynamic>>[];
      manager.syscalls.httpClientOverride = MockClient((request) async {
        if (request.method == 'PUT' && request.body.isNotEmpty) {
          final decoded = jsonDecode(request.body);
          if (decoded is Map) {
            requestedBodies.add(Map<String, dynamic>.from(decoded));
          }
        }
        return http.Response('{}', 200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            });
      });

      const updatedAtMs = 1798000000000;
      final res = await manager.syscalls.ipcCall(
        'sys-rtdb',
        'setClassTasks',
        <String, dynamic>{
          'schoolCode': 'S1',
          'classId': '2-3',
          'items': <dynamic>[],
          'tombstones': <String, dynamic>{},
          'updatedBy': 'teacher',
          'updatedAt': '$updatedAtMs',
        },
      ) as Map;
      expect(res['ok'], isTrue);
      expect(requestedBodies, isNotEmpty);
      expect(requestedBodies.last['updatedAt'], updatedAtMs);

      final corruptRes = await manager.syscalls.ipcCall(
        'sys-rtdb',
        'setClassTasks',
        <String, dynamic>{
          'schoolCode': 'S1',
          'classId': '2-3',
          'items': <dynamic>[],
          'tombstones': <String, dynamic>{},
          'updatedBy': 'teacher',
          'updatedAt': 'not-a-number',
        },
      ) as Map;
      expect(corruptRes['ok'], isTrue);
      expect(requestedBodies.last['updatedAt'], isA<int>());
    });
  });

  group('BDK-R57B-03 getMeal offsetDays defensive parse', () {
    test('numeric-string offsetDays is accepted and served from cache',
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
          updatedAt: now.millisecondsSinceEpoch - 60000,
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
            'offsetDays': '0',
          },
        ) as Map;
        expect(res['fromCache'], isTrue);
        expect(res['dishes'], contains('현미밥'));
        expect(httpCalls, 0);

        final corrupt = await manager.syscalls.ipcCall(
          'sys-neis',
          'getMeal',
          <String, dynamic>{
            'ymd': '20261221',
            'mealCode': '2',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
            'offsetDays': 'bad',
          },
        ) as Map;
        expect(corrupt['fromCache'], isTrue);
        expect(httpCalls, 0);
      }, () => client);
    });
  });

  group('BDK-R57B-04 getSchedule year/month defensive parse', () {
    test('numeric-string year/month select the requested month range',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      Uri? requestedUri;
      final client = MockClient((request) async {
        requestedUri = request.url;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'RESULT': <String, dynamic>{
              'CODE': 'INFO-200',
              'MESSAGE': '데이터 없음',
            },
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      });

      await http.runWithClient(() async {
        final res = await manager.syscalls.ipcCall(
          'sys-neis',
          'getSchedule',
          <String, dynamic>{
            'year': '2026',
            'month': '2',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(res['ok'], isTrue);
        expect(res['fromYmd'], '20260201');
        expect(res['toYmd'], '20260228');
        expect(res['resultCode'], 'INFO-200');
        expect(requestedUri, isNotNull);
        expect(requestedUri!.queryParameters['AA_FROM_YMD'], '20260201');
        expect(requestedUri!.queryParameters['AA_TO_YMD'], '20260228');
      }, () => client);
    });
  });

  group('BDK-R57B-05 getTimetable numeric IPC params defensive parse', () {
    test('numeric-string grade/classNo/offset/weekday/comciganCode are parsed',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      // Invalid grade 13 parsed from a numeric string -> early guard fallback.
      final invalidGrade = await manager.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        <String, dynamic>{
          'grade': '13',
          'classNo': '1',
          'offset': '0',
          'weekday': '1',
          'comciganCode': '0',
        },
      ) as Map;
      expect(invalidGrade['ok'], isFalse);
      expect(invalidGrade['errorCode'], 'INVALID_GRADE_CLASS');
      expect(invalidGrade['grade'], 13);
      expect(invalidGrade['classNo'], 1);

      // Invalid classNo 61 parsed from a numeric string -> early guard fallback.
      final invalidClass = await manager.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        <String, dynamic>{
          'grade': '2',
          'classNo': '61',
          'offset': '0',
          'weekday': '1',
          'comciganCode': '0',
        },
      ) as Map;
      expect(invalidClass['ok'], isFalse);
      expect(invalidClass['errorCode'], 'INVALID_GRADE_CLASS');
      expect(invalidClass['grade'], 2);
      expect(invalidClass['classNo'], 61);

      // Valid range, weekend weekday '6', no school configured -> offline
      // fallback (no network) and weekend flag proves weekday was parsed.
      final fallback = await manager.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        <String, dynamic>{
          'grade': '2',
          'classNo': '1',
          'offset': '1',
          'weekday': '6',
          'comciganCode': '0',
        },
      ) as Map;
      expect(fallback['ok'], isTrue);
      expect(fallback['fallback'], isTrue);
      expect(fallback['grade'], 2);
      expect(fallback['classNo'], 1);
      expect(fallback['weekday'], 1);
      expect(fallback['isWeekend'], isTrue);
      expect(fallback['comciganCode'], 0);
    });
  });

  group('BDK-R57B-06 teacher timetable item grade/period defensive parse', () {
    test('numeric-string item grade/classNum/period from worker are parsed',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/comcigan/by-teacher') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'ok': true,
              'fallback': false,
              'degraded': false,
              'source': 'comcigan-v2-teacher',
              'anonymousMatchKey': '김철',
              'timetable': <String, dynamic>{
                '월': <dynamic>[
                  <String, dynamic>{
                    'period': '1',
                    'grade': '2',
                    'classNum': '3',
                    'subject': '수학',
                    'teacher': '김철수',
                    'classLabel': '2-3',
                  },
                ],
                '화': <dynamic>[],
                '수': <dynamic>[],
                '목': <dynamic>[],
                '금': <dynamic>[],
              },
            }),
            200,
            headers: const <String, String>{
              'content-type': 'application/json; charset=utf-8',
            },
          );
        }
        return http.Response('error', 502);
      });

      await manager.saveOobeProfile(
        role: 'teacher',
        schoolId: 'S001',
        schoolName: '테스트고등학교',
        atptCode: 'B10',
        sdSchulCode: '7010001',
        comciganCode: 12345,
        grade: 2,
        classNo: 3,
      );
      manager.configureComciganForTest(httpClient: mockClient);

      final res = await manager.fetchTeacherPersonalTimetable(
        teacherQuery: '김철수',
        weekday: 1,
      );
      expect(res['ok'], isTrue);
      final periods = (res['periods'] as List).cast<Map>();
      expect(periods, hasLength(1));
      expect(periods.first['period'], 1);
      expect(periods.first['grade'], 2);
      expect(periods.first['classNum'], 3);
      expect(periods.first['subject'], '수학');
      expect(periods.first['teacher'], '김철수');
    });
  });

  group('BDK-R57B-07 Comcigan raw JSON parse defensive parse', () {
    test('source contracts for bunri and homeroom teacher index', () {
      final managerSrc = readLf(
        'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      );
      expect(
        managerSrc,
        contains(
          "BodockModuleManager._parseNullableIntValue(data['분리']) ?? 100",
        ),
      );
      expect(
        managerSrc,
        contains(
          'BodockModuleManager._parseNullableIntValue(gradeHr[classNo - 1]) ?? 0',
        ),
      );
    });
  });

  group('BDK-R57B-08 root bridge os.windowOverlay defensive parse', () {
    test('numeric-string opacity and string bools do not fail the action',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final bridge = BodockRootBridge();
      addTearDown(bridge.dispose);

      final res = jsonDecode(
        await bridge.invokeBridge(
          'os.windowOverlay',
          jsonEncode(<String, dynamic>{
            'enabled': true,
            'opacity': '0.55',
            'alwaysOnTop': 'true',
            'passThrough': 'false',
          }),
          callerTier: BodockTier.system,
          callerModuleId: 'r57b-test',
        ),
      ) as Map<String, dynamic>;
      expect(res['ok'], isTrue);
      expect(res['opacity'], closeTo(0.55, 1e-9));
      expect(res['alwaysOnTop'], isTrue);
      expect(res['passThrough'], isFalse);
      expect(bridge.windowOverlayState['opacity'], closeTo(0.55, 1e-9));
      expect(bridge.windowOverlayState['alwaysOnTop'], isTrue);
      expect(bridge.windowOverlayState['passThrough'], isFalse);

      // Corrupt values fall back to null/default without throwing.
      final corrupt = jsonDecode(
        await bridge.invokeBridge(
          'os.windowOverlay',
          jsonEncode(<String, dynamic>{
            'enabled': false,
            'opacity': 'not-a-number',
            'alwaysOnTop': 'maybe',
            'passThrough': 1,
          }),
          callerTier: BodockTier.system,
          callerModuleId: 'r57b-test',
        ),
      ) as Map<String, dynamic>;
      expect(corrupt['ok'], isTrue);
      expect(corrupt['passThrough'], isTrue);
      expect(corrupt['alwaysOnTop'], isFalse);
    });
  });

  group('BDK-R57B source contracts', () {
    test('all R57b anchors use defensive parsers and keep no raw casts', () {
      final managerSrc = readLf(
        'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      );
      final bridgeSrc = readLf(
        'packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart',
      );

      // BDK-R57B-01
      expect(
        managerSrc,
        contains(
          "final offset = _parseNullableIntValue(params['minuteOffset']) ?? 0;",
        ),
      );
      // BDK-R57B-02
      expect(
        managerSrc,
        contains(
          "final updatedAt = _parseNullableIntValue(params['updatedAt']);",
        ),
      );
      // BDK-R57B-03
      expect(
        managerSrc,
        contains(
          "final offsetDays = _parseNullableIntValue(params['offsetDays']) ?? 0;",
        ),
      );
      // BDK-R57B-04
      expect(
        managerSrc,
        contains(
          "final paramYear = _parseNullableIntValue(params['year']);",
        ),
      );
      expect(
        managerSrc,
        contains(
          "final paramMonth = _parseNullableIntValue(params['month']);",
        ),
      );
      // BDK-R57B-05
      expect(
        managerSrc,
        contains(
          "final grade = _parseNullableIntValue(params['grade']) ?? _grade;",
        ),
      );
      expect(
        managerSrc,
        contains(
          "final classNo = _parseNullableIntValue(params['classNo']) ?? _classNo;",
        ),
      );
      expect(
        managerSrc,
        contains(
          "final offset = _parseNullableIntValue(params['offset']) ?? 0;",
        ),
      );
      expect(
        managerSrc,
        contains(
          "final rawWeekday = _parseNullableIntValue(params['weekday']) ?? kstNow.weekday;",
        ),
      );
      expect(
        managerSrc,
        contains(
          "var code = _parseNullableIntValue(params['comciganCode']) ?? _comciganCode;",
        ),
      );
      // BDK-R57B-06
      expect(
        managerSrc,
        contains("final g = _parseNullableIntValue(item['grade']) ?? 0;"),
      );
      expect(
        managerSrc,
        contains(
          "final c = _parseNullableIntValue(item['classNum'] ?? item['classNo']) ?? 0;",
        ),
      );
      expect(
        managerSrc,
        contains(
          "'period': _parseNullableIntValue(item['period']) ?? 0,",
        ),
      );
      // BDK-R57B-07
      expect(
        managerSrc,
        contains(
          "BodockModuleManager._parseNullableIntValue(data['분리']) ?? 100",
        ),
      );
      expect(
        managerSrc,
        contains(
          'BodockModuleManager._parseNullableIntValue(gradeHr[classNo - 1]) ?? 0',
        ),
      );
      // BDK-R57B-08
      expect(
        bridgeSrc,
        contains("opacity: _parseNullableDoubleValue(params['opacity']),"),
      );
      expect(
        bridgeSrc,
        contains(
          "alwaysOnTop: _parseNullableBoolValue(params['alwaysOnTop']),",
        ),
      );
      expect(
        bridgeSrc,
        contains(
          "passThrough: _parseNullableBoolValue(params['passThrough']),",
        ),
      );

      // No raw numeric/bool casts remain on the R57b anchor expressions.
      expect(
        managerSrc,
        isNot(contains("(params['updatedAt'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['minuteOffset'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['offsetDays'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['year'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['month'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['grade'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['classNo'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['offset'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['weekday'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(params['comciganCode'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(item['grade'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(item['period'] as num?)")),
      );
      expect(
        managerSrc,
        isNot(contains("(data['분리'] as num?")),
      );
      expect(
        managerSrc,
        isNot(contains("(gradeHr[classNo - 1] as num?)")),
      );
      expect(
        bridgeSrc,
        isNot(contains("(params['opacity'] as num?)")),
      );
      expect(
        bridgeSrc,
        isNot(contains("params['alwaysOnTop'] as bool?")),
      );
      expect(
        bridgeSrc,
        isNot(contains("params['passThrough'] as bool?")),
      );
    });
  });
}
