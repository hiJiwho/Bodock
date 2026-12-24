import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

class _FakeAuthIdentity {
  const _FakeAuthIdentity({required this.uid, required this.email});
  final String uid;
  final String email;
}

/// In-memory RTDB simulator enforcing the exact `passkey/sessions/$session_id`
/// rules from `database.rules.json` (BDK-R2-02 / BDK-R3-01).
class _PasskeySessionsRtdbSim {
  _PasskeySessionsRtdbSim({required this.tokens});

  final Map<String, _FakeAuthIdentity> tokens;
  final Map<String, Map<String, dynamic>> sessions =
      <String, Map<String, dynamic>>{};
  final List<String> requestLog = <String>[];

  http.Client createClient() {
    return MockClient((http.Request request) async {
      final path = request.url.path;
      final match =
          RegExp(r'/passkey/sessions/([^/]+)\.json$').firstMatch(path);
      if (match == null) {
        // Non-passkey calls (e.g. Google Drive folder list after connect).
        return http.Response(jsonEncode(<String, dynamic>{'files': <dynamic>[]}), 200);
      }

      final sessionId = match.group(1)!;
      final authToken = request.url.queryParameters['auth'] ?? '';
      final identity = tokens[authToken];
      requestLog.add('${request.method} $sessionId');

      if (identity == null) {
        return http.Response('{"error":"Permission denied"}', 401);
      }

      final existing = sessions[sessionId];

      if (request.method == 'GET') {
        if (existing == null) {
          return http.Response('null', 200);
        }
        final ownerMatches = existing['ownerUid'] == identity.uid;
        final teacherMatches = existing['teacherEmail'] == identity.email;
        if (!ownerMatches && !teacherMatches) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        return _jsonResponse(existing, 200);
      }

      if (request.method == 'DELETE') {
        if (existing == null) {
          return http.Response('null', 200);
        }
        final ownerMatches = existing['ownerUid'] == identity.uid;
        final teacherMatches = existing['teacherEmail'] == identity.email;
        if (!ownerMatches && !teacherMatches) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        sessions.remove(sessionId);
        return http.Response('null', 200);
      }

      if (request.method == 'PUT') {
        final decoded = jsonDecode(request.body);
        if (decoded is! Map<String, dynamic>) {
          return http.Response('{"error":"Invalid payload"}', 400);
        }
        // Create rule: !data.exists() && (!hasChild('ownerUid') || ownerUid == auth.uid)
        // && (!hasChild('accessToken') || teacherEmail == auth.token.email)
        if (existing != null) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        if (decoded.containsKey('ownerUid') &&
            decoded['ownerUid'] != identity.uid) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        if (decoded.containsKey('accessToken') &&
            decoded['teacherEmail'] != identity.email) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        sessions[sessionId] = Map<String, dynamic>.from(decoded);
        return _jsonResponse(sessions[sessionId], 200);
      }

      if (request.method == 'PATCH') {
        final decoded = jsonDecode(request.body);
        if (decoded is! Map<String, dynamic>) {
          return http.Response('{"error":"Invalid payload"}', 400);
        }
        if (existing == null) {
          if (decoded.containsKey('ownerUid') &&
              decoded['ownerUid'] != identity.uid) {
            return http.Response('{"error":"Permission denied"}', 401);
          }
          if (decoded.containsKey('accessToken') &&
              decoded['teacherEmail'] != identity.email) {
            return http.Response('{"error":"Permission denied"}', 401);
          }
          sessions[sessionId] = Map<String, dynamic>.from(decoded);
          return _jsonResponse(sessions[sessionId], 200);
        }
        // waiting -> approved|rejected preserving ownerUid
        final merged = <String, dynamic>{...existing, ...decoded};
        final prevStatus = existing['status'];
        final nextStatus = merged['status'];
        final ownerPreserved = !existing.containsKey('ownerUid') ||
            merged['ownerUid'] == existing['ownerUid'];
        final tokenOk = !merged.containsKey('accessToken') ||
            merged['teacherEmail'] == identity.email;
        if (prevStatus != 'waiting' ||
            (nextStatus != 'approved' && nextStatus != 'rejected') ||
            !ownerPreserved ||
            !tokenOk) {
          return http.Response('{"error":"Permission denied"}', 401);
        }
        sessions[sessionId] = merged;
        return _jsonResponse(merged, 200);
      }

      return http.Response('{"error":"Method not allowed"}', 405);
    });
  }
}

