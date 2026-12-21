import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:bodock_teacher_web/main.dart';
import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  testWidgets(
      'navigates across all 8 tabs on desktop sidebar and supports mobile bottom bar',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Desktop sidebar is visible with 8 tabs
    expect(find.byKey(const Key('desktop_sidebar')), findsOneWidget);
    expect(TeacherConsoleShell.tabs, hasLength(8));
    expect(find.text('교사 대시보드'), findsOneWidget);
    expect(find.text(TeacherConsoleConstants.teacherOAuthUrl), findsOneWidget);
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
    expect(find.text('48시간 자동 만료'), findsOneWidget);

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

    // Tab 8: 파일 · 판서함
    await tester.tap(find.byKey(const Key('sidebar_tab_7')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drive_write_status_card')), findsOneWidget);
    expect(find.text('새로 만들기'), findsOneWidget);

    // Mobile layout (< 800px) renders bottom navigation bar with all 8 tabs
    tester.view.physicalSize = const Size(500, 840);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mobile_bottom_nav')), findsOneWidget);
    expect(find.byKey(const Key('mobile_tab_0')), findsOneWidget);
    expect(find.byKey(const Key('mobile_tab_7')), findsOneWidget);
  });

  testWidgets('toggles dashboard timetable mode between 내 수업 시간표 and 담임 학급 시간표',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Verify quick-launch cards exist
    expect(find.byKey(const Key('firebase_oauth_card')), findsOneWidget);
    expect(find.byKey(const Key('cloud_connect_card')), findsOneWidget);

    // Default mode: 내 수업 시간표 (no hardcoded dummy subjects)
    expect(find.text('내 수업 시간표 요약'), findsOneWidget);
    expect(find.textContaining('통합과학'), findsNothing);

    // Switch to 담임 학급 시간표
    final homeroomChip = find.byKey(const Key('timetable_mode_homeroom'));
    await tester.ensureVisible(homeroomChip);
    await tester.tap(homeroomChip);
    await tester.pumpAndSettle();

    expect(find.text('2학년 3반 담임 학급 시간표'), findsOneWidget);
    expect(find.textContaining('한국사'), findsNothing);

    // Switch back to 내 수업 시간표
    final myTeachingChip = find.byKey(const Key('timetable_mode_my_teaching'));
    await tester.ensureVisible(myTeachingChip);
    await tester.tap(myTeachingChip);
    await tester.pumpAndSettle();

    expect(find.text('내 수업 시간표 요약'), findsOneWidget);
  });

  testWidgets(
      'filters Drive files/archive by type, supports quick-create, and cascades 32-hex TBP delete',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 8: 파일 · 판서함
    await tester.tap(find.byKey(const Key('sidebar_tab_7')));
    await tester.pumpAndSettle();

    // Check 401 refresh status check button
    await tester.tap(find.byKey(const Key('drive_refresh_check_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('401 자동 갱신 준비 완료'), findsOneWidget);

    // Verify all 6 filter chips exist
    for (final chipLabel in const [
      '전체',
      'PDF',
      'PPT',
      'HWP',
      'TBP 교과서',
      '판서',
    ]) {
      expect(find.byKey(Key('archive_filter_$chipLabel')), findsOneWidget);
    }

    // Filter by PDF
    final pdfChip = find.byKey(const Key('archive_filter_PDF'));
    await tester.ensureVisible(pdfChip);
    await tester.tap(pdfChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_item_drive_pdf_003')), findsOneWidget);
    expect(find.byKey(const Key('archive_item_drive_ppt_004')), findsNothing);

    // Filter by PPT
    final pptChip = find.byKey(const Key('archive_filter_PPT'));
    await tester.ensureVisible(pptChip);
    await tester.tap(pptChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_item_drive_ppt_004')), findsOneWidget);
    expect(find.byKey(const Key('archive_item_drive_hwp_005')), findsNothing);

    // Filter by HWP
    final hwpChip = find.byKey(const Key('archive_filter_HWP'));
    await tester.ensureVisible(hwpChip);
    await tester.tap(hwpChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_item_drive_hwp_005')), findsOneWidget);

    // Filter by 판서
    final boardChip = find.byKey(const Key('archive_filter_판서'));
    await tester.ensureVisible(boardChip);
    await tester.tap(boardChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_item_drive_pen_002')), findsOneWidget);

    // Filter by TBP 교과서 and test 32-hex TBP cascade delete
    final tbpChip = find.byKey(const Key('archive_filter_TBP 교과서'));
    await tester.ensureVisible(tbpChip);
    await tester.tap(tbpChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_item_drive_tbp_001')), findsOneWidget);
    expect(find.textContaining('32-hex TBP'), findsWidgets);

    final deleteTbpBtn = find.byKey(const Key('archive_delete_drive_tbp_001'));
    await tester.ensureVisible(deleteTbpBtn);
    await tester.tap(deleteTbpBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('archive_item_drive_tbp_001')), findsNothing);
    expect(find.byKey(const Key('cascade_delete_status_banner')), findsOneWidget);
    expect(find.textContaining('32-hex TBP 연쇄 삭제 완료'), findsWidgets);

    // Quick-create a new 빈 판서 card
    final quickBoardBtn = find.byKey(const Key('quick_create_board'));
    await tester.ensureVisible(quickBoardBtn);
    await tester.tap(quickBoardBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('새 빈 판서'), findsOneWidget);
  });

  testWidgets('prunes expired (>48h) notices on load and shows 48h expiry badges',
      (WidgetTester tester) async {
    final now = DateTime.now();
    final expiredNotice = SchoolNoticeItem(
      id: 'notice_expired',
      category: '공지',
      title: '48시간 만료된 이전 공지',
      content: '자동 정리 대상',
      dateLabel: '2026-12-01',
      createdAtIso: now.subtract(const Duration(hours: 60)).toIso8601String(),
      expiresAtIso: now.subtract(const Duration(hours: 12)).toIso8601String(),
    );
    final activeNotice = SchoolNoticeItem(
      id: 'notice_active',
      category: '행사',
      title: '유효한 학부모 공개수업 공지',
      content: '48시간 이내 활성 공지',
      dateLabel: '2026-12-07',
      createdAtIso: now.subtract(const Duration(hours: 2)).toIso8601String(),
      expiresAtIso: now.add(const Duration(hours: 46)).toIso8601String(),
    );

    SharedPreferences.setMockInitialValues({
      'bodock_teacher_web_notices_v1': jsonEncode([
        expiredNotice.toJson(),
        activeNotice.toJson(),
      ]),
    });

    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 4: 수행평가 · 공지
    await tester.tap(find.byKey(const Key('sidebar_tab_3')));
    await tester.pumpAndSettle();

    expect(find.text('유효한 학부모 공개수업 공지'), findsOneWidget);
    expect(find.text('48시간 만료된 이전 공지'), findsNothing);
    expect(find.textContaining('만료 1건 정리됨'), findsOneWidget);
    expect(find.textContaining('48h 만료 ·'), findsOneWidget);
  });

  testWidgets(
      'adds a timetable adjustment and persists via BodockTimetableAdjustmentService',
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

  testWidgets(
      'copies formatted Korean timetable announcement to clipboard with one tap',
      (WidgetTester tester) async {
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,
        (MethodCall call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        copiedText = args?['text']?.toString();
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 5: 시간표 조정
    await tester.tap(find.byKey(const Key('sidebar_tab_4')));
    await tester.pumpAndSettle();

    // Initially disabled when no adjustments exist
    final copyBtnFinder =
        find.byKey(const Key('timetable_copy_announcement_button'));
    expect(copyBtnFinder, findsOneWidget);
    expect(find.text('공지문 복사'), findsOneWidget);

    // Add an adjustment
    await tester.enterText(
      find.byKey(const Key('timetable_subject_field')),
      '화학 I',
    );
    await tester.enterText(
      find.byKey(const Key('timetable_note_field')),
      '실험실 이동 수업',
    );

    final submitBtn = find.byKey(const Key('timetable_submit_button'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    // Tap one-tap 공지문 복사 button
    await tester.ensureVisible(copyBtnFinder);
    await tester.tap(copyBtnFinder);
    await tester.pumpAndSettle();

    expect(copiedText, isNotNull);
    expect(copiedText, contains('[보독고등학교 시간표 조정 안내]'));
    expect(copiedText, contains('[보강] 2학년 3반 · 월요일 1교시 · 화학 I'));
    expect(copiedText, contains('담당: 테스트 선생님'));
    expect(copiedText, contains('실험실 이동 수업'));
    expect(find.textContaining('클립보드에 복사되었습니다'), findsOneWidget);
  });

  testWidgets(
      'searches and binds a textbook cover via BodockTextbookLookupService',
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

  testWidgets(
      'adds a special room reservation and persists via BodockSpecialRoomService',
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

  testWidgets(
      'renders live today special room visiting-class timetable preview via BodockSpecialRoomTimetableResolver',
      (WidgetTester tester) async {
    await setDesktopViewport(tester);

    await tester.pumpWidget(
      const BodockTeacherWebApp(session: testSession),
    );
    await tester.pumpAndSettle();

    // Navigate to Tab 7: 특별실 관리
    await tester.tap(find.byKey(const Key('sidebar_tab_6')));
    await tester.pumpAndSettle();

    final previewCard =
        find.byKey(const Key('special_room_visiting_preview_card'));
    expect(previewCard, findsOneWidget);
    expect(find.text('오늘 특별실 방문 학급 시간표'), findsOneWidget);

    // Enter teacher abbreviation -> live reverse-lookup populates visiting classes
    final abbrField = find.byKey(const Key('special_room_teacher_abbr_field'));
    await tester.ensureVisible(abbrField);
    await tester.enterText(abbrField, '김지호');
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: previewCard, matching: find.text('1학년 2반')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewCard, matching: find.text('과학')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewCard, matching: find.text('2학년 3반')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewCard, matching: find.text('통합과학')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewCard, matching: find.text('정규')),
      findsNWidgets(2),
    );

    // Switch room type to 3 (reservableSpecialRoom) and add a reservation for today
    final reservableChip = find.byKey(const Key('special_room_type_3'));
    await tester.ensureVisible(reservableChip);
    await tester.tap(reservableChip);
    await tester.pumpAndSettle();

    final roomField = find.byKey(const Key('special_res_room_field'));
    await tester.ensureVisible(roomField);
    await tester.enterText(roomField, 'AI 정보실');

    final subjectField = find.byKey(const Key('special_res_subject_field'));
    await tester.ensureVisible(subjectField);
    await tester.enterText(subjectField, '로봇공학 특강');

    final submitBtn = find.byKey(const Key('special_res_submit_button'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    // Reservation overrides 3교시 in the live visiting-class preview table
    expect(
      find.descendant(of: previewCard, matching: find.text('로봇공학 특강')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: previewCard, matching: find.text('예약')),
      findsOneWidget,
    );
  });
}
