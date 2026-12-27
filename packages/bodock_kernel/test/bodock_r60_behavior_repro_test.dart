// TRACK84 / BDK-R60-01 ~ 07 — BEFORE behavior reproduction suite
//
// Uses only R59-era public APIs so it compiles against the R59 baseline and
// fails on behavior there; every test passes after the R60 P1 system module
// hardening patch.
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('R60-01a getMonthMeals 범위 밖 year 가 ArgumentError 로 터지지 않는다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await manager.syscalls.ipcCall(
      'sys-neis',
      'getMonthMeals',
      <String, dynamic>{'year': 275761, 'month': 1},
    ) as Map;
    expect(res['ok'], isFalse);
    expect(res['error'], 'invalid_params');
  });

  test('R60-01b getSchedule 범위 밖 year 가 ArgumentError 로 터지지 않는다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await manager.syscalls.ipcCall(
      'sys-neis',
      'getSchedule',
      <String, dynamic>{'year': -300000, 'month': 1},
    ) as Map;
    expect(res['ok'], isFalse);
    expect(res['error'], 'invalid_params');
  });

  test('R60-01c getSchedule 가짜 8자 fromYmd/toYmd 를 그대로 내보내지 않는다',
      () async {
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
    expect(res['fromYmd'], isNot('abcdefgh'));
    expect(RegExp(r'^\d{8}$').hasMatch('${res['fromYmd']}'), isTrue);
  });

  test('R60-01d getMeal 비정상 offsetDays 가 10자리 연도 ymd 를 만들지 않는다',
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
  });

  test('R60-02 sys-store 가 비-String id 에 TypeError 를 던지지 않는다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await manager.syscalls.ipcCall(
      'sys-store',
      'installModule',
      <String, dynamic>{'id': 123},
    );
    expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'});
  });

  test('R60-03 sys-drive 가 비정상 base64 에 FormatException 을 던지지 않는다',
      () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await manager.syscalls.ipcCall(
      'sys-drive',
      'uploadPen',
      <String, dynamic>{'accessToken': 'tok_fake', 'base64': '!!!not-base64!!!'},
    );
    expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'});
  });

  test('R60-04 sys-rtdb 오프라인 patch 응답이 ok:true + error 를 쓰지 않는다',
      () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);
    manager.syscalls.httpClientOverride = MockClient((req) async {
      throw Exception('SECRET_NET_MARKER token=abc');
    });

    final res = await manager.syscalls.ipcCall(
      'sys-rtdb',
      'patch',
      <String, dynamic>{
        'path': 'r60/repro',
        'value': <String, dynamic>{'a': 1},
      },
    ) as Map;
    expect(res['ok'], isTrue);
    expect(res['offlineCached'], isTrue);
    expect(res['queued'], isTrue);
    expect(res['reason'], 'network');
    expect(res.containsKey('error'), isFalse);
  });

  test('R60-05 sys-rtdb.getClassTasks 가 예외 원문을 노출하지 않는다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);
    manager.syscalls.httpClientOverride = MockClient((req) async {
      throw Exception('SECRET_NET_MARKER token=abc');
    });

    final res = await manager.syscalls.ipcCall(
      'sys-rtdb',
      'getClassTasks',
      <String, dynamic>{'schoolCode': 'school_a', 'classId': '1-2'},
    ) as Map;
    expect(res['ok'], isFalse);
    expect(res['error'], 'offline');
    expect(jsonEncode(res), isNot(contains('SECRET_NET_MARKER')));
  });

  test('R60-06 sys-drive listFiles local-fallback 이 응답 본문·예외 원문을 노출하지 않는다',
      () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);
    final client = MockClient((req) async {
      return http.Response('SECRET_BODY_MARKER <html>not-json</html>', 200);
    });

    final res = await http.runWithClient(() async {
      return await manager.syscalls.ipcCall(
        'sys-drive',
        'listFiles',
        <String, dynamic>{'accessToken': 'tok_fake', 'folder': 'bst-save'},
      );
    }, () => client) as Map;
    expect(res['origin'], 'local-fallback');
    expect(jsonEncode(res), isNot(contains('SECRET_BODY_MARKER')));
    expect(jsonEncode(res), isNot(contains('FormatException')));
  });

  test('R60-07 동시 saveTbpLink 가 서로 다른 ID 를 받는다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final results = await Future.wait([
      for (var i = 0; i < 12; i++)
        manager.syscalls.ipcCall('sys-drive', 'saveTbpLink', <String, dynamic>{
          'url': 'https://example.com/repro/$i',
          'title': 'REPRO $i',
        }),
    ]);
    final ids = results
        .map((r) => ((r as Map)['file'] as Map)['id']?.toString() ?? '')
        .toList();
    expect(ids.toSet().length, 12);
  });
}
