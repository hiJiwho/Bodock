import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:bodock_teacher_web/screens/message_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MessageScreen.resetMemoryHistoryForTest();
  });

  tearDown(() {
    MessageScreen.resetMemoryHistoryForTest();
  });

  group('AF-4: Teacher Web message send, canonical RTDB path & local history', () {
    test('TeacherSession.normalizedSchoolCode sanitizes RTDB-unsafe characters', () {
      const session = TeacherSession(
        teacherName: '김선생',
        schoolName: '테스트초',
        schoolCode: '  7010057 / #bad  ',
      );
      expect(
        session.normalizedSchoolCode,
        BodockRtdbPaths.normalizeSchoolCode('  7010057 / #bad  '),
      );
      expect(session.normalizedSchoolCode, isNot(contains('/')));
      expect(session.normalizedSchoolCode, isNot(contains('#')));
    });

    testWidgets(
      '전체 학급 발송 writes to messages/{schoolCode}/ALL/latest.json, persists local history, and survives remount',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final putPaths = <String>[];
        Map<String, dynamic>? latestPayload;

        final mockClient = MockClient((req) async {
          if (req.method == 'GET' && req.url.path.endsWith('/eat_calls.json')) {
            return http.Response(
              jsonEncode({
                '7010057_1_1': {
                  'schoolCode': '7010057',
                  'grade': 1,
                  'classNo': 1,
                },
                '7010057_2_4': {
                  'schoolCode': '7010057',
                  'grade': 2,
                  'classNo': 4,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (req.method == 'PUT') {
            putPaths.add(req.url.path);
            if (req.url.path.contains('/messages/7010057/ALL/latest.json')) {
              latestPayload = jsonDecode(req.body) as Map<String, dynamic>;
            }
            return http.Response('{"ok":true}', 200);
          }
          if (req.method == 'POST') {
            return http.Response('{"name":"-inbox1"}', 200);
          }
          return http.Response('null', 200);
        });

        const session = TeacherSession(
          teacherName: '담임선생님',
          schoolName: '한빛초',
          schoolCode: '7010057',
          homeroomGrade: 2,
          homeroomClass: 3,
          enableRemoteSync: true,
          rtdbAuthToken: 'tok-af4',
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

        // Toggle 전체 학급 발송
        await tester.tap(find.text('전체 학급 발송'));
        await tester.pumpAndSettle();

        // UI must display canonical messages/7010057/ALL/latest.json (not teacher_inbox/2_3.json)
        expect(find.textContaining('messages/7010057/ALL/latest.json'), findsOneWidget);
        expect(find.textContaining('teacher_inbox/'), findsNothing);

        // Fill message and send
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '점심 안내');
        await tester.enterText(fields.at(1), '전교생 강당으로 모여 주세요.');
        await tester.tap(find.text('쪽지 보내기'));
        await tester.pumpAndSettle();

        expect(
          putPaths.any((p) => p.endsWith('/messages/7010057/ALL/latest.json')),
          isTrue,
        );
        expect(latestPayload, isNotNull);
        expect(latestPayload!['schoolCode'], '7010057');
        expect(latestPayload!['classId'], 'ALL');

        // Local history must show 1 sent record (never 0)
        expect(find.text('점심 안내'), findsOneWidget);

        // Classroom BodockModuleManager must ingest this exact ALL payload into a banner alert!
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final alert = manager.parseClassroomLatestMessage(
          latestPayload!,
          slotIndex: 3,
        );
        expect(alert, isNotNull);
        expect(alert!.type, 'message');
        expect(alert.title, '점심 안내');
        expect(alert.body, '전교생 강당으로 모여 주세요.');

        // Remount MessageScreen even if SharedPreferences is empty -> memory cache preserves history!
        SharedPreferences.setMockInitialValues(<String, Object>{});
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
        expect(find.text('점심 안내'), findsOneWidget);
      },
    );

    testWidgets(
      'empty schoolCode with no online rooms fails fast without calling RTDB or clearing form',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var writeCalled = false;
        final mockClient = MockClient((req) async {
          if (req.method != 'GET') {
            writeCalled = true;
          }
          return http.Response('null', 200);
        });

        const session = TeacherSession(
          teacherName: '담임선생님',
          schoolName: '우리학교',
          schoolCode: '',
          enableRemoteSync: true,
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

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '중요 공지');
        await tester.enterText(fields.at(1), '내용 유지 확인');
        await tester.tap(find.text('쪽지 보내기'));
        await tester.pumpAndSettle();

        expect(writeCalled, isFalse);
        expect(find.textContaining('학교 코드가 설정되지 않아'), findsOneWidget);
        expect(find.text('중요 공지'), findsOneWidget);
      },
    );

    testWidgets(
      'canonical messages/.../latest.json failure is NOT masked by legacy eat_calls 200',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final mockClient = MockClient((req) async {
          if (req.method == 'GET') return http.Response('null', 200);
          if (req.url.path.contains('/messages/')) {
            return http.Response('{"error":"Permission denied"}', 401);
          }
          return http.Response('{"ok":true}', 200);
        });

        const session = TeacherSession(
          teacherName: '담임선생님',
          schoolName: '한빛초',
          schoolCode: '7010057',
          enableRemoteSync: true,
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

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '인증실패 테스트');
        await tester.enterText(fields.at(1), '입력이 유지되어야 함');
        await tester.tap(find.text('쪽지 보내기'));
        await tester.pumpAndSettle();

        // Auth failure snackbar shown and form text preserved!
        expect(find.textContaining('인증 만료'), findsOneWidget);
        expect(tester.widget<TextField>(find.byType(TextField).last).controller?.text, '입력이 유지되어야 함');
      },
    );
  });
}
