import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:bodock_teacher_web/screens/dashboard_screen.dart';
import 'package:bodock_teacher_web/widgets/backup_export_dialog.dart';
import 'package:bodock_teacher_web/widgets/student_join_session_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bodock_teacher_web_assessments_v1': jsonEncode([
        {'id': 'a1', 'title': '공통수학 수행평가', 'dueDate': '2026-12-28'},
      ]),
      'bodock_kv_sys-auth_session_v1': '{"token":"MUST_NOT_LEAK"}',
    });
  });

  const demoSession = TeacherSession(
    teacherName: '김보독 선생님',
    schoolCode: '7010057',
    schoolName: '보독고등학교',
    homeroomGrade: 2,
    homeroomClass: 3,
  );

  testWidgets('DashboardScreen renders student join card and backup export action', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: bodockThemeData(),
        home: Scaffold(
          body: DashboardScreen(
            session: demoSession,
            onNavigateTab: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student_join_session_card')), findsOneWidget);
    expect(find.byKey(const Key('backup_export_action_card')), findsOneWidget);
  });

  testWidgets('StudentJoinSessionDialog starts session, forwards authToken, shows 6-digit code & QR, and ends cleanly', (tester) async {
    final store = <String, dynamic>{};
    final writeAuthTokens = <String?>[];
    final mockClient = MockClient((http.Request req) async {
      final path = req.url.path.replaceAll(RegExp(r'^/|(\.json)$'), '');
      if (req.method == 'PUT' || req.method == 'PATCH' || req.method == 'DELETE') {
        writeAuthTokens.add(req.url.queryParameters['auth']);
      }
      const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
      if (req.method == 'PUT' || req.method == 'PATCH') {
        store[path] = jsonDecode(req.body);
        return http.Response.bytes(utf8.encode(req.body), 200, headers: jsonHeaders);
      }
      if (req.method == 'DELETE') {
        store.remove(path);
        return http.Response('null', 200, headers: jsonHeaders);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(store[path])), 200, headers: jsonHeaders);
    });

    final service = BodockClassSessionService(client: mockClient);

    await tester.pumpWidget(
      MaterialApp(
        theme: bodockThemeData(),
        home: Scaffold(
          body: StudentJoinSessionDialog(
            session: const TeacherSession(
              teacherName: '김보독',
              schoolName: '보독중학교',
              schoolCode: '7010057',
              homeroomGrade: 2,
              homeroomClass: 3,
              enableRemoteSync: true,
              rtdbAuthToken: 'tok-teacher-join',
            ),
            service: service,
            pollInterval: Duration.zero,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('student_join_start_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student_join_code_text')), findsOneWidget);
    expect(find.byKey(const Key('student_join_qr_view')), findsOneWidget);
    expect(find.byKey(const Key('student_join_end_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('student_join_end_button')));
    await tester.pumpAndSettle();

    expect(find.text('세션 종료됨'), findsOneWidget);
    expect(writeAuthTokens, isNotEmpty);
    expect(writeAuthTokens.every((t) => t == 'tok-teacher-join'), isTrue);
  });

  testWidgets('BackupExportDialog previews JSON and CSV while excluding auth tokens', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: bodockThemeData(),
        home: const Scaffold(body: BackupExportDialog()),
      ),
    );
    await tester.pumpAndSettle();

    final jsonPreview = tester.widget<SelectableText>(
      find.byKey(const Key('backup_preview_text')),
    );
    expect(jsonPreview.data, contains('공통수학 수행평가'));
    expect(jsonPreview.data, isNot(contains('MUST_NOT_LEAK')));

    await tester.tap(find.byKey(const Key('backup_format_csv')));
    await tester.pumpAndSettle();

    final csvPreview = tester.widget<SelectableText>(
      find.byKey(const Key('backup_preview_text')),
    );
    expect(csvPreview.data, contains('section,key,id,title'));
    expect(csvPreview.data, contains('공통수학 수행평가'));
    expect(csvPreview.data, isNot(contains('MUST_NOT_LEAK')));
  });
}
