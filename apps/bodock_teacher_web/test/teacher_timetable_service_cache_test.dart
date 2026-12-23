import 'dart:convert';
import 'dart:io';

import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:bodock_teacher_web/services/teacher_timetable_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final monday = DateTime(2026, 3, 2); // Monday

  const baseSession = TeacherSession(
    teacherName: '김보독',
    schoolName: '보독고등학교',
    schoolCode: '7010001',
    officeCode: 'B10',
    comciganCode: '12345',
    homeroomGrade: 2,
    homeroomClass: 3,
  );

  test(
    'falls back to cached homeroom timetable on HTTP 5xx JSON error',
    () async {
      var failHomeroom = false;
      final client = MockClient((req) async {
        if (req.url.path.contains('/by-neis')) {
          if (failHomeroom) {
            return http.Response(
              jsonEncode({'error': 'upstream_unavailable'}),
              503,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'timetable': [
                [
                  {'subject': '국어', 'teacher': '이선생'},
                  {'subject': '수학', 'teacher': '박선생'},
                ],
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });

      final service = TeacherTimetableService(httpClient: client);
      addTearDown(service.dispose);

      final first = await service.fetchTodayTimetable(
        session: baseSession,
        now: monday,
      );
      expect(first.homeroomSlots, hasLength(2));
      expect(first.sourceLabel, '컴시간 실시간 연동');
      expect(first.hasError, isFalse);

      failHomeroom = true;
      final second = await service.fetchTodayTimetable(
        session: baseSession,
        now: monday,
      );
      expect(second.homeroomSlots, hasLength(2));
      expect(second.homeroomSlots.first.subject, '국어');
      expect(second.sourceLabel, '오프라인 캐시 시간표');
      expect(second.hasError, isFalse);
    },
  );

  test(
    'falls back to cached teacher personal timetable when lookup throws exception',
    () async {
      var throwLookup = false;
      final client = MockClient((req) async {
        if (req.url.path.contains('/by-neis')) {
          return http.Response(
            jsonEncode({'error': 'down'}),
            500,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.url.path.contains('/lookup')) {
          if (throwLookup) {
            throw const SocketException('network unreachable');
          }
          return http.Response(
            jsonEncode({
              'classes': {
                '2-1': [
                  [
                    {'subject': '물리학', 'teacher': '김보독', 'period': 1},
                  ],
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });

      final service = TeacherTimetableService(httpClient: client);
      addTearDown(service.dispose);

      final first = await service.fetchTodayTimetable(
        session: baseSession,
        now: monday,
      );
      expect(first.myTeachingSlots, hasLength(1));
      expect(first.myTeachingSlots.first.subject, '물리학');
      expect(first.sourceLabel, '컴시간 교사 시간표');

      throwLookup = true;
      final second = await service.fetchTodayTimetable(
        session: baseSession,
        now: monday,
      );
      expect(second.myTeachingSlots, hasLength(1));
      expect(second.myTeachingSlots.first.subject, '물리학');
      expect(second.sourceLabel, '오프라인 캐시 시간표');
      expect(second.hasError, isFalse);
    },
  );

  test(
    'evicts oldest cache entries past maxCacheEntries and clears cache on dispose',
    () async {
      var failAll = false;
      final client = MockClient((req) async {
        if (failAll) {
          return http.Response(
            jsonEncode({'error': 'down'}),
            503,
            headers: {'content-type': 'application/json'},
          );
        }
        final cls = req.url.queryParameters['class'] ?? '1';
        return http.Response(
          jsonEncode({
            'timetable': [
              [
                {'subject': '과목$cls', 'teacher': '교사'},
              ],
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = TeacherTimetableService(httpClient: client);

      // Fill beyond maxCacheEntries (64) using distinct homeroomClass values.
      final total = TeacherTimetableService.maxCacheEntries + 5;
      for (var i = 1; i <= total; i++) {
        await service.fetchTodayTimetable(
          session: TeacherSession(
            teacherName: '선생님',
            schoolName: '보독고',
            schoolCode: '7010001',
            officeCode: 'B10',
            homeroomGrade: 1,
            homeroomClass: i,
          ),
          now: monday,
        );
      }

      failAll = true;
      // Earliest entry (class 1) must have been evicted.
      final evicted = await service.fetchTodayTimetable(
        session: const TeacherSession(
          teacherName: '선생님',
          schoolName: '보독고',
          schoolCode: '7010001',
          officeCode: 'B10',
          homeroomGrade: 1,
          homeroomClass: 1,
        ),
        now: monday,
      );
      expect(evicted.homeroomSlots, isEmpty);
      expect(evicted.hasError, isTrue);

      // Most recent entry must still be cached.
      final newest = await service.fetchTodayTimetable(
        session: TeacherSession(
          teacherName: '선생님',
          schoolName: '보독고',
          schoolCode: '7010001',
          officeCode: 'B10',
          homeroomGrade: 1,
          homeroomClass: total,
        ),
        now: monday,
      );
      expect(newest.homeroomSlots, hasLength(1));
      expect(newest.homeroomSlots.first.subject, '과목$total');

      // After dispose(), cache is cleared.
      service.dispose();
      final afterDispose = await service.fetchTodayTimetable(
        session: TeacherSession(
          teacherName: '선생님',
          schoolName: '보독고',
          schoolCode: '7010001',
          officeCode: 'B10',
          homeroomGrade: 1,
          homeroomClass: total,
        ),
        now: monday,
      );
      expect(afterDispose.homeroomSlots, isEmpty);
    },
  );
}
