import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object? body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  group('R62 — ClassSessionBanner 공개 조회(fetchPublicSession) 계약', () {
    test('무인증 GET 으로 meta·active_question 만 읽고 ?auth= 를 붙이지 않는다', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        final path = req.url.path;
        if (path.endsWith('/class_sessions/7081508/2-3/meta.json')) {
          return _json(<String, dynamic>{
            'sessionId': 'sess_1',
            'schoolCode': '7081508',
            'classKey': '2-3',
            'joinCode': '482913',
            'title': '2학년 3반 수학 퀴즈',
            'status': 'active',
            'createdAt': nowMs,
            'updatedAt': nowMs,
            'expiresAt': nowMs + 4 * 60 * 60 * 1000,
            'teacherUid': 'teacher-uid-1',
          });
        }
        if (path.endsWith('/class_sessions/7081508/2-3/active_question.json')) {
          return _json(<String, dynamic>{
            'id': 'q_1',
            'type': 'ox',
            'question': '피타고라스 정리는 직각삼각형에서 성립한다?',
            'options': <String>['O', 'X'],
            'updatedAt': nowMs,
          });
        }
        return http.Response('null', 200);
      });
      final service = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      addTearDown(service.dispose);

      final snapshot = await service.fetchPublicSession('7081508', '2-3');

      expect(snapshot, isNotNull);
      expect(snapshot!.isActive, isTrue);
      expect(snapshot.joinCode, '482913');
      expect(snapshot.title, '2학년 3반 수학 퀴즈');
      expect(snapshot.joinUrl, BodockDomains.studentJoinUrl('482913'));
      expect(snapshot.prompt.type, BodockClassSessionPromptType.ox);
      expect(snapshot.prompt.question, '피타고라스 정리는 직각삼각형에서 성립한다?');
      expect(snapshot.participants, isEmpty);
      expect(snapshot.responses, isEmpty);

      // 정확히 공개 노드 2개만, GET 으로, auth 쿼리 없이 요청한다.
      expect(requests, hasLength(2));
      expect(requests.every((r) => r.method == 'GET'), isTrue);
      expect(
        requests.map((r) => r.url.path).toList(),
        <String>[
          '/class_sessions/7081508/2-3/meta.json',
          '/class_sessions/7081508/2-3/active_question.json',
        ],
      );
      for (final req in requests) {
        expect(req.url.queryParameters.containsKey('auth'), isFalse);
        expect(req.headers.containsKey('authorization'), isFalse);
      }
    });

    test('종료된 세션(status=ended)은 meta 만 읽고 null 을 돌려준다', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return _json(<String, dynamic>{
          'sessionId': 'sess_1',
          'schoolCode': '7081508',
          'classKey': '2-3',
          'joinCode': '482913',
          'title': '실시간 학급 참여',
          'status': 'ended',
          'createdAt': nowMs,
          'updatedAt': nowMs,
          'expiresAt': nowMs + 4 * 60 * 60 * 1000,
        });
      });
      final service = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      addTearDown(service.dispose);

      final snapshot = await service.fetchPublicSession('7081508', '2-3');

      expect(snapshot, isNull);
      expect(requests, hasLength(1));
      expect(requests.single.url.path, '/class_sessions/7081508/2-3/meta.json');
      expect(requests.single.url.queryParameters.containsKey('auth'), isFalse);
    });

    test('만료된 세션(expiresAt < now)은 null 을 돌려준다', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return _json(<String, dynamic>{
          'sessionId': 'sess_1',
          'schoolCode': '7081508',
          'classKey': '2-3',
          'joinCode': '482913',
          'title': '실시간 학급 참여',
          'status': 'active',
          'createdAt': nowMs - 10000,
          'updatedAt': nowMs - 10000,
          'expiresAt': nowMs - 1,
        });
      });
      final service = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      addTearDown(service.dispose);

      final snapshot = await service.fetchPublicSession('7081508', '2-3');

      expect(snapshot, isNull);
      expect(requests, hasLength(1));
    });
  });

  group('R62 — ClassSessionPanel 이 호출하는 서비스 계약(교사 토큰·teacherUid)', () {
    test('createSession·regenerateCode·updatePrompt·resetResponses·endSession·fetchSession 은 모두 ?auth= 와 teacherUid 를 싣는다',
        () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('null', 200);
      });
      final service = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      addTearDown(service.dispose);

      const token = 'teacher-id-token';
      const uid = 'teacher-uid-1';

      final created = await service.createSession(
        schoolCode: '7081508',
        classKey: '2-3',
        title: '2학년 3반 수학 퀴즈',
        promptType: BodockClassSessionPromptType.ox,
        question: '준비가 되었으면 O를 눌러 주세요!',
        authToken: token,
        teacherUid: uid,
        preferredJoinCode: '482913',
      );
      expect(created.joinCode, '482913');
      expect(requests, hasLength(3));
      for (final req in requests) {
        expect(req.url.queryParameters['auth'], token);
      }
      expect(requests[0].method, 'GET');
      expect(requests[0].url.path, '/class_sessions/7081508/2-3/meta/joinCode.json');
      expect(requests[1].method, 'PUT');
      expect(requests[1].url.path, '/class_sessions/7081508/2-3.json');
      final sessionBody =
          jsonDecode(requests[1].body) as Map<String, dynamic>;
      expect((sessionBody['meta'] as Map)['teacherUid'], uid);
      expect(requests[2].method, 'PUT');
      expect(requests[2].url.path, '/class_session_codes/482913.json');
      final codeBody = jsonDecode(requests[2].body) as Map<String, dynamic>;
      expect(codeBody['teacherUid'], uid);
      expect(codeBody['status'], 'active');

      requests.clear();
      final regenerated = await service.regenerateCode(
        session: created,
        authToken: token,
        teacherUid: uid,
        nextJoinCode: '731502',
      );
      expect(regenerated.joinCode, '731502');
      expect(requests, hasLength(3));
      for (final req in requests) {
        expect(req.url.queryParameters['auth'], token);
      }
      expect(requests[0].method, 'PUT');
      expect(requests[0].url.path, '/class_session_codes/731502.json');
      expect(requests[1].method, 'PATCH');
      expect(requests[1].url.path, '/class_sessions/7081508/2-3/meta.json');
      expect(requests[2].method, 'DELETE');
      expect(requests[2].url.path, '/class_session_codes/482913.json');

      requests.clear();
      await service.updatePrompt(
        session: regenerated,
        type: BodockClassSessionPromptType.choice,
        question: '다음 중 소수는?',
        options: const <String>['2', '4', '6', '9'],
        clearResponses: true,
        authToken: token,
      );
      expect(requests, hasLength(3));
      for (final req in requests) {
        expect(req.url.queryParameters['auth'], token);
      }
      expect(requests[0].method, 'PUT');
      expect(requests[0].url.path, '/class_sessions/7081508/2-3/active_question.json');
      final promptBody = jsonDecode(requests[0].body) as Map<String, dynamic>;
      expect(promptBody['type'], 'choice');
      expect(promptBody['question'], '다음 중 소수는?');
      expect(promptBody['options'], <String>['2', '4', '6', '9']);
      expect(requests[1].method, 'PATCH');
      expect(requests[2].method, 'DELETE');
      expect(requests[2].url.path, '/class_sessions/7081508/2-3/responses.json');

      requests.clear();
      await service.resetResponses(
        schoolCode: '7081508',
        classKey: '2-3',
        authToken: token,
      );
      expect(requests, hasLength(1));
      expect(requests.single.method, 'DELETE');
      expect(requests.single.url.path, '/class_sessions/7081508/2-3/responses.json');
      expect(requests.single.url.queryParameters['auth'], token);

      requests.clear();
      final ended = await service.endSession(
        session: regenerated,
        authToken: token,
      );
      expect(ended.status, 'ended');
      expect(requests, hasLength(2));
      for (final req in requests) {
        expect(req.url.queryParameters['auth'], token);
      }
      expect(requests[0].method, 'PATCH');
      final endBody = jsonDecode(requests[0].body) as Map<String, dynamic>;
      expect(endBody['status'], 'ended');
      expect(requests[1].method, 'DELETE');
      expect(requests[1].url.path, '/class_session_codes/731502.json');

      requests.clear();
      await service.fetchSession('7081508', '2-3', authToken: token);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/class_sessions/7081508/2-3.json');
      expect(requests.single.url.queryParameters['auth'], token);
    });
  });
}
