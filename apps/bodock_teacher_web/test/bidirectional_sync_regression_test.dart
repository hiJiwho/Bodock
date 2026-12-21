import 'dart:convert';

import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:bodock_teacher_web/screens/assessment_notice_screen.dart';
import 'package:bodock_teacher_web/screens/meal_call_screen.dart';
import 'package:bodock_teacher_web/screens/message_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'MealCallScreen uses PATCH, mirrors ALL broadcast to meal_calls/latest, and retries on 401 refresh',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requests = <http.Request>[];
      var refreshCalls = 0;
      final mockClient = MockClient((req) async {
        requests.add(req);
        if (req.url.queryParameters['auth'] == 'expired_tok') {
          return http.Response('{"error":"expired"}', 401);
        }
        return http.Response('{}', 200);
      });

      final session = TeacherSession(
        teacherName: '김교사',
        schoolName: '보독중학교',
        schoolCode: 'School_708',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'expired_tok',
        onRefreshAuthToken: () async {
          refreshCalls++;
          return 'refreshed_tok_77';
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MealCallScreen(session: session, httpClient: mockClient),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final callAllBtn = find.textContaining('전체 동시 호출');
      await tester.ensureVisible(callAllBtn);
      await tester.tap(callAllBtn);
      await tester.pumpAndSettle();

      expect(refreshCalls, greaterThanOrEqualTo(1));
      final eatPatches = requests.where(
        (r) =>
            r.method == 'PATCH' &&
            r.url.path.contains('/eat_calls/school_708_ALL.json'),
      );
      expect(eatPatches, isNotEmpty);
      expect(
        eatPatches.any((r) => r.url.queryParameters['auth'] == 'refreshed_tok_77'),
        isTrue,
      );

      final broadcastMirrors = requests.where(
        (r) =>
            r.method == 'PATCH' &&
            r.url.path.contains('/meal_calls/school_708/latest.json'),
      );
      expect(broadcastMirrors, isNotEmpty);
      final payload =
          jsonDecode(broadcastMirrors.last.body) as Map<String, dynamic>;
      expect(payload['called'], isTrue);
      expect(payload['cancelled'], isFalse);
      expect(payload['schoolCode'], 'school_708');
    },
  );

  testWidgets(
    'MessageScreen writes canonical messages/{school}/{g}-{c}/latest.json with ?auth= and retries on 401',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requests = <http.Request>[];
      final mockClient = MockClient((req) async {
        requests.add(req);
        if (req.url.queryParameters['auth'] == 'stale_msg_tok') {
          return http.Response('{"error":"expired"}', 401);
        }
        return http.Response('{}', 200);
      });

      final session = TeacherSession(
        teacherName: '박교사',
        schoolName: '보독중학교',
        schoolCode: 'School_708',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'stale_msg_tok',
        onRefreshAuthToken: () async => 'fresh_msg_tok',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageScreen(session: session, httpClient: mockClient, pollInterval: Duration.zero),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '수행평가 공지');
      await tester.pump();

      final sendBtn = find.text('쪽지 보내기');
      await tester.ensureVisible(sendBtn);
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      final canonicalPuts = requests.where(
        (r) =>
            r.method == 'PUT' &&
            r.url.path.contains('/messages/school_708/2-3/latest.json') &&
            r.url.queryParameters['auth'] == 'fresh_msg_tok',
      );
      expect(canonicalPuts, isNotEmpty);
      final body = jsonDecode(canonicalPuts.first.body) as Map<String, dynamic>;
      expect(body['schoolCode'], 'school_708');
      expect(body['classId'], '2-3');
      expect(body['text'], isNotEmpty);
      expect(body['sentAt'], isA<int>());
    },
  );

  testWidgets(
    'AssessmentNoticeScreen syncs added assessment to class_tasks/{school}/{g}-{c}.json',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requests = <http.Request>[];
      final mockClient = MockClient((req) async {
        requests.add(req);
        return http.Response('{}', 200);
      });

      const session = TeacherSession(
        teacherName: '이교사',
        schoolName: '보독중학교',
        schoolCode: 'School_708',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'asmt_tok_1',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssessmentNoticeScreen(
              session: session,
              httpClient: mockClient,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '국어');
      await tester.enterText(fields.at(1), '독후감 제출');
      await tester.pump();

      final addBtn = find.text('수행평가 등록');
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      final taskPuts = requests.where(
        (r) =>
            r.method == 'PUT' &&
            r.url.path.contains('/class_tasks/school_708/2-3.json'),
      );
      expect(taskPuts, isNotEmpty);
      expect(taskPuts.first.url.queryParameters['auth'], 'asmt_tok_1');
      final body = jsonDecode(taskPuts.first.body) as Map<String, dynamic>;
      expect(body['schoolCode'], 'school_708');
      expect(body['classId'], '2-3');
      expect(body['items'], isA<Map>());
      final itemsMap = body['items'] as Map<String, dynamic>;
      expect(itemsMap.values.any((v) => (v as Map)['title'] == '독후감 제출'), isTrue);
    },
  );

  testWidgets(
    'MessageScreen polls message_responses and displays per-classroom Ack counts and labels',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ackTs1 = DateTime(2026, 12, 21, 11, 40).millisecondsSinceEpoch;
      final ackTs2 = DateTime(2026, 12, 21, 11, 42).millisecondsSinceEpoch;

      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_teacher_web_messages_v1': jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'msg_ack_1',
            'targetLabel': '전체 교실',
            'targetKey': 'ALL',
            'title': '점심시간 안내',
            'body': '질서 있게 이동하세요',
            'priority': 'normal',
            'sender': '김교사',
            'timeLabel': '11:39',
            'synced': true,
          },
        ]),
      });

      final mockClient = MockClient((req) async {
        if (req.method == 'GET' &&
            req.url.path.contains('/message_responses/msg_ack_1.json')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'respondedAt': ackTs2,
              'byClass': <String, dynamic>{
                '2-3': <String, dynamic>{
                  'response': 'confirmed',
                  'responseText': '',
                  'respondedAt': ackTs1,
                  'classLabel': '2-3',
                  'schoolCode': 'school_708',
                },
                '2-4': <String, dynamic>{
                  'response': 'confirmed',
                  'responseText': '확인했습니다',
                  'respondedAt': ackTs2,
                  'classLabel': '2-4',
                  'schoolCode': 'school_708',
                },
                '9-9': <String, dynamic>{
                  'response': 'confirmed',
                  'responseText': '',
                  'respondedAt': ackTs2,
                  'classLabel': '9-9',
                  'schoolCode': 'other_school',
                },
              },
            }),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      });

      const session = TeacherSession(
        teacherName: '김교사',
        schoolName: '보독중학교',
        schoolCode: 'School_708',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'ack_tok_1',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessageScreen(
              session: session,
              httpClient: mockClient,
              pollInterval: Duration.zero,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('확인 2개 교실'), findsOneWidget);
      expect(find.textContaining('2학년 3반'), findsOneWidget);
      expect(find.textContaining('2학년 4반'), findsOneWidget);
      expect(find.textContaining('9학년 9반'), findsNothing);
    },
  );

  test('Track S-2(d): MessageAckEntry.parseFromRtdb canonicalizes class keys, prevents hybrid school leak, and supports legacy aliases', () {
    // 1. Canonical deduplication across 1_1, 1-1, and 1학년 1반
    final deduped = MessageAckEntry.parseFromRtdb(
      <String, dynamic>{
        'byClass': <String, dynamic>{
          '1_1': <String, dynamic>{
            'classLabel': '1_1',
            'respondedAt': 1000,
            'schoolCode': '7010057',
            'response': 'confirmed',
          },
          '1-1': <String, dynamic>{
            'classLabel': '1학년 1반',
            'respondedAt': 2000,
            'schoolCode': '7010057',
            'response': 'confirmed',
            'responseText': '최신 확인',
          },
        },
      },
      expectedSchoolCode: '7010057',
    );
    expect(deduped.length, 1);
    expect(deduped.first.classKey, '1-1');
    expect(deduped.first.responseText, '최신 확인');

    // 2. Hybrid record whose byClass only belongs to another school must NOT fall back to top-level flat fields
    final hybridFiltered = MessageAckEntry.parseFromRtdb(
      <String, dynamic>{
        'respondedAt': 3000,
        'classLabel': '1-1',
        'byClass': <String, dynamic>{
          '1-1': <String, dynamic>{
            'classLabel': '1-1',
            'respondedAt': 3000,
            'schoolCode': '9999999',
          },
        },
      },
      expectedSchoolCode: '7010057',
    );
    expect(hybridFiltered, isEmpty);

    // 3. Legacy flat record using acknowledgedAt and classKey
    final legacyFlat = MessageAckEntry.parseFromRtdb(
      <String, dynamic>{
        'acknowledgedAt': 4000,
        'classKey': '2_3',
        'schoolCode': '7010057',
      },
      expectedSchoolCode: '7010057',
    );
    expect(legacyFlat.length, 1);
    expect(legacyFlat.first.classKey, '2-3');
    expect(legacyFlat.first.displayLabel, '2학년 3반');
  });
}
