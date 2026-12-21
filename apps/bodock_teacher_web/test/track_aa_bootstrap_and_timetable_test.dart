import 'dart:io';

import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:bodock_teacher_web/services/teacher_timetable_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Track AA-1: Teacher Web bootstrap & real timetable service', () {
    test('returns empty result cleanly when session has no school profile', () async {
      const unconfigured = TeacherSession(
        schoolCode: '',
        schoolName: '',
        teacherName: '교사',
        homeroomGrade: 1,
        homeroomClass: 1,
      );
      final service = TeacherTimetableService(
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      final result = await service.fetchTodayTimetable(session: unconfigured);
      expect(result.hasError, isFalse);
      expect(result.myTeachingSlots, isEmpty);
      expect(result.homeroomSlots, isEmpty);
    });

    test('returns structured error without dummy fallback when Comcigan fails', () async {
      const configured = TeacherSession(
        schoolCode: '7010057',
        schoolName: '테스트고등학교',
        teacherName: '김보덕 선생님',
        homeroomGrade: 2,
        homeroomClass: 3,
      );
      final service = TeacherTimetableService(
        httpClient: MockClient((_) async => http.Response('upstream error', 502)),
      );
      final result = await service.fetchTodayTimetable(
        session: configured,
        now: DateTime(2026, 3, 2), // Monday
      );
      expect(result.hasError, isTrue);
      expect(result.myTeachingSlots, isEmpty);
      expect(result.homeroomSlots, isEmpty);
    });

    test('main.dart does not hardcode bodock_demo or dummy subjects', () {
      final mainSrc = File('lib/main.dart').readAsStringSync();
      expect(mainSrc, isNot(contains('bodock_demo')));
      expect(mainSrc, isNot(contains('보덕고등학교')));

      final dashSrc = File('lib/screens/dashboard_screen.dart').readAsStringSync();
      expect(dashSrc, isNot(contains('통합과학')));
      expect(dashSrc, isNot(contains('한국사')));
    });
  });
}
