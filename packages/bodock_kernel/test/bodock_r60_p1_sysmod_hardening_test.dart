// TRACK84 / BDK-R60-01 ~ 07 — P1 system module (sys-neis · sys-drive ·
// sys-rtdb · sys-store) runtime edge-case hardening
//
// R59 hardened the four P0 system modules (auth · cloud-core · school ·
// timetable). R60 audits the remaining system-module runtime surface (their
// built-in L0 handlers) for real, reproducible edge cases:
//
//   BDK-R60-01  `sys-neis` calendar inputs were unchecked: an out-of-range
//               `year` (e.g. 275761 / -300000 / 999999999999) reached
//               `DateTime(...)` and threw an uncaught ArgumentError (or wrapped
//               into a garbage date range); `getSchedule` passed any 8-char
//               string ('abcdefgh' / '99999999') to NEIS as AA_FROM_YMD; an
//               absurd `offsetDays` overflowed into a 10-digit year ymd.
//               Now stable `{ok:false,error:'invalid_params'}` or a safe
//               default range.
//   BDK-R60-02  `sys-store.installModule/updateModule/uninstallModule` raw-cast
//               `params['id'] as String?` → an uncaught `_TypeError` for a
//               non-String id (number/bool/map). Now `invalid_params`.
//   BDK-R60-03  `sys-drive.uploadFile/uploadPen/uploadTbp` called
//               `base64Decode()` with no guard → an uncaught FormatException
//               whose text echoes the raw payload. Now `invalid_params`.
//   BDK-R60-04  `sys-rtdb.set/patch/remove` offline catch returned
//               `{ok:true, offlineCached:true, queued:true, error:<exception>}`
//               — `ok:true` with an `error` key (contract §1.3.3/§1.4) and
//               exception text in the payload. Now `reason:'network'`, no
//               `error`, detail only in the sanitized log.
//   BDK-R60-05  `sys-rtdb.getClassTasks` catch returned the raw unsanitized
//               `e.toString()` in `error` (and logged it raw). Now the stable
//               `offline` code + sanitized log.
//   BDK-R60-06  `sys-drive.listFolder/listFiles` local-fallback echoed
//               `Google Drive 조회에 실패했습니다 ($errStr)` — a FormatException
//               carries a snippet of the Drive response body. Now a fixed
//               message + sanitized log only.
//   BDK-R60-07  Concurrent `saveTbpLink` calls shared `tbp_<millisecondsSince
//               Epoch>` ids (12 parallel saves → 2 unique ids), so one
//               delete/update hit several links. Now a monotonic sequence
//               suffix keeps ids unique.
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  // -------------------------------------------------------------------------
  // BDK-R60-01: sys-neis calendar input bounds
  // -------------------------------------------------------------------------
  group('BDK-R60-01 sys-neis 캘린더 입력 경계', () {
    test('getMonthMeals 범위 밖 year 는 throw 없이 ok:false/invalid_params', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var networkCalls = 0;
      final client = MockClient((req) async {
        networkCalls++;
        return http.Response('{}', 200);
      });

      await http.runWithClient(() async {
        for (final badYear in <dynamic>[275761, -300000, 999999999999, '275761']) {
          final res = await manager.syscalls.ipcCall(
            'sys-neis',
            'getMonthMeals',
            <String, dynamic>{'year': badYear, 'month': 1},
          ) as Map;
          expect(res['ok'], isFalse, reason: 'year=$badYear');
          expect(res['error'], 'invalid_params', reason: 'year=$badYear');
          expect(res['meals'], isA<Map>());
          expect(res['days'], isA<List>());
        }
      }, () => client);

      expect(networkCalls, 0,
          reason: 'an invalid year must not reach the NEIS endpoint');
    });

    test('getSchedule 범위 밖 year 는 throw 없이 ok:false/invalid_params', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var networkCalls = 0;
      final client = MockClient((req) async {
        networkCalls++;
        return http.Response('{}', 200);
      });

      await http.runWithClient(() async {
        for (final badYear in <dynamic>[275761, -300000, 1899, 2101]) {
          final res = await manager.syscalls.ipcCall(
            'sys-neis',
            'getSchedule',
            <String, dynamic>{
              'year': badYear,
              'month': 1,
              'atptCode': 'B10',
              'sdSchulCode': '7010057',
            },
          ) as Map;
          expect(res['ok'], isFalse, reason: 'year=$badYear');
          expect(res['error'], 'invalid_params', reason: 'year=$badYear');
          expect(res['events'], isA<List>());
        }
      }, () => client);

      expect(networkCalls, 0);
    });

    test('getSchedule 가짜 8자 fromYmd/toYmd 는 NEIS 로 보내지 않고 안전 범위로 대체',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      Uri? requestedUri;
      final client = MockClient((req) async {
        requestedUri = req.url;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'RESULT': <String, dynamic>{'CODE': 'INFO-200', 'MESSAGE': 'none'},
          }),
          200,
        );
      });

      final res = await http.runWithClient(() async {
        return await manager.syscalls.ipcCall(
          'sys-neis',
          'getSchedule',
          <String, dynamic>{
            'fromYmd': 'abcdefgh',
            'toYmd': '99999999',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
      }, () => client);

      expect(RegExp(r'^\d{8}$').hasMatch(res['fromYmd']?.toString() ?? ''), isTrue,
          reason: 'garbage fromYmd was echoed: ${res['fromYmd']}');
      expect(RegExp(r'^\d{8}$').hasMatch(res['toYmd']?.toString() ?? ''), isTrue,
          reason: 'garbage toYmd was echoed: ${res['toYmd']}');
      expect(res['fromYmd'], isNot('abcdefgh'));
      expect(res['toYmd'], isNot('99999999'));
      final sentFrom = requestedUri?.queryParameters['AA_FROM_YMD'] ?? '';
      final sentTo = requestedUri?.queryParameters['AA_TO_YMD'] ?? '';
      expect(RegExp(r'^\d{8}$').hasMatch(sentFrom), isTrue,
          reason: 'NEIS received garbage AA_FROM_YMD=$sentFrom');
      expect(RegExp(r'^\d{8}$').hasMatch(sentTo), isTrue,
          reason: 'NEIS received garbage AA_TO_YMD=$sentTo');
      expect(sentFrom, isNot('abcdefgh'));
      expect(sentTo, isNot('99999999'));
    });

    test('getSchedule 정상 YYYYMMDD·하이픈 날짜·year/month 범위는 그대로 동작 (회귀)',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      Uri? requestedUri;
      final client = MockClient((req) async {
        requestedUri = req.url;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'RESULT': <String, dynamic>{'CODE': 'INFO-200', 'MESSAGE': 'none'},
          }),
          200,
        );
      });

      await http.runWithClient(() async {
        final explicit = await manager.syscalls.ipcCall(
          'sys-neis',
          'getSchedule',
          <String, dynamic>{
            'fromYmd': '20260201',
            'toYmd': '20260228',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(explicit['fromYmd'], '20260201');
        expect(explicit['toYmd'], '20260228');
        expect(requestedUri?.queryParameters['AA_FROM_YMD'], '20260201');

        final hyphen = await manager.syscalls.ipcCall(
          'sys-neis',
          'getSchedule',
          <String, dynamic>{
            'fromYmd': '2026-03-01',
            'toYmd': '2026-03-31',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(hyphen['fromYmd'], '20260301');
        expect(hyphen['toYmd'], '20260331');

        final byYearMonth = await manager.syscalls.ipcCall(
          'sys-neis',
          'getSchedule',
          <String, dynamic>{
            'year': '2026',
            'month': '2',
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(byYearMonth['fromYmd'], '20260201');
        expect(byYearMonth['toYmd'], '20260228');
      }, () => client);
    });

    test('getMonthMeals 정상 year/month·month 13 clamp 회귀', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final client = MockClient((req) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'RESULT': <String, dynamic>{'CODE': 'INFO-200', 'MESSAGE': 'none'},
          }),
          200,
        );
      });

      await http.runWithClient(() async {
        final ok = await manager.syscalls.ipcCall(
          'sys-neis',
          'getMonthMeals',
          <String, dynamic>{
            'year': 2026,
            'month': 2,
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(ok['ok'], isTrue);
        expect(ok['ym'], '202602');
        expect(ok['resultCode'], 'INFO-200');

        final clamped = await manager.syscalls.ipcCall(
          'sys-neis',
          'getMonthMeals',
          <String, dynamic>{
            'year': 2026,
            'month': 13,
            'atptCode': 'B10',
            'sdSchulCode': '7010057',
          },
        ) as Map;
        expect(clamped['ok'], isTrue);
        expect(clamped['ym'], '202612');
      }, () => client);
    });

    test('getMeal 비정상 offsetDays 는 10자리 연도 ymd 대신 ok:false/invalid_params',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall(
        'sys-neis',
        'getMeal',
        <String, dynamic>{
          'offsetDays': 999999999999999,
          'atptCode': 'B10',
          'sdSchulCode': '7010057',
        },
      ) as Map;
      expect(res['ok'], isFalse);
      expect(res['error'], 'invalid_params');
      expect(res['offsetDays'], 999999999999999);
      expect(res.containsKey('ymd'), isFalse,
          reason: 'an overflowed 10-digit ymd must not be produced');

      final negative = await manager.syscalls.ipcCall(
        'sys-neis',
        'getMeal',
        <String, dynamic>{'offsetDays': -999999999999999},
      ) as Map;
      expect(negative['ok'], isFalse);
      expect(negative['error'], 'invalid_params');
    });

    test('getMeal 정상 offsetDays(-1..2) 는 8자리 ymd 유지 (회귀)', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      for (final off in <int>[-1, 0, 1, 2]) {
        final res = await manager.syscalls.ipcCall(
          'sys-neis',
          'getMeal',
          <String, dynamic>{'offsetDays': off},
        ) as Map;
        // No school configured → unconfigured envelope, but ymd stays valid.
        expect(RegExp(r'^\d{8}$').hasMatch(res['ymd']?.toString() ?? ''), isTrue,
            reason: 'offsetDays=$off produced ymd=${res['ymd']}');
        expect(res['offsetDays'], off);
      }
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-02: sys-store non-String id
  // -------------------------------------------------------------------------
  group('BDK-R60-02 sys-store id 타입 경계', () {
    test('installModule/updateModule/uninstallModule 비-String id → invalid_params',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      for (final method in <String>[
        'installModule',
        'updateModule',
        'uninstallModule',
      ]) {
        for (final bad in <dynamic>[
          123,
          true,
          <String, dynamic>{'a': 1},
          <dynamic>[1],
          null,
          '',
          '   ',
        ]) {
          final res = await manager.syscalls.ipcCall(
            'sys-store',
            method,
            <String, dynamic>{'id': bad},
          );
          expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'},
              reason: 'sys-store.$method id=$bad');
        }
      }
    });

    test('sys-store 유효 String id 경로는 유지된다 (unknown id → StateError)',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.syscalls.ipcCall(
          'sys-store',
          'updateModule',
          <String, dynamic>{'id': 'no-such-module-r60'},
        ),
        throwsA(isA<StateError>()),
      );
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-03: sys-drive upload base64 validation
  // -------------------------------------------------------------------------
  group('BDK-R60-03 sys-drive upload base64 경계', () {
    test('비정상/비-String base64 → throw 없이 ok:false/invalid_params (원문 미노출)',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      for (final method in <String>['uploadFile', 'uploadPen', 'uploadTbp']) {
        for (final bad in <dynamic>[
          '!!!SECRET_BASE64_MARKER!!!',
          '123',
          123,
          <String, dynamic>{'a': 1},
          <dynamic>[1, 2],
        ]) {
          final res = await manager.syscalls.ipcCall(
            'sys-drive',
            method,
            <String, dynamic>{'accessToken': 'tok_fake', 'base64': bad},
          );
          expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'},
              reason: 'sys-drive.$method base64=$bad');
          final encoded = jsonEncode(res);
          expect(encoded, isNot(contains('SECRET_BASE64_MARKER')));
          expect(encoded, isNot(contains('FormatException')));
        }
      }
    });

    test('정상 base64 는 디코딩되어 Drive 업로드 경로로 전달된다 (회귀)', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall(
        'sys-drive',
        'uploadFile',
        <String, dynamic>{
          'accessToken': 'tok_fake',
          'base64': base64Encode(utf8.encode('hello r60')),
          'name': 'probe.txt',
        },
      ) as Map;
      // The upload service answers with its own error envelope in the test
      // environment (HTTP 400) — the point is that the handler reached it
      // instead of rejecting the payload as invalid_params.
      expect(res['error'], isNot('invalid_params'));
      expect(res.containsKey('errorCode') || res['ok'] == true, isTrue,
          reason: 'valid base64 did not reach the Drive upload service: $res');
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-04: sys-rtdb offline write ack contract
  // -------------------------------------------------------------------------
  group('BDK-R60-04 sys-rtdb 오프라인 쓰기 응답 계약', () {
    test('set/patch/remove 오프라인 catch → ok:true·offlineCached·queued·reason, error 키 없음',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.syscalls.httpClientOverride = MockClient((req) async {
        throw Exception('SECRET_NET_MARKER token=abc');
      });

      for (final method in <String>['set', 'patch']) {
        final res = await manager.syscalls.ipcCall(
          'sys-rtdb',
          method,
          <String, dynamic>{
            'path': 'r60/offline_probe',
            'value': <String, dynamic>{'a': 1},
          },
        ) as Map;
        expect(res['ok'], isTrue, reason: method);
        expect(res['offlineCached'], isTrue, reason: method);
        expect(res['queued'], isTrue, reason: method);
        expect(res['reason'], 'network', reason: method);
        expect(res.containsKey('error'), isFalse,
            reason: '$method returned an error key on ok:true');
        final encoded = jsonEncode(res);
        expect(encoded, isNot(contains('SECRET_NET_MARKER')));
        expect(encoded, isNot(contains('Exception')));
      }

      final removed = await manager.syscalls.ipcCall(
        'sys-rtdb',
        'remove',
        <String, dynamic>{'path': 'r60/offline_probe'},
      ) as Map;
      expect(removed['ok'], isTrue);
      expect(removed['offlineCached'], isTrue);
      expect(removed['queued'], isTrue);
      expect(removed['reason'], 'network');
      expect(removed.containsKey('error'), isFalse);
      final encodedRemoved = jsonEncode(removed);
      expect(encodedRemoved, isNot(contains('SECRET_NET_MARKER')));
      expect(encodedRemoved, isNot(contains('Exception')));

      expect(manager.pendingRtdbWriteCount, greaterThan(0),
          reason: 'offline writes must still be queued for replay');
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-05: sys-rtdb.getClassTasks exception text leak
  // -------------------------------------------------------------------------
  group('BDK-R60-05 sys-rtdb.getClassTasks 예외 원문 미노출', () {
    test('네트워크 예외 시 error=offline 고정 코드, 원문·토큰 미노출 + 로그 살균',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final logs = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logs.add(message ?? '');
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      manager.syscalls.httpClientOverride = MockClient((req) async {
        throw Exception('SECRET_NET_MARKER token=abc');
      });

      final res = await manager.syscalls.ipcCall(
        'sys-rtdb',
        'getClassTasks',
        <String, dynamic>{'schoolCode': 'school_a', 'classId': '1-2'},
      ) as Map;
      expect(res['ok'], isFalse);
      expect(res['offlineCached'], isTrue);
      expect(res['error'], 'offline');
      expect(res['path'], 'class_tasks/school_a/1-2');
      expect(res['data'], isNull);

      final encoded = jsonEncode(res);
      expect(encoded, isNot(contains('SECRET_NET_MARKER')));
      expect(encoded, isNot(contains('Exception')));
      expect(encoded, isNot(contains('token=abc')));

      final joinedLogs = logs.join('\n');
      expect(joinedLogs, contains('getClassTasks error'));
      expect(joinedLogs, isNot(contains('token=abc')),
          reason: 'raw exception text must be sanitized before logging');
      expect(joinedLogs, contains('token=***'));
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-06: sys-drive listFolder/listFiles exception text leak
  // -------------------------------------------------------------------------
  group('BDK-R60-06 sys-drive listFolder/listFiles 예외 원문·본문 미노출', () {
    test('Drive 응답 본문 파싱 실패(FormatException) 시 본문 스니펫이 payload 에 없음',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final client = MockClient((req) async {
        return http.Response('SECRET_BODY_MARKER <html>not-json</html>', 200);
      });

      for (final method in <String>['listFiles', 'listFolder']) {
        final res = await http.runWithClient(() async {
          return await manager.syscalls.ipcCall(
            'sys-drive',
            method,
            <String, dynamic>{'accessToken': 'tok_fake', 'folder': 'bst-save'},
          );
        }, () => client) as Map;

        expect(res['ok'], isTrue, reason: method);
        expect(res['origin'], 'local-fallback', reason: method);
        expect(res['error'], 'Google Drive 조회에 실패했습니다. 잠시 후 다시 시도해 주세요.');
        final encoded = jsonEncode(res);
        expect(encoded, isNot(contains('SECRET_BODY_MARKER')), reason: method);
        expect(encoded, isNot(contains('FormatException')), reason: method);
        expect(encoded, isNot(contains('character 1')), reason: method);
        expect((res['files'] as List), isNotEmpty,
            reason: 'local fallback sample files must still be returned');
      }
    });

    test('HTTP 500 실패도 고정 메시지만 노출 (StateError/HTTP 500 원문 없음)', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final client = MockClient((req) async {
        return http.Response('SECRET_BODY_MARKER', 500);
      });

      final res = await http.runWithClient(() async {
        return await manager.syscalls.ipcCall(
          'sys-drive',
          'listFiles',
          <String, dynamic>{'accessToken': 'tok_fake', 'folder': 'bst-save'},
        );
      }, () => client) as Map;

      expect(res['ok'], isTrue);
      expect(res['origin'], 'local-fallback');
      expect(res['error'], 'Google Drive 조회에 실패했습니다. 잠시 후 다시 시도해 주세요.');
      final encoded = jsonEncode(res);
      expect(encoded, isNot(contains('StateError')));
      expect(encoded, isNot(contains('HTTP 500')));
      expect(encoded, isNot(contains('SECRET_BODY_MARKER')));
    });
  });

  // -------------------------------------------------------------------------
  // BDK-R60-07: concurrent saveTbpLink id uniqueness
  // -------------------------------------------------------------------------
  group('BDK-R60-07 saveTbpLink 동시성 ID 유일성', () {
    test('동시 12회 saveTbpLink → 12개 모두 고유 ID (tbp_ 접두사 유지)', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final results = await Future.wait([
        for (var i = 0; i < 12; i++)
          manager.syscalls.ipcCall('sys-drive', 'saveTbpLink', <String, dynamic>{
            'url': 'https://example.com/tbp/$i',
            'title': 'TBP $i',
          }),
      ]);
      final ids = results
          .map((r) => ((r as Map)['file'] as Map)['id']?.toString() ?? '')
          .toList();
      expect(ids.where((id) => id.isNotEmpty).length, 12);
      expect(ids.every((id) => id.startsWith('tbp_')), isTrue);
      expect(ids.toSet().length, 12,
          reason: 'duplicate TBP link ids under concurrency: $ids');

      final listed = await manager.syscalls.ipcCall(
        'sys-drive',
        'listSavedTbpLinks',
        const <String, dynamic>{},
      ) as Map;
      final files = (listed['files'] as List).cast<Map>();
      expect(files.length, 12);
      expect(files.map((f) => f['id']).toSet().length, 12);
    });

    test('deleteTbpLink 는 정확히 한 링크만 삭제한다 (ID 충돌 없음)', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final results = await Future.wait([
        for (var i = 0; i < 4; i++)
          manager.syscalls.ipcCall('sys-drive', 'saveTbpLink', <String, dynamic>{
            'url': 'https://example.com/del/$i',
            'title': 'DEL $i',
          }),
      ]);
      final ids = results
          .map((r) => ((r as Map)['file'] as Map)['id']?.toString() ?? '')
          .toList();
      expect(ids.toSet().length, 4);

      final delRes = await manager.syscalls.ipcCall(
        'sys-drive',
        'deleteTbpLink',
        <String, dynamic>{'id': ids.first},
      ) as Map;
      expect(delRes['ok'], isTrue);
      expect(delRes['deletedId'], ids.first);
      expect(delRes['removed'], isTrue);

      final listed = await manager.syscalls.ipcCall(
        'sys-drive',
        'listSavedTbpLinks',
        const <String, dynamic>{},
      ) as Map;
      final remainingIds = (listed['files'] as List)
          .cast<Map>()
          .map((f) => f['id']?.toString())
          .toList();
      expect(remainingIds.length, 3);
      expect(remainingIds, isNot(contains(ids.first)));
      expect(remainingIds.toSet(), ids.skip(1).toSet());
    });

    test('updateTbpLink 빈 id 신규 생성도 기존 링크 ID 와 겹치지 않는다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final first = await manager.syscalls.ipcCall(
        'sys-drive',
        'saveTbpLink',
        <String, dynamic>{
          'url': 'https://example.com/u/1',
          'title': 'U1',
        },
      ) as Map;
      final created = await manager.syscalls.ipcCall(
        'sys-drive',
        'updateTbpLink',
        <String, dynamic>{
          'id': '',
          'url': 'https://example.com/u/2',
          'title': 'U2',
        },
      ) as Map;
      final firstId = (first['file'] as Map)['id'];
      final createdId = (created['file'] as Map)['id'];
      expect(created['ok'], isTrue);
      expect(createdId, isNot(firstId));
      expect(createdId.toString().startsWith('tbp_'), isTrue);
    });
  });
}
