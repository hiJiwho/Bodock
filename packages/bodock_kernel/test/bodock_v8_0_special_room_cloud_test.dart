import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('v0.8.0.0 Kernel Version', () {
    test('kBodockAppVersion and BodockKernelUpdateService report 0.8.0.0', () {
      expect(kBodockAppVersion, '0.8.0.0');
      expect(BodockKernelUpdateService.kBodockAppVersion, '0.8.0.0');
      expect(BodockKernelUpdateService.kernelVersion, '0.8.0.0');
      expect(BodockKernelUpdateService.currentVersion, '0.8.0.0');
    });
  });

  group('BodockSpecialRoomTimetableResolver', () {
    Map<String, List<List<Map<String, dynamic>>>> buildSampleTimetables() {
      List<List<Map<String, dynamic>>> emptyWeek() => List.generate(
            5,
            (_) => List.generate(
              7,
              (_) => <String, dynamic>{'subject': '', 'teacher': ''},
            ),
          );

      final g1c2 = emptyWeek();
      // Monday (0), 2nd period (index 1) -> 과학 / 김과*
      g1c2[0][1] = {'subject': '과학', 'teacher': '김과*'};
      // Wednesday (2), 4th period (index 3) -> 과학 / 김과
      g1c2[2][3] = {'subject': '과학', 'teacher': '김과'};

      final g2c3 = emptyWeek();
      // Monday (0), 3rd period (index 2) -> 통합과학 / 김과*
      g2c3[0][2] = {'subject': '통합과학', 'teacher': '김과*'};
      // Friday (4), 1st period (index 0) -> 물리 / 박물*
      g2c3[4][0] = {'subject': '물리', 'teacher': '박물*'};

      return {
        '1-2': g1c2,
        '2-3': g2c3,
      };
    }

    test('findVisitingClass reverse-lookups X학년 Y반 by teacher abbreviation',
        () {
      final timetables = buildSampleTimetables();

      final monP2 = BodockSpecialRoomTimetableResolver.findVisitingClass(
        timetables,
        '김과',
        0,
        2,
      );
      expect(monP2, isNotNull);
      expect(monP2!.grade, 1);
      expect(monP2.classNo, 2);
      expect(monP2.classLabel, '1학년 2반');
      expect(monP2.subject, '과학');
      expect(monP2.isReservation, isFalse);

      final monP3 = BodockSpecialRoomTimetableResolver.findVisitingClass(
        timetables,
        '김과*',
        0,
        3,
      );
      expect(monP3, isNotNull);
      expect(monP3!.classLabel, '2학년 3반');
      expect(monP3.subject, '통합과학');
      expect(monP3.toJson()['classLabel'], '2학년 3반');

      // Non-matching period & invalid inputs return null.
      expect(
        BodockSpecialRoomTimetableResolver.findVisitingClass(
          timetables,
          '김과',
          0,
          1,
        ),
        isNull,
      );
      expect(
        BodockSpecialRoomTimetableResolver.findVisitingClass(
          timetables,
          '',
          0,
          2,
        ),
        isNull,
      );
      expect(
        BodockSpecialRoomTimetableResolver.findVisitingClass(
          timetables,
          '김과',
          5,
          2,
        ),
        isNull,
      );
      expect(
        BodockSpecialRoomTimetableResolver.findVisitingClass(
          timetables,
          '김과',
          0,
          0,
        ),
        isNull,
      );
    });

    test(
        'buildWeeklyGrid preserves Comcigan slots for fixedTeacherSpecialRoom and ignores reservations',
        () {
      final timetables = buildSampleTimetables();
      final reservations = [
        const BodockSpecialRoomReservation(
          id: 'res_1',
          roomId: 'room_sci',
          roomName: '과학실',
          date: '2026-12-07', // Monday
          period: 2,
          grade: 3,
          classNo: 5,
          subject: '화학실험',
          teacherName: '이화',
        ),
      ];

      final grid = BodockSpecialRoomTimetableResolver.buildWeeklyGrid(
        schoolTimetables: timetables,
        teacherAbbr: '김과',
        type: BodockSpecialRoomType.fixedTeacherSpecialRoom,
        reservations: reservations,
        maxPeriods: 7,
      );

      expect(grid.length, 5);
      expect(grid[0].length, 7);
      // Monday period 2 remains Comcigan slot (1학년 2반), not overridden.
      expect(grid[0][1]?.classLabel, '1학년 2반');
      expect(grid[0][1]?.isReservation, isFalse);
      // Monday period 3 is 2학년 3반.
      expect(grid[0][2]?.classLabel, '2학년 3반');
      // Wednesday period 4 is 1학년 2반.
      expect(grid[2][3]?.classLabel, '1학년 2반');
    });

    test(
        'buildWeeklyGrid merges BodockSpecialRoomReservation overrides with priority for reservableSpecialRoom',
        () {
      final timetables = buildSampleTimetables();
      final reservations = [
        // Overrides Monday period 2 Comcigan slot (1학년 2반 -> 3학년 5반)
        const BodockSpecialRoomReservation(
          id: 'res_override',
          roomId: 'room_sci',
          roomName: '제1과학실',
          date: '2026-12-07', // Monday
          period: 2,
          grade: 3,
          classNo: 5,
          subject: '화학실험',
          teacherName: '이화',
        ),
        // Fills an otherwise empty Thursday period 5 slot
        const BodockSpecialRoomReservation(
          id: 'res_empty_slot',
          roomId: 'room_sci',
          roomName: '제1과학실',
          date: '2026-12-10', // Thursday
          period: 5,
          grade: 2,
          classNo: 1,
          subject: '생명실험',
          teacherName: '최생',
        ),
        // Different roomId should be excluded when roomId filter is supplied
        const BodockSpecialRoomReservation(
          id: 'res_other_room',
          roomId: 'room_music',
          roomName: '음악실',
          date: '2026-12-07', // Monday
          period: 3,
          grade: 1,
          classNo: 9,
          subject: '음악',
          teacherName: '정음',
        ),
        // Next week's reservation should be excluded by weekStartMonday
        const BodockSpecialRoomReservation(
          id: 'res_next_week',
          roomId: 'room_sci',
          roomName: '제1과학실',
          date: '2026-12-14', // Next Monday
          period: 3,
          grade: 3,
          classNo: 1,
          subject: '지구과학',
          teacherName: '한지',
        ),
      ];

      final grid = BodockSpecialRoomTimetableResolver.buildWeeklyGrid(
        schoolTimetables: timetables,
        teacherAbbr: '김과',
        type: BodockSpecialRoomType.reservableSpecialRoom,
        reservations: reservations,
        roomId: 'room_sci',
        weekStartMonday: DateTime(2026, 12, 7),
        maxPeriods: 7,
      );

      // Monday period 2 overridden by reservation
      final monP2 = grid[0][1];
      expect(monP2, isNotNull);
      expect(monP2!.isReservation, isTrue);
      expect(monP2.reservationId, 'res_override');
      expect(monP2.classLabel, '3학년 5반');
      expect(monP2.subject, '화학실험');
      expect(monP2.teacher, '이화');
      expect(monP2.roomName, '제1과학실');

      // Monday period 3 remains Comcigan slot (other room & next week ignored)
      final monP3 = grid[0][2];
      expect(monP3, isNotNull);
      expect(monP3!.isReservation, isFalse);
      expect(monP3.classLabel, '2학년 3반');

      // Thursday period 5 populated by reservation
      final thuP5 = grid[3][4];
      expect(thuP5, isNotNull);
      expect(thuP5!.isReservation, isTrue);
      expect(thuP5.reservationId, 'res_empty_slot');
      expect(thuP5.classLabel, '2학년 1반');
    });
  });

  group('BodockDriveWriteService OAuth Domains & Token Expiry', () {
    test('exposes canonical Firebase Hosting and refresh worker URLs', () {
      expect(
        kBoardestCloudConnectUrl,
        'https://boardest-cloud-connect.web.app',
      );
      expect(
        kBoardestTeacherOAuthUrl,
        'https://boardest-teacher-oauth.web.app',
      );
      expect(
        kBoardestTokenRefreshWorkerUrl,
        'https://boardest-cloud-token.jiwho.workers.dev/api/auth/token/refresh',
      );

      expect(BodockDriveWriteService.cloudConnectUrl, kBoardestCloudConnectUrl);
      expect(BodockDriveWriteService.teacherOAuthUrl, kBoardestTeacherOAuthUrl);
      expect(
        BodockDriveWriteService.tokenRefreshWorkerUrl,
        kBoardestTokenRefreshWorkerUrl,
      );

      final service = BodockDriveWriteService();
      expect(service.oauthWorkerUrl, kBoardestTokenRefreshWorkerUrl);
    });

    test('isTokenNearExpiry detects expired, near-expiry, and fresh tokens',
        () {
      const nowMs = 1700000000000;

      // Invalid / zero expiry -> near expiry
      expect(BodockDriveWriteService.isTokenNearExpiry(0, nowMs: nowMs), isTrue);
      expect(isTokenNearExpiry(-100, nowMs: nowMs), isTrue);

      // Already expired
      expect(
        BodockDriveWriteService.isTokenNearExpiry(nowMs - 1000, nowMs: nowMs),
        isTrue,
      );

      // Within default 5-minute buffer (2 minutes left)
      expect(
        isTokenNearExpiry(nowMs + 2 * 60 * 1000, nowMs: nowMs),
        isTrue,
      );

      // Exactly at 5-minute buffer boundary
      expect(
        BodockDriveWriteService.isTokenNearExpiry(
          nowMs + 5 * 60 * 1000,
          nowMs: nowMs,
        ),
        isTrue,
      );

      // Fresh token (30 minutes left)
      expect(
        BodockDriveWriteService.isTokenNearExpiry(
          nowMs + 30 * 60 * 1000,
          nowMs: nowMs,
        ),
        isFalse,
      );
      expect(
        isTokenNearExpiry(nowMs + 30 * 60 * 1000, nowMs: nowMs),
        isFalse,
      );

      // Custom buffer check (1 minute buffer, 2 minutes left -> false)
      expect(
        BodockDriveWriteService.isTokenNearExpiry(
          nowMs + 2 * 60 * 1000,
          bufferMs: 60 * 1000,
          nowMs: nowMs,
        ),
        isFalse,
      );
    });
  });

  group('BoardestCloudView Passkey & Token Status UI', () {
    testWidgets(
        'renders Passkey connect card and token status cleanly without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BoardestCloudView(manager: manager, mode: 'teacher'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('패스키(WebAuthn) 원클릭 연결'), findsOneWidget);
      expect(
        find.textContaining(BodockDriveWriteService.cloudConnectUrl),
        findsOneWidget,
      );
      expect(find.text('토큰 상태 & 즉시 갱신'), findsOneWidget);
      expect(find.text('토큰 즉시 갱신'), findsOneWidget);
      expect(find.text('QR 1초 패스키 페어링'), findsOneWidget);
      expect(find.text('6자리 Stegano OTP 연결'), findsNothing);

      // Switch to Student/Class mode tab and verify OTP entry card appears.
      await tester.tap(find.textContaining('Student/Class'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('6자리 Stegano OTP 연결'), findsOneWidget);
      expect(find.text('QR 1초 패스키 페어링'), findsNothing);

      // Verify narrow layout also renders without overflow.
      tester.view.physicalSize = const Size(480, 900);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });
}
