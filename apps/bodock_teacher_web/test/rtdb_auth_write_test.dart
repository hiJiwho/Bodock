import 'package:bodock_teacher_web/models/teacher_console_models.dart';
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
    'MealCallScreen attaches ?auth=<rtdbAuthToken> to eat_calls PUT requests',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seenUris = <Uri>[];
      final mockClient = MockClient((request) async {
        seenUris.add(request.url);
        return http.Response('{}', 200);
      });

      const session = TeacherSession(
        teacherName: '김교사',
        schoolName: '보독중학교',
        schoolCode: '7081508',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'teacher_web_fb_tok_99',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MealCallScreen(
              session: session,
              httpClient: mockClient,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final callAllBtn = find.textContaining('전체 동시 호출');
      expect(callAllBtn, findsOneWidget);
      await tester.ensureVisible(callAllBtn);
      await tester.tap(callAllBtn);
      await tester.pumpAndSettle();

      final eatCallPut = seenUris.where((u) => u.path.contains('/eat_calls/'));
      expect(eatCallPut, isNotEmpty);
      expect(
        eatCallPut.first.queryParameters['auth'],
        'teacher_web_fb_tok_99',
      );
    },
  );

  testWidgets(
    'MessageScreen attaches ?auth=<rtdbAuthToken> to eat_calls/lastNote PUT requests',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final putUris = <Uri>[];
      final mockClient = MockClient((request) async {
        if (request.method == 'PUT') {
          putUris.add(request.url);
        }
        return http.Response('{}', 200);
      });

      const session = TeacherSession(
        teacherName: '김교사',
        schoolName: '보독중학교',
        schoolCode: '7081508',
        homeroomGrade: 2,
        homeroomClass: 3,
        enableRemoteSync: true,
        rtdbAuthToken: 'teacher_web_msg_tok_77',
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

      final textFields = find.byType(TextField);
      await tester.enterText(textFields.first, '긴급 안내');
      await tester.pump();

      final sendBtn = find.text('쪽지 보내기');
      expect(sendBtn, findsOneWidget);
      await tester.ensureVisible(sendBtn);
      await tester.tap(sendBtn);
      await tester.pumpAndSettle();

      final eatCallNotePuts = putUris.where(
        (u) => u.path.contains('/eat_calls/') && u.path.endsWith('/lastNote.json'),
      );
      expect(eatCallNotePuts, isNotEmpty);
      expect(
        eatCallNotePuts.first.queryParameters['auth'],
        'teacher_web_msg_tok_77',
      );
    },
  );
}
