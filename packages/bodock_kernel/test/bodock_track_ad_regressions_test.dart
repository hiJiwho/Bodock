import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bodock_kernel/bodock_kernel.dart';

void main() {
  group('Track AD-1: Drive Client Error Mapping, Retry Backoff & Deduplication', () {
    test('parseCloudError maps worker JSON and Drive API errors accurately', () {
      final err401 = BodockDriveWriteService.parseCloudError(
        401,
        jsonEncode({
          'ok': false,
          'error': {'code': 'UNAUTHORIZED', 'message': 'Expired', 'status': 401},
        }),
      );
      expect(err401.isAuthExpired, isTrue);
      expect(err401.isRetryable, isFalse);
      expect(err401.userMessage, contains('인증이 만료'));

      final errQuota = BodockDriveWriteService.parseCloudError(
        403,
        jsonEncode({
          'error': {
            'message': 'Storage full',
            'errors': [
              {'reason': 'storageQuotaExceeded'},
            ],
          },
        }),
      );
      expect(errQuota.isQuotaExceeded, isTrue);
      expect(errQuota.isRetryable, isFalse);
      expect(errQuota.userMessage, contains('용량'));

      final err429 = BodockDriveWriteService.parseCloudError(
        429,
        jsonEncode({
          'ok': false,
          'error': {'code': 'RATE_LIMITED', 'message': 'Slow down', 'status': 429},
        }),
        headers: {'Retry-After': '12'},
      );
      expect(err429.isRateLimited, isTrue);
      expect(err429.isRetryable, isTrue);
      expect(err429.retryAfterSeconds, 12);
      expect(err429.userMessage, contains('12초'));

      final err504 = BodockDriveWriteService.parseCloudError(504, '');
      expect(err504.code, 'GATEWAY_TIMEOUT');
      expect(err504.isRetryable, isTrue);
    });

    test('executeWithRetry retries 429 and 5xx with backoff and Retry-After, never retries 4xx', () async {
      final waits = <Duration>[];
      final svc = BodockDriveWriteService(
        retryDelay: (d) async => waits.add(d),
      );

      var attempts = 0;
      final res = await svc.executeWithRetry(
        request: () async {
          attempts++;
          if (attempts == 1) {
            return http.Response('rate limit', 429, headers: {'retry-after': '4'});
          }
          if (attempts == 2) {
            return http.Response('server error', 503);
          }
          return http.Response('{"ok":true}', 200);
        },
        maxRetries: 2,
        initialBackoff: const Duration(milliseconds: 200),
      );
      expect(res.statusCode, 200);
      expect(attempts, 3);
      expect(waits, [const Duration(seconds: 4), const Duration(milliseconds: 400)]);

      // Never retries 403 or 404
      for (final status in const [400, 401, 403, 404]) {
        var count = 0;
        final r = await svc.executeWithRetry(
          request: () async {
            count++;
            return http.Response('err', status);
          },
          maxRetries: 2,
        );
        expect(r.statusCode, status);
        expect(count, 1);
      }
    });

    test('deduplicateByLatestModified deterministically keeps newest modifiedTime and tie-breaks by id', () {
      final deduped = BodockDriveWriteService.deduplicateByLatestModified([
        {'id': 'id_old', 'name': '수업자료.pdf', 'modifiedTime': '2026-12-20T08:00:00Z'},
        {'id': 'id_new', 'name': '수업자료.pdf', 'modifiedTime': '2026-12-21T09:00:00Z'},
        {'id': 'tie_b', 'name': 'same.tbp', 'modifiedTime': '2026-12-21T05:00:00Z'},
        {'id': 'tie_a', 'name': 'same.tbp', 'modifiedTime': '2026-12-21T05:00:00Z'},
      ]);
      expect(deduped.length, 2);
      expect(deduped[0]['id'], 'id_new');
      expect(deduped[1]['id'], 'tie_a');
    });

    test('deleteWithCascade preserves pointer file when any referenced child deletion fails', () async {
      final deletedIds = <String>[];
      final mockClient = MockClient((req) async {
        if (req.method == 'DELETE') {
          final id = req.url.pathSegments.last;
          if (id == 'child_fail_12345') {
            return http.Response('server error', 500);
          }
          deletedIds.add(id);
          return http.Response('', 204);
        }
        return http.Response('', 404);
      });
      final svc = BodockDriveWriteService(
        httpClient: mockClient,
        retryDelay: (_) async {},
      );
      final res = await svc.deleteWithCascade(
        fileId: 'pointer_1',
        fileName: '0123456789abcdef0123456789abcdef.tbp',
        accessToken: 'tok',
        pointerJson: {
          'pdfFileId': 'child_ok_12345',
          'penFileId': 'child_fail_12345',
        },
      );
      expect(res.ok, isFalse);
      expect(res.deletedFileIds, contains('child_ok_12345'));
      expect(res.deletedFileIds, isNot(contains('pointer_1')));
      expect(res.failedFileIds, contains('child_fail_12345'));
      expect(deletedIds, isNot(contains('pointer_1')));
    });
  });

  group('Track AD-2: Shared RTDB Path & Key Normalization', () {
    test('BodockRtdbPaths normalizes case, whitespace, delimiters, zero-padding, and Korean school names', () {
      expect(BodockRtdbPaths.normalizeSchoolCode('  B100001234  '), 'b100001234');
      expect(BodockRtdbPaths.normalizeSchoolCode('서울 초등학교.본교'), '서울_초등학교_본교');

      expect(BodockRtdbPaths.normalizeClassKey(raw: '01-02'), '1-2');
      expect(BodockRtdbPaths.normalizeClassKey(raw: '3_04'), '3-4');
      expect(BodockRtdbPaths.normalizeClassKey(raw: '02학년 05반'), '2-5');
      expect(BodockRtdbPaths.normalizeClassKey(raw: 'all'), 'ALL');
      expect(BodockRtdbPaths.normalizeClassKey(raw: 'hall_2'), 'HALL_2');

      expect(
        BodockRtdbPaths.classTasksPath('B100', classKey: '03_02'),
        'class_tasks/b100/3-2',
      );
      expect(
        BodockRtdbPaths.eatCallPath('서울초', grade: 2, classNo: 3, withJsonSuffix: true),
        'eat_calls/${Uri.encodeComponent('서울초_2_3')}.json',
      );
      expect(
        BodockRtdbPaths.messageLatestPath('서울초', classKey: '3_1', withJsonSuffix: true),
        'messages/${Uri.encodeComponent('서울초')}/3-1/latest.json',
      );
      expect(
        BodockRtdbPaths.fcmTokenPath('B100', grade: 1, classNo: 2),
        'fcm_tokens/b100/1-2',
      );
    });
  });

  group('Track AD-2: Message Ack Edge Cases', () {
    test('rejects missing schoolCode, NaN/Infinity/negative/far-future timestamps, and supports 0 fallback + zero-padded class keys', () {
      final parsed = BodockMessageAck.parseFromRtdb(
        {
          'byClass': {
            'missing_school': {
              'classLabel': '1-1',
              'respondedAt': 5000,
              'response': 'confirmed',
            },
            'nan_ts': {
              'classLabel': '1-2',
              'respondedAt': double.nan,
              'schoolCode': '7010057',
            },
            'inf_ts': {
              'classLabel': '1-3',
              'respondedAt': double.infinity,
              'schoolCode': '7010057',
            },
            'far_future': {
              'classLabel': '1-4',
              'respondedAt': 99999999999999999,
              'schoolCode': '7010057',
            },
            'zero_fallback': {
              'classLabel': '02-03',
              'respondedAt': 0,
              'acknowledgedAt': '1766280000000',
              'schoolCode': '7010057',
              'responderName': '2학년 3반',
            },
          },
        },
        expectedSchoolCode: '7010057',
      );
      expect(parsed.length, 1);
      expect(parsed.first.classKey, '2-3');
      expect(parsed.first.displayLabel, '2학년 3반');
      expect(parsed.first.responderName, '2학년 3반');
      expect(parsed.first.formattedTime, isNotEmpty);

      const overflowAck = BodockMessageAck(
        classKey: '1-1',
        classLabel: '1-1',
        response: 'confirmed',
        responseText: '',
        respondedAtMs: 99999999999999999,
        schoolCode: '7010057',
      );
      expect(overflowAck.formattedTime, '');
    });

    test('listEquals compares schoolCode as well', () {
      const a = [
        BodockMessageAck(
          classKey: '1-1',
          classLabel: '1-1',
          response: 'confirmed',
          responseText: '',
          respondedAtMs: 1000,
          schoolCode: 'school_a',
        ),
      ];
      const b = [
        BodockMessageAck(
          classKey: '1-1',
          classLabel: '1-1',
          response: 'confirmed',
          responseText: '',
          respondedAtMs: 1000,
          schoolCode: 'school_b',
        ),
      ];
      expect(BodockMessageAck.listEquals(a, b), isFalse);
    });
  });

  group('Track AD-2: class_tasks Sync Edge Cases', () {
    test('parseRemoteSnapshot treats unknown corrupt Map as non-existent', () {
      final snap = BodockClassTaskSync.parseRemoteSnapshot({'unexpected': 123});
      expect(snap.exists, isFalse);
      expect(snap.items, isEmpty);
    });

    test('merge resolves sanitized tombstone keys deterministically without phantom push loops', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final merged = BodockClassTaskSync.merge(
        localItems: [
          {'id': 'task.1/a', 'title': '수학 숙제', 'updatedAt': now - 5000, 'done': false},
        ],
        localTombstones: {'task.1/a': now - 1000},
        remote: BodockClassTasksSnapshot(
          exists: true,
          items: const [],
          tombstones: {'task_1_a': now - 1000},
        ),
        nowMs: now,
      );
      expect(merged.items, isEmpty);
      expect(merged.needsRemotePush, isFalse);
      expect(merged.changedLocal, isTrue);
    });
  });

  group('Track AD-2: eat_calls & class_sessions Edge Cases', () {
    test('parseClassroomEatCall rejects missing timestamp and uses callId for idempotency', () {
      final mgr = BodockModuleManager();
      final now = DateTime.now().millisecondsSinceEpoch;

      // Missing timestamp must return null (prevents 6s polling alert spam)
      final noTs = mgr.parseClassroomEatCall(
        {'called': true, 'mealMessage': '급식 이동'},
        nowMs: now,
      );
      expect(noTs, isNull);

      // Same callId yields identical alert ID across retries/updates
      final a1 = mgr.parseClassroomEatCall(
        {
          'called': true,
          'callId': 'call_abc_1',
          'calledAt': now - 1000,
          'mealMessage': '급식 이동',
        },
        nowMs: now,
      );
      final a2 = mgr.parseClassroomEatCall(
        {
          'called': true,
          'callId': 'call_abc_1',
          'calledAt': now - 500,
          'mealMessage': '급식 이동',
        },
        nowMs: now,
      );
      expect(a1, isNotNull);
      expect(a2, isNotNull);
      expect(a1!.id, 'meal_call_abc_1');
      expect(a2!.id, a1.id);
    });

    test('BodockClassSessionService preserves Korean school names, filters null options, and writes new code before deleting old code', () async {
      expect(
        BodockClassSessionService.sanitizePathSegment('서울초등학교', fallback: 'school'),
        '서울초등학교',
      );
      expect(
        BodockClassSessionService.sanitizePathSegment('  B100001234  ', fallback: 'school'),
        'b100001234',
      );

      final prompt = BodockClassSessionPrompt.fromJson({
        'id': 'p1',
        'type': 'poll',
        'question': '좋아하는 과목?',
        'options': ['국어', null, '', {'bad': 1}, '수학'],
      });
      expect(prompt.options, ['국어', '수학']);

      final ops = <String>[];
      final mockClient = MockClient((req) async {
        ops.add('${req.method} ${req.url.path}');
        return http.Response('{}', 200);
      });
      final svc = BodockClassSessionService(client: mockClient);
      final snap = BodockClassSessionSnapshot(
        schoolCode: 'b100',
        classKey: '2-3',
        sessionId: 'sess_1',
        joinCode: '111111',
        title: '테스트',
        status: 'active',
        createdAt: 1000,
        updatedAt: 1000,
        prompt: prompt,
        participants: const [],
        responses: const [],
      );
      final updated = await svc.regenerateCode(
        session: snap,
        nextJoinCode: '222222',
        authToken: 'tok',
      );
      expect(updated.joinCode, '222222');
      expect(updated.expiresAt, greaterThan(0));
      expect(ops[0], contains('PUT /class_session_codes/222222.json'));
      expect(ops[1], contains('PATCH /class_sessions/b100/2-3/meta.json'));
      expect(ops[2], contains('DELETE /class_session_codes/111111.json'));
    });
  });
}
