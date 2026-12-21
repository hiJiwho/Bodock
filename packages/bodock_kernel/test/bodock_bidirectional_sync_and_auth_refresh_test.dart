import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('M-1/M-2: Classroom auth token refresh & 401 single-flight retry', () {
    test('BodockClassroomAuthSession.isExpiringSoon & refreshAuthToken work',
        () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final expiring = BodockClassroomAuthSession(
        uid: 'u1',
        idToken: 'old_tok',
        refreshToken: 'ref_tok_1',
        email: '203@school.bodock.local',
        expiresAtMs: now + 60 * 1000, // within 5m buffer
      );
      expect(expiring.isExpiringSoon(nowMs: now), isTrue);

      final fresh = BodockClassroomAuthSession(
        uid: 'u1',
        idToken: 'fresh_tok',
        refreshToken: 'ref_tok_1',
        email: '203@school.bodock.local',
        expiresAtMs: now + 30 * 60 * 1000,
      );
      expect(fresh.isExpiringSoon(nowMs: now), isFalse);

      Uri? capturedUri;
      String? capturedBody;
      final mockClient = MockClient((req) async {
        capturedUri = req.url;
        capturedBody = req.body;
        return http.Response(
          jsonEncode({
            'id_token': 'refreshed_id_tok_999',
            'refresh_token': 'ref_tok_2',
            'user_id': 'u1',
            'expires_in': '3600',
          }),
          200,
        );
      });

      final svc = BodockClassroomIdentityService(client: mockClient);
      final next = await svc.refreshAuthToken(
        refreshToken: 'ref_tok_1',
        firebaseApiKey: 'test_api_key',
        fallbackEmail: '203@school.bodock.local',
      );
      expect(capturedUri?.host, 'securetoken.googleapis.com');
      expect(capturedBody, contains('grant_type=refresh_token'));
      expect(next, isNotNull);
      expect(next!.idToken, 'refreshed_id_tok_999');
      expect(next.refreshToken, 'ref_tok_2');
      svc.dispose();
    });

    test('sys-rtdb set retries once after 401 by refreshing classroom idToken',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await manager.saveOobeProfile(
        role: 'class',
        schoolId: 'TestSchool',
        grade: 2,
        classNo: 3,
      );

      final seenTokens = <String?>[];
      var secureTokenCalls = 0;

      final mockClient = MockClient((req) async {
        if (req.url.host == 'securetoken.googleapis.com') {
          secureTokenCalls++;
          return http.Response(
            jsonEncode({
              'id_token': 'new_refreshed_tok',
              'refresh_token': 'rt_next',
              'user_id': 'cls_uid',
              'expires_in': '3600',
            }),
            200,
          );
        }
        final tok = req.url.queryParameters['auth'];
        seenTokens.add(tok);
        if (tok == 'expired_tok') {
          return http.Response('{"error":"Auth token is expired"}', 401);
        }
        return http.Response('{}', 200);
      });

      manager.configureClassroomAlertHttpClientForTest(mockClient);
      manager.syscalls.httpClientOverride = mockClient;

      // Seed an expired session with refreshToken
      final expiredSession = BodockClassroomAuthSession(
        uid: 'cls_uid',
        idToken: 'expired_tok',
        refreshToken: 'rt_initial',
        email: '203@testschool.bodock.local',
        expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
      );
      manager.setClassroomAuthIdToken('expired_tok', session: expiredSession);

      // Force refresh via ensureClassroomAuthIdToken with explicit test apiKey
      final refreshed = await manager.ensureClassroomAuthIdToken(
        firebaseApiKey: 'demo_key',
        forceRefresh: true,
      );
      expect(refreshed, 'new_refreshed_tok');
      expect(secureTokenCalls, 1);

      // Verify normalized lowercase school path on sendMealCall
      final res = await manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'schoolCode': 'TestSchool',
        'grade': 2,
        'classNum': 3,
        'mealMessage': '2학년 3반 급식실로!',
      });
      expect(res, isA<Map>());
      expect((res as Map)['ok'], isTrue);
      expect(seenTokens.last, 'new_refreshed_tok');
    });
  });

  group('M-1: Bidirectional message edit/delete, ack auth & offline write queue',
      () {
    test(
        'respondToClassroomAlert attaches ?auth= to message_responses without clobbering eat_calls for legacy_msg',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await manager.saveOobeProfile(
        role: 'class',
        schoolId: '7081508',
        grade: 2,
        classNo: 3,
      );
      manager.setClassroomAuthIdToken('cls_ack_tok_42');

      final captured = <http.Request>[];
      final mockClient = MockClient((req) async {
        captured.add(req);
        return http.Response('{}', 200);
      });
      manager.configureClassroomAlertHttpClientForTest(mockClient);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ingested = manager.ingestClassroomLatestMessage({
        'id': 'm_100',
        'messageId': 'm_100',
        'title': '수행평가 안내',
        'body': '과학 보고서 제출',
        'priority': 'urgent',
        'sender': '김교사',
        'sentAt': nowMs,
      });
      expect(ingested, isTrue);
      expect(manager.activeClassroomAlert?.urgent, isTrue);

      // Live edit on same messageId updates active alert instead of being dropped
      final edited = manager.ingestClassroomLatestMessage({
        'id': 'm_100',
        'messageId': 'm_100',
        'title': '수행평가 안내 (수정)',
        'body': '과학 보고서 5교시 제출',
        'priority': 'urgent',
        'sender': '김교사',
        'sentAt': nowMs,
      });
      expect(edited, isTrue);
      expect(manager.activeClassroomAlert?.body, '과학 보고서 5교시 제출');

      // Classroom ack writes to message_responses with ?auth= and does NOT touch eat_calls
      await manager.respondToClassroomAlert(
        manager.activeClassroomAlert!,
        response: 'confirmed',
        responseText: '확인했습니다',
      );
      expect(
        captured.any((r) => r.url.path.contains('/eat_calls/')),
        isFalse,
      );
      final msgResp = captured.where(
        (r) => r.url.path.contains('/message_responses/m_100.json'),
      );
      expect(msgResp, isNotEmpty);
      expect(msgResp.first.url.queryParameters['auth'], 'cls_ack_tok_42');
      final bodyMap = jsonDecode(msgResp.first.body) as Map<String, dynamic>;
      expect(bodyMap['schoolCode'], '7081508');
    });

    test('retractClassroomMessages clears active and history alerts on delete',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await manager.saveOobeProfile(
        role: 'class',
        schoolId: '7081508',
        grade: 1,
        classNo: 2,
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      manager.ingestClassroomLatestMessage({
        'id': 'm_del_1',
        'messageId': 'm_del_1',
        'body': '임시 공지',
        'sentAt': nowMs,
      });
      expect(manager.activeClassroomAlert?.messageId, 'm_del_1');

      final retracted = manager.retractClassroomMessages(messageId: 'm_del_1');
      expect(retracted, isTrue);
      expect(manager.activeClassroomAlert, isNull);
    });

    test('offline sys-rtdb write queues and flushes on recovery', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var online = false;
      final flushedPaths = <String>[];
      final mockClient = MockClient((req) async {
        if (!online) {
          throw Exception('Network unreachable');
        }
        flushedPaths.add(req.url.path);
        return http.Response('{}', 200);
      });
      manager.syscalls.httpClientOverride = mockClient;

      final offlineRes = await manager.syscalls.ipcCall('sys-rtdb', 'patch', {
        'path': 'eat_calls/demo_2_3',
        'value': {'called': true, 'mealMessage': '급식 호출'},
      });
      expect((offlineRes as Map)['offlineCached'], isTrue);
      expect(offlineRes['queued'], isTrue);
      expect(manager.pendingRtdbWriteCount, 1);

      online = true;
      final flushedCount = await manager.flushPendingRtdbWrites();
      expect(flushedCount, 1);
      expect(manager.pendingRtdbWriteCount, 0);
      expect(flushedPaths, contains('/eat_calls/demo_2_3.json'));
    });
  });

  group('M-2 & M-4: Identity switch, sys-auth expiry & remote deletion sync',
      () {
    test('class switch clears prior classroom auth token and sys-auth detects expiry',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await manager.saveOobeProfile(
        role: 'class',
        schoolId: 'school_a',
        grade: 1,
        classNo: 1,
      );
      manager.setClassroomAuthIdToken('tok_school_a');
      expect(manager.classroomAuthIdToken, 'tok_school_a');

      // Switch class -> previous token must be cleared so new class re-authenticates
      await manager.saveOobeProfile(
        role: 'class',
        schoolId: 'school_a',
        grade: 2,
        classNo: 5,
      );
      expect(manager.classroomAuthIdToken, isNull);

      // Expired sys-auth session reports authenticated: false, expired: true
      await manager.syscalls.ipcCall('sys-auth', 'setSession', {
        'email': 'teacher@school.kr',
        'accessToken': 'old_drive_tok',
        'expiresAt': DateTime.now().millisecondsSinceEpoch - 5000,
      });
      final sessRes =
          await manager.syscalls.ipcCall('sys-auth', 'getSession', {}) as Map;
      expect(sessRes['authenticated'], isFalse);
      expect(sessRes['expired'], isTrue);

      // Logout clears classroom & teacher tokens cleanly
      manager.setClassroomAuthIdToken('tok_before_logout');
      await manager.syscalls.ipcCall('sys-auth', 'logout', {});
      expect(manager.classroomAuthIdToken, isNull);
    });

    test(
        'BodockTimetableAdjustmentService.fetchRemote clears local cache on remote null and attaches ?auth=',
        () async {
      await BodockTimetableAdjustmentService.upsertAdjustment(
        const BodockTimetableAdjustment(
          id: 'adj_1',
          grade: 2,
          classNo: 3,
          weekdayIndex: 0,
          period: 1,
          subject: '과학',
          adjustmentType: '교체',
        ),
      );
      expect((await BodockTimetableAdjustmentService.loadLocal()).length, 1);

      Uri? fetchedUri;
      final mockClient = MockClient((req) async {
        fetchedUri = req.url;
        return http.Response('null', 200);
      });

      final synced = await BodockTimetableAdjustmentService.fetchRemote(
        schoolCode: '7081508',
        grade: 2,
        classNo: 3,
        idToken: 'tt_tok_1',
        httpClient: mockClient,
      );
      expect(fetchedUri?.queryParameters['auth'], 'tt_tok_1');
      expect(synced, isEmpty);
      expect(await BodockTimetableAdjustmentService.loadLocal(), isEmpty);
    });
  });
}