http.Response _jsonResponse(Object? body, int statusCode) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();

  group('RTDB passkey/sessions ownerUid & teacherEmail access guard (BDK-R2-02)', () {
    test('database.rules.json restricts passkey/sessions read/delete to ownerUid or teacherEmail and guards accessToken writes', () {
      final raw = File('${repoRoot.path}/database.rules.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rules = decoded['rules'] as Map<String, dynamic>;
      final passkey = rules['passkey'] as Map<String, dynamic>;
      final sessions = passkey['sessions'] as Map<String, dynamic>;
      final sessionRule = sessions[r'$session_id'] as Map<String, dynamic>;

      final readRule = sessionRule['.read'] as String;
      final writeRule = sessionRule['.write'] as String;

      expect(readRule, isNot('auth != null'));
      expect(readRule, contains("data.child('ownerUid').val() == auth.uid"));
      expect(readRule, contains("data.child('teacherEmail').val() == auth.token.email"));

      expect(writeRule, contains("data.child('ownerUid').val() == auth.uid"));
      expect(writeRule, contains("newData.child('ownerUid').val() == auth.uid"));
      expect(writeRule, contains("newData.child('ownerUid').val() == data.child('ownerUid').val()"));
      expect(writeRule, contains("newData.hasChild('accessToken')"));
      expect(writeRule, contains("newData.child('teacherEmail').val() == auth.token.email"));

      final ownerUidRule = sessionRule['ownerUid'] as Map<String, dynamic>?;
      expect(ownerUidRule, isNotNull);
      expect(ownerUidRule!['.validate'], contains('newData.isString()'));
    });

    test('bodock_module_manager.dart attaches ownerUid on passkey session creation PUT', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      ).readAsStringSync();

      expect(src, contains("if (ownerUid.isNotEmpty) 'ownerUid': ownerUid,"));
    });

    test('hosting/clouddock/connect/index.html uses PATCH in writeRtdbSession to preserve ownerUid', () {
      final html = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();

      expect(
        RegExp(r'async function writeRtdbSession\(targetKey, payload\)[\s\S]*?method:\s*"PATCH"')
            .hasMatch(html),
        isTrue,
      );
    });
  });

  group('CloudDock OTP waiting node ownerUid & rotation lifecycle (BDK-R3-01)', () {
    const classroomUid = 'classroom_uid_203';
    const classroomEmail = 'class-2-3@yangdong.bodock.local';
    const classroomToken = 'tok_classroom_203';
    const teacherUid = 'teacher_uid_01';
    const teacherEmail = 'teacher@yangdong.es.kr';
    const teacherToken = 'tok_teacher_01';

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    Future<BodockModuleManager> createClassroomManager() async {
      final manager = BodockModuleManager();
      await manager.initialize();
      await manager.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: 'yangdong_ms',
        grade: 2,
        classNo: 3,
      );
      manager.setClassroomAuthIdToken(
        classroomToken,
        session: BodockClassroomAuthSession(
          uid: classroomUid,
          idToken: classroomToken,
          refreshToken: 'ref_classroom_203',
          email: classroomEmail,
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        ),
      );
      return manager;
    }

    test('OTP waiting PUT includes ownerUid so classroom GET/DELETE passes and burns accessToken after teacher PATCH', () async {
      final sim = _PasskeySessionsRtdbSim(
        tokens: const <String, _FakeAuthIdentity>{
          classroomToken: _FakeAuthIdentity(uid: classroomUid, email: classroomEmail),
          teacherToken: _FakeAuthIdentity(uid: teacherUid, email: teacherEmail),
        },
      );

      await http.runWithClient(() async {
        final manager = await createClassroomManager();
        addTearDown(manager.dispose);

        await manager.ensureCloudSessionStarted();

        final otp = manager.cloudOtp;
        expect(otp, isNotNull);
        expect(RegExp(r'^\d{6}$').hasMatch(otp!), isTrue);

        final otpKey = BodockModuleManager.buildCloudOtpSessionKey(otp);
        expect(manager.cloudOtpSessionKeyForTest, otpKey);

        // 1) Classroom app pre-created the waiting node with ownerUid.
        final waitingNode = sim.sessions[otpKey];
        expect(waitingNode, isNotNull);
        expect(waitingNode!['status'], 'waiting');
        expect(waitingNode['ownerUid'], classroomUid);

        // 2) Teacher connect/index.html approves via PATCH (preserves ownerUid).
        const accessToken = 'ya29.teacher_drive_access_token_live';
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final proof = BodockModuleManager.computePasskeyProof(
          sessionId: otpKey,
          challenge: otp,
          accessToken: accessToken,
        );
        final teacherPatchResp = await http.patch(
          Uri.parse(
            'https://test.firebaseio.com/passkey/sessions/$otpKey.json?auth=$teacherToken',
          ),
          headers: const <String, String>{'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            'status': 'approved',
            'teacherEmail': teacherEmail,
            'teacherName': '김선생',
            'accessToken': accessToken,
            'schoolId': 'yangdong_ms',
            'proof': proof,
            'expiresAt': nowMs + 120000,
            'timestamp': nowMs,
          }),
        );
        expect(teacherPatchResp.statusCode, 200);
        expect(sim.sessions[otpKey]?['ownerUid'], classroomUid);
        expect(sim.sessions[otpKey]?['accessToken'], accessToken);

        // 3) Classroom app authenticates OTP -> GET succeeds & DELETE burns accessToken.
        final ok = await manager.authenticateCloudOtp(otp);
        await Future<void>.delayed(Duration.zero);

        expect(ok, isTrue);
        expect(manager.cloudConnected, isTrue);
        expect(manager.cloudOtpSessionKeyForTest, isNull);
        expect(sim.sessions.containsKey(otpKey), isFalse);
        expect(sim.requestLog, contains('PUT $otpKey'));
        expect(sim.requestLog, contains('GET $otpKey'));
        expect(sim.requestLog, contains('DELETE $otpKey'));
      }, sim.createClient);
    });

    test('OTP node without ownerUid is rejected (401) by RTDB rules when classroom reads', () async {
      final sim = _PasskeySessionsRtdbSim(
        tokens: const <String, _FakeAuthIdentity>{
          classroomToken: _FakeAuthIdentity(uid: classroomUid, email: classroomEmail),
          teacherToken: _FakeAuthIdentity(uid: teacherUid, email: teacherEmail),
        },
      );

      await http.runWithClient(() async {
        final manager = await createClassroomManager();
        addTearDown(manager.dispose);

        const unownedOtp = '123456';
        final otpKey = BodockModuleManager.buildCloudOtpSessionKey(unownedOtp);
        const accessToken = 'ya29.leaked_if_unowned';
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final proof = BodockModuleManager.computePasskeyProof(
          sessionId: otpKey,
          challenge: unownedOtp,
          accessToken: accessToken,
        );

        // Teacher creates OTP node directly without classroom pre-PUT (no ownerUid).
        final resp = await http.patch(
          Uri.parse(
            'https://test.firebaseio.com/passkey/sessions/$otpKey.json?auth=$teacherToken',
          ),
          body: jsonEncode(<String, dynamic>{
            'status': 'approved',
            'teacherEmail': teacherEmail,
            'accessToken': accessToken,
            'schoolId': 'yangdong_ms',
            'proof': proof,
            'expiresAt': nowMs + 120000,
            'timestamp': nowMs,
          }),
        );
        expect(resp.statusCode, 200);

        final ok = await manager.authenticateCloudOtp(unownedOtp);
        expect(ok, isFalse);
        expect(manager.cloudConnected, isFalse);
      }, sim.createClient);
    });

    test('rotating OTP deletes previous otp_h_* key, registers new waiting node with ownerUid, and cleans up on dispose', () async {
      final sim = _PasskeySessionsRtdbSim(
        tokens: const <String, _FakeAuthIdentity>{
          classroomToken: _FakeAuthIdentity(uid: classroomUid, email: classroomEmail),
        },
      );

      await http.runWithClient(() async {
        final manager = await createClassroomManager();

        const firstOtp = '111222';
        const secondOtp = '333444';
        final firstKey = BodockModuleManager.buildCloudOtpSessionKey(firstOtp);
        final secondKey = BodockModuleManager.buildCloudOtpSessionKey(secondOtp);

        expect(await manager.syncCloudOtpWaitingSessionForTest(firstOtp), isTrue);
        expect(sim.sessions[firstKey]?['status'], 'waiting');
        expect(sim.sessions[firstKey]?['ownerUid'], classroomUid);

        // Rotate to next minute's OTP -> previous key must be deleted, new key created.
        expect(await manager.syncCloudOtpWaitingSessionForTest(secondOtp), isTrue);
        await Future<void>.delayed(Duration.zero);

        expect(sim.sessions.containsKey(firstKey), isFalse);
        expect(sim.requestLog, contains('DELETE $firstKey'));
        expect(sim.sessions[secondKey]?['status'], 'waiting');
        expect(sim.sessions[secondKey]?['ownerUid'], classroomUid);
        expect(manager.cloudOtpSessionKeyForTest, secondKey);

        // Verify waiting node string fields obey RTDB .validate max lengths.
        expect((sim.sessions[secondKey]?['school'] as String).length, lessThanOrEqualTo(80));
        expect((sim.sessions[secondKey]?['schoolId'] as String).length, lessThanOrEqualTo(48));
        expect((sim.sessions[secondKey]?['room'] as String).length, lessThanOrEqualTo(32));

        // Dispose cleans up the active OTP waiting node as well.
        manager.dispose();
        await Future<void>.delayed(Duration.zero);
        expect(sim.sessions.containsKey(secondKey), isFalse);
        expect(sim.requestLog, contains('DELETE $secondKey'));
      }, sim.createClient);
    });
  });
}
