// TRACK89 / BDK-R61-01 — BEFORE behavior reproduction suite (G1 B-1)
//
// Uses only R60-era public APIs plus dynamic access for members added by R61,
// so it compiles against the R60 baseline and FAILS on behavior there; every
// test passes after the R61 teacher idToken/uid storage patch.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DirectHttpOverrides extends HttpOverrides {}

Future<http.Response> _sendLoopbackCallback(
  String authUrl,
  Map<String, String> params,
) {
  final parsed = Uri.parse(authUrl);
  final state = parsed.queryParameters['state'] ?? '';
  final port =
      int.tryParse(parsed.queryParameters['port'] ?? '') ?? parsed.port;
  final callback = Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: port,
    path: '/oauth-callback',
    queryParameters: <String, String>{...params, 'state': state},
  );
  // Bypass TestWidgetsFlutterBinding's mock HttpClient (always 400) so the
  // real loopback callback server receives the request.
  return HttpOverrides.runWithHttpOverrides(
    () => http.get(callback),
    _DirectHttpOverrides(),
  );
}

Future<void> _armLauncher(
  BodockModuleManager manager,
  Map<String, String> callbackParams,
) async {
  // ignore: avoid_dynamic_calls
  final dynamic dm = manager;
  try {
    dm.teacherOAuthBrowserLauncherOverride = (String url) async {
      unawaited(() async {
        for (var attempt = 0; attempt < 40; attempt++) {
          try {
            final resp = await _sendLoopbackCallback(url, callbackParams);
            if (resp.statusCode == 200) return;
          } catch (err) {
            debugPrint('[R61 repro] loopback callback retry: $err');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }());
      return true;
    };
  } on NoSuchMethodError {
    fail(
      'BDK-R61-01: 교사 OAuth 루프백 런처 테스트 심이 없습니다 '
      '(교사 idToken/uid 콜백 보관 미구현)',
    );
  }
  addTearDown(() {
    // ignore: avoid_dynamic_calls
    (manager as dynamic).teacherOAuthBrowserLauncherOverride = null;
  });
}

String _readIdToken(BodockModuleManager manager) {
  // ignore: avoid_dynamic_calls
  final dynamic dm = manager;
  final dynamic value = dm.teacherAuthIdToken;
  return value is String ? value : '';
}

String _readUid(BodockModuleManager manager) {
  // ignore: avoid_dynamic_calls
  final dynamic dm = manager;
  final dynamic value = dm.teacherAuthUid;
  return value is String ? value : '';
}

Map<String, String> _callbackParams({
  String token = 'drive_tok_repro',
  String? idToken = 'jwt_repro',
  String? uid = 'uid_repro',
}) {
  return <String, String>{
    'auth': 'success',
    'token': token,
    'accessToken': token,
    'email': 'teacher@example.org',
    'name': '김교사',
    'teacherId': 't_01',
    if (idToken != null) 'idToken': idToken,
    if (uid != null) 'uid': uid,
  };
}

Future<BodockTeacherAuthResult> _login(
  BodockModuleManager manager,
  Map<String, String> params,
) async {
  await _armLauncher(manager, params);
  return manager.startTeacherGoogleLogin(timeout: const Duration(seconds: 10));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('BDK-R61-01 콜백 idToken/uid 를 보관하고 Drive token 은 그대로 둔다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await _login(
      manager,
      _callbackParams(token: 'drive_tok_1', idToken: 'jwt_1', uid: 'uid_1'),
    );

    expect(res.success, isTrue);
    expect(res.token, 'drive_tok_1');
    expect(manager.teacherDriveToken, 'drive_tok_1');
    expect(_readIdToken(manager), 'jwt_1');
    expect(_readUid(manager), 'uid_1');
  });

  test('BDK-R61-01 빈/공백 idToken·uid 는 거부한다 (Drive token 은 유지)', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await _login(
      manager,
      _callbackParams(token: 'drive_tok_2', idToken: '   ', uid: ''),
    );

    expect(res.success, isTrue);
    expect(manager.teacherDriveToken, 'drive_tok_2');
    expect(_readIdToken(manager), '');
    expect(_readUid(manager), '');
  });

  test('BDK-R61-01 비-String idToken·uid 는 거부한다 (문자열화 금지)', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    // ignore: avoid_dynamic_calls
    final dynamic dm = manager;
    try {
      final res = await dm.applyTeacherOAuthPayloadForTest(
        token: 'drive_tok_3',
        email: 'teacher@example.org',
        idToken: 12345,
        uid: <String, dynamic>{'raw': 'uid'},
      );
      expect(res.success, isTrue);
      expect(manager.teacherDriveToken, 'drive_tok_3');
      expect(_readIdToken(manager), '');
      expect(_readUid(manager), '');
    } on NoSuchMethodError {
      fail(
        'BDK-R61-01: applyTeacherOAuthPayloadForTest 테스트 심이 없습니다 '
        '(idToken/uid 거부 미구현)',
      );
    }
  });

  test('BDK-R61-01 로그아웃 시 idToken·uid·KV 를 완전히 제거한다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await _login(
      manager,
      _callbackParams(token: 'drive_tok_4', idToken: 'jwt_4', uid: 'uid_4'),
    );
    expect(res.success, isTrue);
    expect(_readIdToken(manager), 'jwt_4');
    expect(_readUid(manager), 'uid_4');

    await manager.syscalls.ipcCall('sys-auth', 'logout', <String, dynamic>{});

    expect(manager.teacherDriveToken, '');
    expect(_readIdToken(manager), '');
    expect(_readUid(manager), '');
    expect(await manager.syscalls.kvGet('sys-auth', 'session_v1'), isNull);
  });

  test(
    'BDK-R61-01 getter 가 class_sessions 호출용 auth(idToken)·teacherUid 로 쓰인다',
    () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _login(
        manager,
        _callbackParams(token: 'drive_tok_5', idToken: 'jwt_5', uid: 'uid_5'),
      );
      expect(res.success, isTrue);

      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        if (req.method == 'PUT') return http.Response('{"ok":true}', 200);
        return http.Response('null', 200);
      });
      final service = BodockClassSessionService(
        client: client,
        random: Random(7),
        clock: () => DateTime.utc(2026, 12, 28, 6, 0),
      );
      addTearDown(service.dispose);

      await service.createSession(
        schoolCode: 'test-school',
        classKey: '1-1',
        title: 'G1 재현 확인',
        authToken: _readIdToken(manager),
        teacherUid: _readUid(manager),
        preferredJoinCode: '123456',
      );

      final puts = requests.where((r) => r.method == 'PUT').toList();
      expect(puts, isNotEmpty);
      for (final r in puts) {
        expect(r.url.queryParameters['auth'], 'jwt_5');
      }
      final metaPut = puts.firstWhere(
        (r) => r.url.toString().contains('class_sessions'),
      );
      final metaBody = jsonDecode(metaPut.body) as Map<String, dynamic>;
      expect(metaBody['meta']['teacherUid'], 'uid_5');
    },
  );

  test('BDK-R61-01 재시작(loadLocalState) 후 idToken·uid 가 복원된다', () async {
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final res = await _login(
      manager,
      _callbackParams(token: 'drive_tok_6', idToken: 'jwt_6', uid: 'uid_6'),
    );
    expect(res.success, isTrue);

    final restarted = BodockModuleManager();
    addTearDown(restarted.dispose);
    await restarted.loadLocalState();

    expect(restarted.teacherDriveToken, 'drive_tok_6');
    expect(_readIdToken(restarted), 'jwt_6');
    expect(_readUid(restarted), 'uid_6');
  });
}
