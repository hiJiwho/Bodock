// TRACK89 / BDK-R61-01 — 교사 실계정 Firebase idToken + uid 보관 (G1 B-1)
//
// G1: `database.rules.json` rejects `.bodock.local` classroom tokens for
// `class_sessions` / `class_session_codes` writes. The teacher login portal
// already returns a real-account Firebase `idToken`; the manager must keep it
// (and the Firebase `uid`) without changing the Google Drive OAuth `token`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (Directory('${dir.path}/.github/workflows').existsSync() &&
        File('${dir.path}/database.rules.json').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  fail('Could not locate repository root from ${Directory.current.path}');
}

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
  // TestWidgetsFlutterBinding installs a mock HttpClient that returns 400 for
  // every request; bypass it so the real loopback callback server is hit.
  return HttpOverrides.runWithHttpOverrides(
    () => http.get(callback),
    _DirectHttpOverrides(),
  );
}

Future<BodockTeacherAuthResult> _runCallbackLogin(
  BodockModuleManager manager,
  Map<String, String> callbackParams,
) async {
  manager.teacherOAuthBrowserLauncherOverride = (String url) async {
    unawaited(() async {
      for (var attempt = 0; attempt < 40; attempt++) {
        try {
          final resp = await _sendLoopbackCallback(url, callbackParams);
          if (resp.statusCode == 200) return;
        } catch (err) {
          debugPrint('[R61 test] loopback callback retry: $err');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }());
    return true;
  };
  addTearDown(() {
    manager.teacherOAuthBrowserLauncherOverride = null;
  });
  return manager.startTeacherGoogleLogin(timeout: const Duration(seconds: 10));
}

Map<String, String> _callbackParams({
  String token = 'drive_tok_base',
  String? idToken = 'jwt_teacher_base',
  String? uid = 'uid_teacher_base',
  String email = 'teacher@example.org',
  String name = '김교사',
  String teacherId = 't_01',
}) {
  return <String, String>{
    'auth': 'success',
    'token': token,
    'accessToken': token,
    'email': email,
    'name': name,
    'teacherId': teacherId,
    if (idToken != null) 'idToken': idToken,
    if (uid != null) 'uid': uid,
  };
}

List<String> _inlineBodies(String html, String tag) {
  final re = RegExp(
    '<$tag\\b([^>]*)>([\\s\\S]*?)</$tag>',
    caseSensitive: false,
  );
  final out = <String>[];
  for (final m in re.allMatches(html)) {
    final attrs = m.group(1) ?? '';
    if (tag == 'script' &&
        RegExp(r'\bsrc\s*=', caseSensitive: false).hasMatch(attrs)) {
      continue;
    }
    final body = m.group(2) ?? '';
    if (body.trim().isEmpty) continue;
    out.add(body);
  }
  return out;
}

String _cspHash(String body) {
  final bytes = crypto.sha256.convert(utf8.encode(body)).bytes;
  return "'sha256-${base64Encode(bytes)}'";
}

String _rootCsp(String headersRaw) {
  final blocks = headersRaw.split(RegExp(r'\r?\n\r?\n'));
  final root = blocks.firstWhere((b) => b.startsWith('/*'), orElse: () => '');
  for (final line in root.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.startsWith('Content-Security-Policy:')) {
      return trimmed.substring('Content-Security-Policy:'.length).trim();
    }
  }
  return '';
}

String _cspDirective(String csp, String name) {
  for (final part in csp.split(';')) {
    final trimmed = part.trim();
    if (trimmed.startsWith('$name ')) return trimmed;
  }
  return '';
}

List<String> _hashesIn(String directive) => RegExp(
  r"'sha256-[^']+'",
).allMatches(directive).map((m) => m.group(0)!).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BDK-R61-01 BodockTeacherAuthResult / credential parsing', () {
    test('idToken·uid 기본값은 빈 문자열이고 toJson 은 비어있으면 생략한다', () {
      const empty = BodockTeacherAuthResult(success: true, token: 'drive_tok');
      expect(empty.idToken, '');
      expect(empty.uid, '');
      final emptyJson = empty.toJson();
      expect(emptyJson.containsKey('idToken'), isFalse);
      expect(emptyJson.containsKey('uid'), isFalse);
      expect(emptyJson['token'], 'drive_tok');

      const filled = BodockTeacherAuthResult(
        success: true,
        token: 'drive_tok',
        idToken: 'jwt_1',
        uid: 'uid_1',
      );
      final filledJson = filled.toJson();
      expect(filledJson['idToken'], 'jwt_1');
      expect(filledJson['uid'], 'uid_1');
      expect(filledJson['token'], 'drive_tok');
    });

    test('비어있음·공백·비-String idToken/uid 를 거부하고 String 만 trim 채택한다', () {
      final valid = BodockModuleManager.parseTeacherAuthCredentialsForTest(
        <String, dynamic>{'idToken': '  jwt_1  ', 'uid': ' uid_1 '},
      );
      expect(valid.idToken, 'jwt_1');
      expect(valid.uid, 'uid_1');

      final blank = BodockModuleManager.parseTeacherAuthCredentialsForTest(
        <String, dynamic>{'idToken': '   ', 'uid': ''},
      );
      expect(blank.idToken, '');
      expect(blank.uid, '');

      for (final bad in <dynamic>[
        123,
        true,
        <String, dynamic>{'token': 'x'},
        <dynamic>['jwt'],
        null,
      ]) {
        final parsed = BodockModuleManager.parseTeacherAuthCredentialsForTest(
          <String, dynamic>{'idToken': bad, 'uid': bad},
        );
        expect(parsed.idToken, '', reason: 'idToken must reject $bad');
        expect(parsed.uid, '', reason: 'uid must reject $bad');
      }

      final missing = BodockModuleManager.parseTeacherAuthCredentialsForTest(
        <String, dynamic>{'token': 'drive_only'},
      );
      expect(missing.idToken, '');
      expect(missing.uid, '');
    });
  });

  group('BDK-R61-01 루프백 콜백 idToken/uid 보관', () {
    test('콜백의 idToken·uid 를 보관하고 Drive OAuth token 동작은 불변이다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(
          token: 'drive_tok_1',
          idToken: 'jwt_teacher_1',
          uid: 'uid_teacher_1',
        ),
      );

      expect(res.success, isTrue);
      expect(res.token, 'drive_tok_1');
      expect(res.idToken, 'jwt_teacher_1');
      expect(res.uid, 'uid_teacher_1');
      expect(res.email, 'teacher@example.org');
      expect(res.teacherId, 't_01');

      expect(manager.teacherDriveToken, 'drive_tok_1');
      expect(manager.teacherAuthIdToken, 'jwt_teacher_1');
      expect(manager.teacherAuthUid, 'uid_teacher_1');
      expect(manager.teacherId, 't_01');
      expect(manager.isTeacherSignedIn, isTrue);

      final session = await manager.syscalls.kvGet('sys-auth', 'session_v1');
      expect(session, isA<Map>());
      final map = Map<String, dynamic>.from(session as Map);
      expect(map['accessToken'], 'drive_tok_1');
      expect(map['idToken'], 'jwt_teacher_1');
      expect(map['teacherUid'], 'uid_teacher_1');
      expect(map['provider'], 'bodock-teacher-oauth');
    });

    test('빈/공백 idToken·uid 는 거부하되 Drive token 은 그대로 보관한다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(token: 'drive_tok_2', idToken: '   ', uid: ''),
      );

      expect(res.success, isTrue);
      expect(res.token, 'drive_tok_2');
      expect(res.idToken, '');
      expect(res.uid, '');
      expect(manager.teacherDriveToken, 'drive_tok_2');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');
    });

    test('idToken·uid 가 없는 콜백(구 포털)도 Drive 로그인은 유지한다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(token: 'drive_tok_3', idToken: null, uid: null),
      );

      expect(res.success, isTrue);
      expect(res.token, 'drive_tok_3');
      expect(manager.teacherDriveToken, 'drive_tok_3');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');
    });

    test('새 로그인이 idToken/uid 없이 오면 이전 보관값을 남기지 않는다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final first = await _runCallbackLogin(
        manager,
        _callbackParams(
          token: 'drive_tok_4a',
          idToken: 'jwt_old',
          uid: 'uid_old',
        ),
      );
      expect(first.success, isTrue);
      expect(manager.teacherAuthIdToken, 'jwt_old');
      expect(manager.teacherAuthUid, 'uid_old');

      final second = await _runCallbackLogin(
        manager,
        _callbackParams(token: 'drive_tok_4b', idToken: null, uid: null),
      );
      expect(second.success, isTrue);
      expect(manager.teacherDriveToken, 'drive_tok_4b');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');

      final session = await manager.syscalls.kvGet('sys-auth', 'session_v1');
      final map = Map<String, dynamic>.from(session as Map);
      expect(map['idToken'], '');
      expect(map['teacherUid'], '');
    });

    test('비-String idToken/uid 는 저장 시에도 문자열화하지 않고 거부한다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.applyTeacherOAuthPayloadForTest(
        token: 'drive_tok_5',
        email: 'teacher@example.org',
        idToken: 12345,
        uid: <String, dynamic>{'raw': 'uid'},
      );
      expect(res.success, isTrue);
      expect(manager.teacherDriveToken, 'drive_tok_5');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');

      final res2 = await manager.applyTeacherOAuthPayloadForTest(
        token: 'drive_tok_5b',
        email: 'teacher@example.org',
        idToken: <dynamic>['jwt'],
        uid: true,
      );
      expect(res2.success, isTrue);
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');

      final res3 = await manager.applyTeacherOAuthPayloadForTest(
        token: 'drive_tok_5c',
        email: 'teacher@example.org',
        idToken: '  jwt_trimmed  ',
        uid: '  uid_trimmed  ',
      );
      expect(res3.success, isTrue);
      expect(manager.teacherAuthIdToken, 'jwt_trimmed');
      expect(manager.teacherAuthUid, 'uid_trimmed');
    });
  });

  group('BDK-R61-01 로그아웃·재시작·class_sessions 호출', () {
    test('sys-auth logout 이 idToken·uid·KV 를 완전히 제거한다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(
          token: 'drive_tok_6',
          idToken: 'jwt_teacher_6',
          uid: 'uid_teacher_6',
        ),
      );
      expect(res.success, isTrue);
      expect(manager.teacherAuthIdToken, 'jwt_teacher_6');
      expect(manager.teacherAuthUid, 'uid_teacher_6');

      await manager.syscalls.ipcCall('sys-auth', 'logout', <String, dynamic>{});

      expect(manager.teacherDriveToken, '');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');
      expect(manager.isTeacherSignedIn, isFalse);
      expect(await manager.syscalls.kvGet('sys-auth', 'session_v1'), isNull);
      expect(
        await manager.syscalls.kvGet('sys-auth', 'sys_auth_session_v1'),
        isNull,
      );

      final restarted = BodockModuleManager();
      addTearDown(restarted.dispose);
      await restarted.loadLocalState();
      expect(restarted.teacherAuthIdToken, '');
      expect(restarted.teacherAuthUid, '');
    });

    test('resetOobe 가 idToken·uid 를 제거한다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(
          token: 'drive_tok_7',
          idToken: 'jwt_teacher_7',
          uid: 'uid_teacher_7',
        ),
      );
      expect(res.success, isTrue);
      expect(manager.teacherAuthIdToken, 'jwt_teacher_7');
      expect(manager.teacherAuthUid, 'uid_teacher_7');

      await manager.resetOobe();
      expect(manager.teacherDriveToken, '');
      expect(manager.teacherAuthIdToken, '');
      expect(manager.teacherAuthUid, '');
    });

    test('재시작(loadLocalState) 후 프로필에서 idToken·uid 로 복원된다', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await _runCallbackLogin(
        manager,
        _callbackParams(
          token: 'drive_tok_8',
          idToken: 'jwt_teacher_8',
          uid: 'uid_teacher_8',
        ),
      );
      expect(res.success, isTrue);

      final restarted = BodockModuleManager();
      addTearDown(restarted.dispose);
      await restarted.loadLocalState();

      expect(restarted.teacherDriveToken, 'drive_tok_8');
      expect(restarted.teacherAuthIdToken, 'jwt_teacher_8');
      expect(restarted.teacherAuthUid, 'uid_teacher_8');
    });

    test(
      'getter 가 class_sessions 호출용 idToken(쿼리 auth)과 teacherUid(본문)로 쓰인다',
      () async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final res = await _runCallbackLogin(
          manager,
          _callbackParams(
            token: 'drive_tok_9',
            idToken: 'jwt_teacher_9',
            uid: 'uid_teacher_9',
          ),
        );
        expect(res.success, isTrue);

        final requests = <http.Request>[];
        final client = MockClient((req) async {
          requests.add(req);
          if (req.method == 'GET') return http.Response('null', 200);
          if (req.method == 'PUT') return http.Response('{"ok":true}', 200);
          if (req.method == 'DELETE') return http.Response('null', 200);
          return http.Response('null', 200);
        });
        final service = BodockClassSessionService(
          client: client,
          random: Random(7),
          clock: () => DateTime.utc(2026, 12, 28, 6, 0),
        );
        addTearDown(service.dispose);

        final snapshot = await service.createSession(
          schoolCode: 'test-school',
          classKey: '1-1',
          title: 'G1 연결 확인',
          authToken: manager.teacherAuthIdToken,
          teacherUid: manager.teacherAuthUid,
          preferredJoinCode: '123456',
        );
        expect(snapshot.joinCode, '123456');

        final puts = requests.where((r) => r.method == 'PUT').toList();
        expect(puts, isNotEmpty);
        for (final r in puts) {
          expect(r.url.queryParameters['auth'], 'jwt_teacher_9');
          expect(r.url.queryParameters['auth'], isNot('drive_tok_9'));
        }

        final metaPut = puts.firstWhere(
          (r) => r.url.path.contains('class_sessions/'),
        );
        final metaBody = jsonDecode(metaPut.body) as Map<String, dynamic>;
        expect(metaBody['meta']['teacherUid'], 'uid_teacher_9');

        final codePut = puts.firstWhere(
          (r) => r.url.toString().contains('class_session_codes'),
        );
        final codeBody = jsonDecode(codePut.body) as Map<String, dynamic>;
        expect(codeBody['teacherUid'], 'uid_teacher_9');
      },
    );
  });

  group('BDK-R61-01 bodock-login 포털 uid + CSP 해시 동기화', () {
    test('포털이 콜백·팝업·해시 payload 에 uid 를 싣는다', () {
      final root = _findRepoRoot();
      final html = File(
        '${root.path}/hosting/bodock-login/index.html',
      ).readAsStringSync();

      expect(html, contains("const uid = result.user.uid;"));
      expect(
        html,
        contains("if (payload.uid) cb.searchParams.set('uid', payload.uid);"),
      );
      expect(html, contains("uid: payload.uid || '',"));
      expect(
        html,
        contains("if (payload.uid) hashParams.set('uid', payload.uid);"),
      );
      expect(html, contains('        idToken,\n        uid,\n        name,'));
    });

    test(
      'index.html inline script/style SHA-256 이 _headers CSP 와 정확히 일치한다',
      () {
        final root = _findRepoRoot();
        final html = File(
          '${root.path}/hosting/bodock-login/index.html',
        ).readAsStringSync();
        final headersRaw = File(
          '${root.path}/hosting/bodock-login/_headers',
        ).readAsStringSync();
        final csp = _rootCsp(headersRaw);
        expect(csp, isNotEmpty);

        final expectedScripts = _inlineBodies(
          html,
          'script',
        ).map(_cspHash).toList();
        final expectedStyles = _inlineBodies(
          html,
          'style',
        ).map(_cspHash).toList();
        expect(expectedScripts, isNotEmpty);
        expect(expectedStyles, isNotEmpty);

        expect(_hashesIn(_cspDirective(csp, 'script-src')), expectedScripts);
        expect(_hashesIn(_cspDirective(csp, 'style-src')), expectedStyles);

        // sso.html hashes remain untouched and must still match /sso routes.
        final ssoHtml = File(
          '${root.path}/hosting/bodock-login/sso.html',
        ).readAsStringSync();
        final expectedSso = _inlineBodies(
          ssoHtml,
          'script',
        ).map(_cspHash).toList();
        final ssoBlock = headersRaw
            .split(RegExp(r'\r?\n\r?\n'))
            .firstWhere((b) => b.startsWith('/sso.html'), orElse: () => '');
        expect(ssoBlock, isNotEmpty);
        for (final h in expectedSso) {
          expect(ssoBlock, contains(h));
        }
      },
    );
  });
}
