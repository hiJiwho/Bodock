// R63 (Track 92) — BodockClassSessionService G3 hardening regression canon.
//
// Reproduces the Track 87 SPEC §3 G3 gaps against the R62 tree and locks the
// minimal hardening patch:
//   BDK-R63-01  string clip to database.rules.json validate bounds
//               (title <= 120, option <= 60, promptId <= 64)
//   BDK-R63-02  6-digit join-code collision probe + retry (max 5 attempts)
//   BDK-R63-03  orphan rollback when class_session_codes / meta writes fail
//   BDK-R63-04  ended-session guard (`invalid_state`) on regenerateCode/updatePrompt
//   BDK-R63-05  abnormal input normalization (blank/duplicate/null options,
//               blank title fallback, invalid preferred code, participantId path)
//
// NOTE: this file intentionally uses only the public API that already exists
// in R62 so the same suite compiles and fails behaviorally on the BEFORE tree.
import 'dart:convert';
import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _school = '7081508';
const String _classKey = '2-3';
const String _token = 'teacher-id-token';
const String _uid = 'teacher-uid-1';
const int _nowMs = 1766280000000;

http.Response _json(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

BodockClassSessionSnapshot _snapshot({
  String status = 'active',
  String joinCode = '111111',
}) {
  return BodockClassSessionSnapshot(
    schoolCode: _school,
    classKey: _classKey,
    sessionId: 'sess_1',
    joinCode: joinCode,
    title: '테스트 세션',
    status: status,
    createdAt: 1000,
    updatedAt: 1000,
    expiresAt: 9000000000000,
    prompt: const BodockClassSessionPrompt(
      id: 'q_1',
      type: BodockClassSessionPromptType.ox,
      question: '질문',
      options: <String>['O', 'X'],
      updatedAt: 1000,
    ),
    participants: const <BodockClassSessionParticipant>[],
    responses: const <BodockClassSessionResponse>[],
  );
}

class _Recorder {
  final List<http.Request> requests = <http.Request>[];

  List<String> get ops => requests
      .map((r) => '${r.method} ${r.url.path}')
      .toList(growable: false);

  List<http.Request> byMethod(String method) => requests
      .where((r) => r.method == method)
      .toList(growable: false);

  Map<String, dynamic> bodyOf(http.Request req) =>
      jsonDecode(req.body) as Map<String, dynamic>;
}

BodockClassSessionService _service(
  MockClient client, {
  int seed = 7,
}) {
  return BodockClassSessionService(
    client: client,
    random: Random(seed),
    clock: () => DateTime.fromMillisecondsSinceEpoch(_nowMs),
  );
}

void main() {
  group('R63 BDK-R63-01 — 문자열 클립 (database.rules.json validate 정합)', () {
    test(
      'createSession: title 120자 · question 240자 · option 60자 클립 + 빈/중복 옵션 정규화',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          return _json(null);
        });
        final service = _service(client);
        addTearDown(service.dispose);

        final longOption = '다' * 80;
        final created = await service.createSession(
          schoolCode: _school,
          classKey: _classKey,
          title: '가' * 130,
          promptType: BodockClassSessionPromptType.choice,
          question: '나' * 300,
          options: <String>[
            longOption,
            '라' * 80,
            longOption, // 중복
            '',
            '   ', // 공백
            '1',
            '2',
            '3',
            '4',
            '5', // 6개 초과
          ],
          authToken: _token,
          teacherUid: _uid,
          preferredJoinCode: '482913',
        );

        expect(created.title, '가' * 120);
        expect(created.title.length, 120);
        expect(created.prompt.question, '나' * 240);
        expect(created.prompt.question.length, 240);
        expect(created.prompt.options, <String>[
          '다' * 60,
          '라' * 60,
          '1',
          '2',
          '3',
          '4',
        ]);

        final sessionPut = rec.requests.singleWhere(
          (r) =>
              r.method == 'PUT' &&
              r.url.path == '/class_sessions/$_school/$_classKey.json',
        );
        final body = rec.bodyOf(sessionPut);
        final meta = body['meta'] as Map<String, dynamic>;
        final question = body['active_question'] as Map<String, dynamic>;
        expect((meta['title'] as String).length, 120);
        expect((question['question'] as String).length, 240);
        final options = question['options'] as List<dynamic>;
        expect(options, hasLength(6));
        for (final opt in options) {
          expect((opt as String).length, lessThanOrEqualTo(60));
        }
      },
    );

    test(
      'updatePrompt: option 60자 클립 · 중복 제거 · 최대 6개 · 빈 옵션은 유형 기본값',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          return _json(null);
        });
        final service = _service(client);
        addTearDown(service.dispose);
        final snap = _snapshot();

        await service.updatePrompt(
          session: snap,
          type: BodockClassSessionPromptType.choice,
          question: '빈 옵션 테스트',
          options: const <String>['', '   '],
          clearResponses: false,
          authToken: _token,
        );
        var put = rec.requests.lastWhere(
          (r) => r.method == 'PUT' && r.url.path.endsWith('/active_question.json'),
        );
        expect(rec.bodyOf(put)['options'], <String>['1번', '2번', '3번', '4번']);

        rec.requests.clear();
        await service.updatePrompt(
          session: snap,
          type: BodockClassSessionPromptType.choice,
          question: '긴 옵션 테스트',
          options: <String>['x' * 70, 'x' * 70, 'y', 'z', 'w', 'v', 'u'],
          clearResponses: false,
          authToken: _token,
        );
        put = rec.requests.lastWhere(
          (r) => r.method == 'PUT' && r.url.path.endsWith('/active_question.json'),
        );
        expect(rec.bodyOf(put)['options'], <String>[
          'x' * 60,
          'y',
          'z',
          'w',
          'v',
          'u',
        ]);
      },
    );

    test('submitStudentResponse: promptId 64자 클립 (answer 200자 클립은 유지)', () async {
      final rec = _Recorder();
      final client = MockClient((req) async {
        rec.requests.add(req);
        return _json(null);
      });
      final service = _service(client);
      addTearDown(service.dispose);

      final response = await service.submitStudentResponse(
        schoolCode: _school,
        classKey: _classKey,
        participantId: 'st_1',
        nickname: '12번',
        promptId: 'p' * 80,
        answer: 'a' * 250,
      );

      expect(response.promptId, 'p' * 64);
      expect(response.promptId.length, 64);
      expect(response.answer.length, 200);
      final put = rec.requests.singleWhere((r) => r.method == 'PUT');
      final body = rec.bodyOf(put);
      expect(body['promptId'], 'p' * 64);
      expect(body['answer'], hasLength(200));
    });
  });

  group('R63 BDK-R63-02 — 6자리 코드 충돌 검사·재시도 (최대 5회)', () {
    test(
      'createSession: 자동 코드가 기존 class_session_codes 와 충돌하면 재시도해 빈 코드로 등록',
      () async {
        final rec = _Recorder();
        final occupied = <String>{};
        var probes = 0;
        final client = MockClient((req) async {
          rec.requests.add(req);
          final path = req.url.path;
          if (req.method == 'GET' && path.startsWith('/class_session_codes/')) {
            final code = path.split('/')[2].replaceAll('.json', '');
            probes++;
            if (probes <= 2) {
              occupied.add(code);
              return _json(<String, dynamic>{
                'schoolCode': '7000000',
                'classKey': '9-9',
                'sessionId': 'sess_other',
                'status': 'active',
                'updatedAt': 1,
              });
            }
          }
          return _json(null);
        });
        final service = _service(client, seed: 21);
        addTearDown(service.dispose);

        final created = await service.createSession(
          schoolCode: _school,
          classKey: _classKey,
          authToken: _token,
          teacherUid: _uid,
        );

        expect(probes, 3);
        expect(occupied, hasLength(2));
        expect(occupied.contains(created.joinCode), isFalse);
        expect(RegExp(r'^\d{6}$').hasMatch(created.joinCode), isTrue);

        final codePuts = rec.requests
            .where(
              (r) =>
                  r.method == 'PUT' &&
                  r.url.path.startsWith('/class_session_codes/'),
            )
            .toList(growable: false);
        expect(codePuts, hasLength(1));
        expect(
          codePuts.single.url.path,
          '/class_session_codes/${created.joinCode}.json',
        );

        // 충돌 조회는 공개 노드(.read:true) 무인증 GET 이어야 한다(만료 토큰 401 방지).
        final probeRequests = rec.requests
            .where(
              (r) =>
                  r.method == 'GET' &&
                  r.url.path.startsWith('/class_session_codes/'),
            )
            .toList(growable: false);
        expect(probeRequests, hasLength(3));
        for (final probe in probeRequests) {
          expect(probe.url.queryParameters.containsKey('auth'), isFalse);
        }
      },
    );

    test(
      'createSession: 코드 충돌이 5회 연속이면 StateError 를 던지고 아무 노드도 쓰지 않는다',
      () async {
        final rec = _Recorder();
        var probes = 0;
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'GET' &&
              req.url.path.startsWith('/class_session_codes/')) {
            probes++;
            return _json(<String, dynamic>{
              'status': 'active',
              'updatedAt': 1,
            });
          }
          return _json(null);
        });
        final service = _service(client, seed: 22);
        addTearDown(service.dispose);

        await expectLater(
          service.createSession(
            schoolCode: _school,
            classKey: _classKey,
            authToken: _token,
            teacherUid: _uid,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('join_code'),
            ),
          ),
        );

        expect(probes, 5);
        expect(
          rec.requests.where(
            (r) => r.method == 'PUT' || r.method == 'PATCH' || r.method == 'DELETE',
          ),
          isEmpty,
        );
      },
    );

    test(
      'createSession: 교사가 지정한 preferredJoinCode 는 충돌 조회 없이 그대로 사용(기존 3요청 계약 유지)',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          return _json(null);
        });
        final service = _service(client, seed: 23);
        addTearDown(service.dispose);

        final created = await service.createSession(
          schoolCode: _school,
          classKey: _classKey,
          authToken: _token,
          teacherUid: _uid,
          preferredJoinCode: '482913',
        );

        expect(created.joinCode, '482913');
        expect(rec.ops, <String>[
          'GET /class_sessions/$_school/$_classKey/meta/joinCode.json',
          'PUT /class_sessions/$_school/$_classKey.json',
          'PUT /class_session_codes/482913.json',
        ]);
      },
    );

    test(
      'regenerateCode: 자동 코드 충돌 시 재시도하고, 새 코드 등록→meta 갱신→옛 코드 삭제 순서를 지킨다',
      () async {
        final rec = _Recorder();
        final occupied = <String>{};
        var probes = 0;
        final client = MockClient((req) async {
          rec.requests.add(req);
          final path = req.url.path;
          if (req.method == 'GET' && path.startsWith('/class_session_codes/')) {
            final code = path.split('/')[2].replaceAll('.json', '');
            probes++;
            if (probes == 1) {
              occupied.add(code);
              return _json(<String, dynamic>{
                'status': 'active',
                'updatedAt': 1,
              });
            }
          }
          return _json(null);
        });
        final service = _service(client, seed: 24);
        addTearDown(service.dispose);

        final next = await service.regenerateCode(
          session: _snapshot(joinCode: '111111'),
          authToken: _token,
          teacherUid: _uid,
        );

        expect(probes, 2);
        expect(occupied, hasLength(1));
        expect(occupied.contains(next.joinCode), isFalse);
        expect(next.joinCode, isNot('111111'));
        expect(RegExp(r'^\d{6}$').hasMatch(next.joinCode), isTrue);
        expect(rec.ops, <String>[
          'GET /class_session_codes/${occupied.first}.json',
          'GET /class_session_codes/${next.joinCode}.json',
          'PUT /class_session_codes/${next.joinCode}.json',
          'PATCH /class_sessions/$_school/$_classKey/meta.json',
          'DELETE /class_session_codes/111111.json',
        ]);
      },
    );

    test(
      'regenerateCode: 코드 충돌이 5회 연속이면 StateError 를 던지고 아무것도 바꾸지 않는다',
      () async {
        final rec = _Recorder();
        var probes = 0;
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'GET' &&
              req.url.path.startsWith('/class_session_codes/')) {
            probes++;
            return _json(<String, dynamic>{
              'status': 'active',
              'updatedAt': 1,
            });
          }
          return _json(null);
        });
        final service = _service(client, seed: 25);
        addTearDown(service.dispose);

        await expectLater(
          service.regenerateCode(
            session: _snapshot(joinCode: '111111'),
            authToken: _token,
            teacherUid: _uid,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('join_code'),
            ),
          ),
        );

        expect(probes, 5);
        expect(
          rec.requests.where(
            (r) => r.method == 'PUT' || r.method == 'PATCH' || r.method == 'DELETE',
          ),
          isEmpty,
        );
      },
    );
  });

  group('R63 BDK-R63-03 — 고아 노드 롤백', () {
    test(
      'createSession: class_session_codes PUT 실패(403) 시 고아 class_sessions 노드를 DELETE 롤백하고 원래 오류 전파',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'PUT' &&
              req.url.path.startsWith('/class_session_codes/')) {
            return _json(<String, dynamic>{'error': 'Permission denied'}, 403);
          }
          return _json(null);
        });
        final service = _service(client, seed: 31);
        addTearDown(service.dispose);

        await expectLater(
          service.createSession(
            schoolCode: _school,
            classKey: _classKey,
            authToken: _token,
            teacherUid: _uid,
            preferredJoinCode: '482913',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('403'),
            ),
          ),
        );

        expect(rec.ops, <String>[
          'GET /class_sessions/$_school/$_classKey/meta/joinCode.json',
          'PUT /class_sessions/$_school/$_classKey.json',
          'PUT /class_session_codes/482913.json',
          'DELETE /class_sessions/$_school/$_classKey.json',
        ]);
        expect(rec.requests.last.url.queryParameters['auth'], _token);
      },
    );

    test(
      'createSession: 롤백 DELETE 도 실패하면 원래 PUT 403 오류를 그대로 전파',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'PUT' &&
              req.url.path.startsWith('/class_session_codes/')) {
            return _json(<String, dynamic>{'error': 'Permission denied'}, 403);
          }
          if (req.method == 'DELETE' &&
              req.url.path.startsWith('/class_sessions/')) {
            return _json(<String, dynamic>{'error': 'server error'}, 500);
          }
          return _json(null);
        });
        final service = _service(client, seed: 32);
        addTearDown(service.dispose);

        await expectLater(
          service.createSession(
            schoolCode: _school,
            classKey: _classKey,
            authToken: _token,
            teacherUid: _uid,
            preferredJoinCode: '482913',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('403'), isNot(contains('500'))),
            ),
          ),
        );

        expect(rec.ops.last, 'DELETE /class_sessions/$_school/$_classKey.json');
      },
    );

    test(
      'regenerateCode: meta PATCH 실패 시 새 코드 노드를 DELETE 롤백하고 옛 코드는 유지, 원래 오류 전파',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'PATCH' && req.url.path.endsWith('/meta.json')) {
            return _json(<String, dynamic>{'error': 'Permission denied'}, 403);
          }
          return _json(null);
        });
        final service = _service(client, seed: 33);
        addTearDown(service.dispose);

        await expectLater(
          service.regenerateCode(
            session: _snapshot(joinCode: '111111'),
            authToken: _token,
            teacherUid: _uid,
            nextJoinCode: '222222',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('403'),
            ),
          ),
        );

        expect(rec.ops, <String>[
          'PUT /class_session_codes/222222.json',
          'PATCH /class_sessions/$_school/$_classKey/meta.json',
          'DELETE /class_session_codes/222222.json',
        ]);
        expect(
          rec.ops.contains('DELETE /class_session_codes/111111.json'),
          isFalse,
        );
      },
    );

    test(
      'regenerateCode: 롤백 DELETE 도 실패하면 원래 PATCH 403 오류를 그대로 전파',
      () async {
        final rec = _Recorder();
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'PATCH' && req.url.path.endsWith('/meta.json')) {
            return _json(<String, dynamic>{'error': 'Permission denied'}, 403);
          }
          if (req.method == 'DELETE' &&
              req.url.path == '/class_session_codes/222222.json') {
            return _json(<String, dynamic>{'error': 'server error'}, 500);
          }
          return _json(null);
        });
        final service = _service(client, seed: 34);
        addTearDown(service.dispose);

        await expectLater(
          service.regenerateCode(
            session: _snapshot(joinCode: '111111'),
            authToken: _token,
            teacherUid: _uid,
            nextJoinCode: '222222',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('403'), isNot(contains('500'))),
            ),
          ),
        );

        expect(rec.ops.last, 'DELETE /class_session_codes/222222.json');
      },
    );
  });

  group('R63 BDK-R63-04 — 종료 상태 가드 (invalid_state)', () {
    test('regenerateCode: ended 세션은 invalid_state 로 즉시 차단하고 HTTP 요청 0건', () async {
      final rec = _Recorder();
      final client = MockClient((req) async {
        rec.requests.add(req);
        return _json(null);
      });
      final service = _service(client, seed: 41);
      addTearDown(service.dispose);

      await expectLater(
        service.regenerateCode(
          session: _snapshot(status: 'ended', joinCode: '111111'),
          authToken: _token,
          teacherUid: _uid,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('invalid_state'),
          ),
        ),
      );

      expect(rec.requests, isEmpty);
    });

    test('updatePrompt: ended 세션은 invalid_state 로 즉시 차단하고 HTTP 요청 0건', () async {
      final rec = _Recorder();
      final client = MockClient((req) async {
        rec.requests.add(req);
        return _json(null);
      });
      final service = _service(client, seed: 42);
      addTearDown(service.dispose);

      await expectLater(
        service.updatePrompt(
          session: _snapshot(status: 'ended', joinCode: '111111'),
          type: BodockClassSessionPromptType.ox,
          question: '종료된 세션 질문',
          authToken: _token,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('invalid_state'),
          ),
        ),
      );

      expect(rec.requests, isEmpty);
    });
  });

  group('R63 BDK-R63-05 — 비정상 입력 안전 정규화', () {
    test(
      '빈 제목은 기본 제목으로, 빈 옵션은 유형 기본값으로, 잘못된 preferredJoinCode 는 자동 코드로 정규화',
      () async {
        final rec = _Recorder();
        var codeProbes = 0;
        final client = MockClient((req) async {
          rec.requests.add(req);
          if (req.method == 'GET' &&
              req.url.path.startsWith('/class_session_codes/')) {
            codeProbes++;
          }
          return _json(null);
        });
        final service = _service(client, seed: 51);
        addTearDown(service.dispose);

        final created = await service.createSession(
          schoolCode: _school,
          classKey: _classKey,
          title: '   ',
          promptType: BodockClassSessionPromptType.ox,
          options: const <String>['', '   '],
          preferredJoinCode: '12ab34',
          authToken: _token,
          teacherUid: '  $_uid  ',
        );

        expect(created.title, '실시간 학급 참여');
        expect(created.prompt.options, <String>['O', 'X']);
        expect(RegExp(r'^\d{6}$').hasMatch(created.joinCode), isTrue);
        expect(created.joinCode, isNot('12ab34'));
        expect(codeProbes, 1);

        final sessionPut = rec.requests.singleWhere(
          (r) =>
              r.method == 'PUT' &&
              r.url.path == '/class_sessions/$_school/$_classKey.json',
        );
        final body = rec.bodyOf(sessionPut);
        expect((body['meta'] as Map)['teacherUid'], _uid);
        expect((body['meta'] as Map)['joinCode'], created.joinCode);
        expect((body['active_question'] as Map)['options'], <String>['O', 'X']);
        final codePut = rec.requests.singleWhere(
          (r) =>
              r.method == 'PUT' &&
              r.url.path.startsWith('/class_session_codes/'),
        );
        expect(
          codePut.url.path,
          '/class_session_codes/${created.joinCode}.json',
        );
      },
    );

    test('resetResponses: 손든 참가자의 participantId 를 경로 세그먼트로 살균해 PATCH 한다', () async {
      final rec = _Recorder();
      final client = MockClient((req) async {
        rec.requests.add(req);
        return _json(null);
      });
      final service = _service(client, seed: 52);
      addTearDown(service.dispose);

      await service.resetResponses(
        schoolCode: _school,
        classKey: _classKey,
        participants: const <BodockClassSessionParticipant>[
          BodockClassSessionParticipant(
            participantId: 'bad/id',
            nickname: '1번',
            joinedAt: 1,
            handRaised: true,
            handRaisedAt: 2,
          ),
          BodockClassSessionParticipant(
            participantId: 'ok_2',
            nickname: '2번',
            joinedAt: 2,
          ),
        ],
        authToken: _token,
      );

      expect(rec.ops, <String>[
        'DELETE /class_sessions/$_school/$_classKey/responses.json',
        'PATCH /class_sessions/$_school/$_classKey/participants/bad-id.json',
      ]);
      expect(rec.requests.last.url.queryParameters['auth'], _token);
    });
  });
}
