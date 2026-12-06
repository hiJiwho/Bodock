import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:bodock_teacher_web/main.dart';
import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const testSession = TeacherSession(
    teacherName: '테스트 선생님',
    schoolName: '보독고등학교',
    schoolCode: 'test_school',
    homeroomGrade: 2,
    homeroomClass: 3,
    enableRemoteSync: false,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> setDesktopViewport(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('navigates across all 7 tabs on desktop sidebar and supports mobile bottom bar',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Desktop sidebar is visible
    expect(find.byKey(const Key('desktop_sidebar')), findsOneWidget);
    expect(find.text('교사 대시보드'), findsOneWidget);
    expect(find.text(TeacherConsoleConstants.cloudConnectUrl), findsOneWidget);

    // Tab 2: 쪽지
    await tester.tap(find.byKey(const Key('sidebar_tab_1')));
    await tester.pumpAndSettle();
    expect(find.text('교실 쪽지 발송'), findsOneWidget);

    // Tab 3: 급식 · 호출
    await tester.tap(find.byKey(const Key('sidebar_tab_2')));
    await tester.pumpAndSettle();
    expect(find.text('급식 · 호출 콘솔'), findsOneWidget);

    // Tab 4: 수행평가 · 공지
    await tester.tap(find.byKey(const Key('sidebar_tab_3')));
    await tester.pumpAndSettle();
    expect(find.text('수행평가 등록 / D-Day 목록'), findsOneWidget);

    // Tab 5: 시간표 조정
    await tester.tap(find.byKey(const Key('sidebar_tab_4')));
    await tester.pumpAndSettle();
    expect(find.text('새 시간표 조정 등록'), findsOneWidget);

    // Tab 6: 교과서 사진 검색
    await tester.tap(find.byKey(const Key('sidebar_tab_5')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('textbook_search_field')), findsOneWidget);

    // Tab 7: 특별실 관리
    await tester.tap(find.byKey(const Key('sidebar_tab_6')));
    await tester.pumpAndSettle();
    expect(find.text('특별실 유형 (0~3) 및 교실 태그 설정'), findsOneWidget);

    // Mobile layout (< 800px) renders bottom navigation bar with all 7 tabs
    tester.view.physicalSize = const Size(500, 840);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mobile_bottom_nav')), findsOneWidget);
    expect(find.byKey(const Key('mobile_tab_0')), findsOneWidget);
    expect(find.byKey(const Key('mobile_tab_6')), findsOneWidget);
  });

  testWidgets('adds a timetable adjustment and persists via BodockTimetableAdjustmentService',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 5: 시간표 조정
    await tester.tap(find.byKey(const Key('sidebar_tab_4')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('timetable_subject_field')),
      '물리학 I',
    );
    await tester.enterText(
      find.byKey(const Key('timetable_note_field')),
      '과학실 A 이동 보강',
    );

    final submitBtn = find.byKey(const Key('timetable_submit_button'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('물리학 I'), findsWidgets);
    expect(find.textContaining('과학실 A 이동 보강'), findsOneWidget);

    final saved = await BodockTimetableAdjustmentService.loadLocal();
    expect(saved, hasLength(1));
    expect(saved.first.subject, '물리학 I');
    expect(saved.first.adjustmentType, '보강');
  });

  testWidgets('searches and binds a textbook cover via BodockTextbookLookupService',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 6: 교과서 사진 검색
    await tester.tap(find.byKey(const Key('sidebar_tab_5')));
    await tester.pumpAndSettle();

    // Search for 물리
    await tester.enterText(
      find.byKey(const Key('textbook_search_field')),
      '물리',
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('textbook_card_tb_phy_h')), findsOneWidget);
    await tester.tap(find.byKey(const Key('textbook_card_tb_phy_h')));
    await tester.pumpAndSettle();

    const customUrl = 'https://cdn.example.com/physics_cover.png';
    final urlField = find.byKey(const Key('textbook_custom_url_field'));
    await tester.ensureVisible(urlField);
    await tester.enterText(urlField, customUrl);

    final bindBtn = find.byKey(const Key('textbook_bind_button'));
    await tester.ensureVisible(bindBtn);
    await tester.tap(bindBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining(customUrl), findsWidgets);

    final resolved =
        await BodockTextbookCoverService.resolveCoverForSubject('물리');
    expect(resolved, customUrl);
  });

  testWidgets('adds a special room reservation and persists via BodockSpecialRoomService',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 7: 특별실 관리
    await tester.tap(find.byKey(const Key('sidebar_tab_6')));
    await tester.pumpAndSettle();

    final roomField = find.byKey(const Key('special_res_room_field'));
    await tester.ensureVisible(roomField);
    await tester.enterText(roomField, 'AI 정보실');

    final subjectField = find.byKey(const Key('special_res_subject_field'));
    await tester.ensureVisible(subjectField);
    await tester.enterText(subjectField, '파이썬 알고리즘 실습');

    final submitBtn = find.byKey(const Key('special_res_submit_button'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('AI 정보실'), findsWidgets);
    expect(find.textContaining('파이썬 알고리즘 실습'), findsOneWidget);

    final reservations = await BodockSpecialRoomService.loadReservations();
    expect(reservations, hasLength(1));
    expect(reservations.first.roomName, 'AI 정보실');
    expect(reservations.first.subject, '파이썬 알고리즘 실습');
  });
}
