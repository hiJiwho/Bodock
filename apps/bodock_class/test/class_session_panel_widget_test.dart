import 'dart:io';

import 'package:bodock_class/features/common/class_session_banner.dart';
import 'package:bodock_class/features/teacher/class_session_panel.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// R62 ClassSessionPanel/ClassSessionBanner 위젯 테스트용 인메모리 서비스.
class _FakeClassSessionService extends BodockClassSessionService {
  _FakeClassSessionService() {
    nowMs = DateTime.now().millisecondsSinceEpoch;
  }

  late int nowMs;

  int createCalls = 0;
  int regenerateCalls = 0;
  int updatePromptCalls = 0;
  int fetchSessionCalls = 0;
  int resetCalls = 0;
  int endCalls = 0;
  int publicReadCalls = 0;
  bool disposed = false;

  String? lastAuthToken;
  String? lastTeacherUid;
  String? lastSchoolCode;
  String? lastClassKey;
  String? lastTitle;
  String? lastQuestion;
  BodockClassSessionPromptType? lastPromptType;
  List<String>? lastOptions;
  bool? lastClearResponses;
  List<BodockClassSessionParticipant>? lastResetParticipants;

  BodockClassSessionSnapshot? publicSession;
  BodockClassSessionSnapshot? liveSession;

  BodockClassSessionSnapshot buildSnapshot({
    String joinCode = '482913',
    String status = 'active',
    String title = '2학년 3반 수학 퀴즈',
    BodockClassSessionPromptType type = BodockClassSessionPromptType.ox,
    String question = '준비가 되었으면 O를 눌러 주세요!',
    List<String>? options,
    int? expiresAt,
    List<BodockClassSessionParticipant> participants = const [],
    List<BodockClassSessionResponse> responses = const [],
  }) {
    return BodockClassSessionSnapshot(
      schoolCode: lastSchoolCode ?? '7081508',
      classKey: lastClassKey ?? '2-3',
      sessionId: 'sess_test_1',
      joinCode: joinCode,
      title: title,
      status: status,
      createdAt: nowMs,
      updatedAt: nowMs,
      expiresAt: expiresAt ?? nowMs + 4 * 60 * 60 * 1000,
      prompt: BodockClassSessionPrompt(
        id: 'q_1',
        type: type,
        question: question,
        options:
            options ?? BodockClassSessionService.defaultOptionsFor(type),
        updatedAt: nowMs,
      ),
      participants: participants,
      responses: responses,
    );
  }

  @override
  Future<BodockClassSessionSnapshot> createSession({
    required String schoolCode,
    required String classKey,
    String title = '실시간 학급 참여',
    BodockClassSessionPromptType promptType = BodockClassSessionPromptType.ox,
    String question = '준비가 되었으면 O를 눌러 주세요!',
    List<String>? options,
    String? authToken,
    String? preferredJoinCode,
    String? teacherUid,
  }) async {
    createCalls++;
    lastSchoolCode = schoolCode;
    lastClassKey = classKey;
    lastTitle = title;
    lastQuestion = question;
    lastPromptType = promptType;
    lastOptions = options;
    lastAuthToken = authToken;
    lastTeacherUid = teacherUid;
    final participant = BodockClassSessionParticipant(
      participantId: 'st_1',
      nickname: '김학생',
      joinedAt: nowMs,
      handRaised: true,
      handRaisedAt: nowMs,
    );
    final response = BodockClassSessionResponse(
      participantId: 'st_1',
      nickname: '김학생',
      answer: 'O',
      promptId: 'q_1',
      submittedAt: nowMs,
    );
    final snap = buildSnapshot(
      type: promptType,
      question: question,
      options: options,
      participants: <BodockClassSessionParticipant>[participant],
      responses: <BodockClassSessionResponse>[response],
    );
    liveSession = snap;
    return snap;
  }

  @override
  Future<BodockClassSessionSnapshot> regenerateCode({
    required BodockClassSessionSnapshot session,
    String? authToken,
    String? nextJoinCode,
    String? teacherUid,
  }) async {
    regenerateCalls++;
    lastAuthToken = authToken;
    lastTeacherUid = teacherUid;
    final next = session.copyWith(joinCode: '731502');
    liveSession = next;
    return next;
  }

  @override
  Future<BodockClassSessionSnapshot> updatePrompt({
    required BodockClassSessionSnapshot session,
    required BodockClassSessionPromptType type,
    required String question,
    List<String>? options,
    bool clearResponses = true,
    String? authToken,
  }) async {
    updatePromptCalls++;
    lastPromptType = type;
    lastQuestion = question;
    lastOptions = options;
    lastClearResponses = clearResponses;
    lastAuthToken = authToken;
    final next = session.copyWith(
      prompt: BodockClassSessionPrompt(
        id: 'q_2',
        type: type,
        question: question,
        options: options ?? BodockClassSessionService.defaultOptionsFor(type),
        updatedAt: nowMs + 1000,
      ),
      responses:
          clearResponses ? const <BodockClassSessionResponse>[] : null,
      updatedAt: nowMs + 1000,
    );
    liveSession = next;
    return next;
  }

  @override
  Future<BodockClassSessionSnapshot?> fetchSession(
    String schoolCode,
    String classKey, {
    String? authToken,
  }) async {
    fetchSessionCalls++;
    lastSchoolCode = schoolCode;
    lastClassKey = classKey;
    lastAuthToken = authToken;
    return liveSession;
  }

  @override
  Future<BodockClassSessionSnapshot?> fetchPublicSession(
    String schoolCode,
    String classKey,
  ) async {
    publicReadCalls++;
    lastSchoolCode = schoolCode;
    lastClassKey = classKey;
    return publicSession;
  }

  @override
  Future<void> resetResponses({
    required String schoolCode,
    required String classKey,
    List<BodockClassSessionParticipant> participants =
        const <BodockClassSessionParticipant>[],
    String? authToken,
  }) async {
    resetCalls++;
    lastResetParticipants = participants;
    lastAuthToken = authToken;
  }

  @override
  Future<BodockClassSessionSnapshot> endSession({
    required BodockClassSessionSnapshot session,
    String? authToken,
  }) async {
    endCalls++;
    lastAuthToken = authToken;
    final ended = session.copyWith(status: 'ended', updatedAt: nowMs + 2000);
    liveSession = ended;
    return ended;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// R61이 추가할 `teacherAuthIdToken` / `teacherAuthUid` 게터를 미리 가진 매니저
/// (R60 베이스에서 R61 인터페이스와의 자동 연결을 검증).
class _R61InterfaceManager extends BodockModuleManager {
  @override
  String get teacherAuthIdToken => 'r61-teacher-id-token';
  @override
  String get teacherAuthUid => 'r61-teacher-uid';
}

Future<BodockModuleManager> _makeManager(
  WidgetTester tester, {
  String role = 'teacher',
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final manager = BodockModuleManager();
  addTearDown(manager.dispose);
  await tester.runAsync(() async {
    await manager.saveOobeProfile(
      role: role,
      schoolName: '양동중학교',
      schoolId: '7081508',
      grade: 2,
      classNo: 3,
      teacherName: '김지후',
    );
  });
  return manager;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _enterText(WidgetTester tester, Key key, String text) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  required BodockModuleManager manager,
  required _FakeClassSessionService service,
  String? authToken,
  String? teacherUid,
  Duration pollInterval = const Duration(seconds: 6),
}) async {
  // 패널 전체(활성 카드 + 질문 제어 + 참여 현황 + 종료 버튼)가 스크롤 없이 보이도록
  // 테스트 표면을 넉넉히 잡는다.
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ClassSessionPanel(
          manager: manager,
          service: service,
          authToken: authToken,
          teacherUid: teacherUid,
          pollInterval: pollInterval,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('토큰 없음 → 교사 Google 로그인 필요 안내 + 세션 열기 비활성', (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(tester, manager: manager, service: fake);

    expect(find.byKey(const Key('class_session_login_required')), findsOneWidget);
    expect(find.text('교사 Google 로그인 필요'), findsOneWidget);
    final createBtn = tester.widget<FilledButton>(
      find.byKey(const Key('class_session_create_button')),
    );
    expect(createBtn.onPressed, isNull);
    expect(find.byKey(const Key('class_session_join_code')), findsNothing);
    expect(fake.createCalls, 0);

    await tester.pumpWidget(const SizedBox());
    expect(fake.disposed, isTrue);
  });

  testWidgets('토큰 주입 → 세션 열기 → createSession 인자 검증 + 6자리 코드·QR 표시',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
    );

    expect(find.byKey(const Key('class_session_login_required')), findsNothing);
    await _enterText(
      tester,
      const Key('class_session_title_field'),
      '2학년 3반 수학 퀴즈',
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    expect(fake.createCalls, 1);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(fake.lastTeacherUid, 'teacher-uid-1');
    expect(fake.lastSchoolCode, '7081508');
    expect(fake.lastClassKey, '2-3');
    expect(fake.lastTitle, '2학년 3반 수학 퀴즈');
    expect(fake.lastPromptType, BodockClassSessionPromptType.ox);

    final codeText = tester.widget<SelectableText>(
      find.byKey(const Key('class_session_join_code')),
    );
    expect(codeText.data, '482913');
    final qr = tester.widget<BodockLocalQrView>(
      find.byKey(const Key('class_session_qr')),
    );
    expect(qr.data, BodockDomains.studentJoinUrl('482913'));
    expect(find.byKey(const Key('class_session_join_url')), findsOneWidget);
    expect(find.byKey(const Key('class_session_summary')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('class_session_summary'))).data,
      '참가자 1명 · 응답 1건 · 손들기 1명',
    );
    expect(find.byKey(const Key('class_session_participant_st_1')), findsOneWidget);
    expect(find.text('김학생 ✋'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(fake.disposed, isTrue);
  });

  testWidgets('입장 코드 재발급 → 확인 다이얼로그 → regenerateCode 호출 + 새 코드 표시',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    await _tapKey(tester, const Key('class_session_regenerate_button'));
    await _settle(tester);
    expect(
      find.text('기존 6자리 코드는 즉시 사용할 수 없게 되고 새 코드가 발급됩니다.'),
      findsOneWidget,
    );
    expect(fake.regenerateCalls, 0);

    await tester.tap(find.text('재발급'));
    await _settle(tester);

    expect(fake.regenerateCalls, 1);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(fake.lastTeacherUid, 'teacher-uid-1');
    final codeText = tester.widget<SelectableText>(
      find.byKey(const Key('class_session_join_code')),
    );
    expect(codeText.data, '731502');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('질문 4종 전환(객관식) + 질문 보내기 → updatePrompt(clearResponses:true) 호출',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    // 4종 유형 세그먼트가 모두 존재한다.
    for (final type in BodockClassSessionPromptType.values) {
      expect(find.text(type.label), findsOneWidget);
    }
    expect(find.byKey(const Key('class_session_option_0')), findsNothing);

    final choiceFinder = find.text('객관식 퀴즈');
    await tester.ensureVisible(choiceFinder);
    await tester.pump();
    await tester.tap(choiceFinder);
    await tester.pump();

    expect(find.byKey(const Key('class_session_option_0')), findsOneWidget);
    expect(find.byKey(const Key('class_session_option_3')), findsOneWidget);

    await _enterText(tester, const Key('class_session_question_field'), '다음 중 소수는?');
    await _enterText(tester, const Key('class_session_option_0'), '2');
    await _enterText(tester, const Key('class_session_option_1'), '4');
    await _enterText(tester, const Key('class_session_option_2'), '6');
    await _enterText(tester, const Key('class_session_option_3'), '9');

    await _tapKey(tester, const Key('class_session_send_prompt_button'));
    await _settle(tester);
    expect(find.text('기존 응답을 지우고 새 질문을 보낼까요?'), findsOneWidget);

    await tester.tap(find.text('보내기'));
    await _settle(tester);

    expect(fake.updatePromptCalls, 1);
    expect(fake.lastPromptType, BodockClassSessionPromptType.choice);
    expect(fake.lastQuestion, '다음 중 소수는?');
    expect(fake.lastOptions, <String>['2', '4', '6', '9']);
    expect(fake.lastClearResponses, isTrue);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(
      tester
          .widget<Text>(find.byKey(const Key('class_session_current_prompt')))
          .data,
      '현재 질문: 다음 중 소수는?',
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('응답 초기화 → 확인 다이얼로그 → resetResponses 호출 + 로컬 현황 초기화',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    await _tapKey(tester, const Key('class_session_reset_button'));
    await _settle(tester);
    expect(find.text('모든 학생 응답과 손들기를 초기화할까요?'), findsOneWidget);

    await tester.tap(find.text('초기화'));
    await _settle(tester);

    expect(fake.resetCalls, 1);
    expect(fake.lastResetParticipants, hasLength(1));
    expect(fake.lastResetParticipants!.first.handRaised, isTrue);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(
      tester.widget<Text>(find.byKey(const Key('class_session_summary'))).data,
      '참가자 1명 · 응답 0건 · 손들기 0명',
    );
    expect(find.text('김학생 ✋'), findsNothing);
    expect(find.text('김학생'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('세션 종료 → 확인 다이얼로그 → endSession 호출 + 종료 상태 + 폴링 중지',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
      pollInterval: const Duration(seconds: 1),
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    await _tapKey(tester, const Key('class_session_end_button'));
    await _settle(tester);
    expect(find.text('세션을 종료하면 학생들은 더 이상 입장할 수 없습니다.'), findsOneWidget);

    await tester.tap(find.text('종료'));
    await _settle(tester);

    expect(fake.endCalls, 1);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(find.byKey(const Key('class_session_ended_notice')), findsOneWidget);
    expect(find.text('세션이 종료되었습니다'), findsWidgets);
    expect(find.byKey(const Key('class_session_join_code')), findsNothing);

    final afterEnd = fake.fetchSessionCalls;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(fake.fetchSessionCalls, afterEnd);

    await tester.pumpWidget(const SizedBox());
    expect(fake.disposed, isTrue);
  });

  testWidgets('6초 폴링으로 참여 현황 갱신 + dispose 시 타이머 정리(추가 호출 0)',
      (tester) async {
    final manager = await _makeManager(tester);
    final fake = _FakeClassSessionService();
    await _pumpPanel(
      tester,
      manager: manager,
      service: fake,
      authToken: 'teacher-id-token',
      teacherUid: 'teacher-uid-1',
      pollInterval: const Duration(seconds: 1),
    );
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);
    expect(fake.createCalls, 1);
    final baseline = fake.fetchSessionCalls;

    // 다음 폴링에서 학생이 하나 더 입장한 스냅샷을 돌려준다.
    final joined = BodockClassSessionParticipant(
      participantId: 'st_2',
      nickname: '박학생',
      joinedAt: fake.nowMs + 500,
    );
    fake.liveSession = fake.liveSession!.copyWith(
      participants: <BodockClassSessionParticipant>[
        ...fake.liveSession!.participants,
        joined,
      ],
    );

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(fake.fetchSessionCalls, baseline + 1);
    expect(fake.lastAuthToken, 'teacher-id-token');
    expect(
      tester.widget<Text>(find.byKey(const Key('class_session_summary'))).data,
      '참가자 2명 · 응답 1건 · 손들기 1명',
    );
    expect(find.byKey(const Key('class_session_participant_st_2')), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(fake.fetchSessionCalls, baseline + 2);

    // 위젯 제거 → 타이머 취소·서비스 dispose, 이후 추가 호출 없음 (누수 0).
    await tester.pumpWidget(const SizedBox());
    expect(fake.disposed, isTrue);
    final afterDispose = fake.fetchSessionCalls;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(fake.fetchSessionCalls, afterDispose);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R61 teacherAuthIdToken/teacherAuthUid 게터가 있으면 주입 없이도 자동으로 읽는다',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final manager = _R61InterfaceManager();
    addTearDown(manager.dispose);
    await tester.runAsync(() async {
      await manager.saveOobeProfile(
        role: 'teacher',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 2,
        classNo: 3,
        teacherName: '김지후',
      );
    });
    final fake = _FakeClassSessionService();
    await _pumpPanel(tester, manager: manager, service: fake);

    expect(find.byKey(const Key('class_session_login_required')), findsNothing);
    await _tapKey(tester, const Key('class_session_create_button'));
    await _settle(tester);

    expect(fake.createCalls, 1);
    expect(fake.lastAuthToken, 'r61-teacher-id-token');
    expect(fake.lastTeacherUid, 'r61-teacher-uid');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ClassSessionBanner: 공개 조회(fetchPublicSession)로 활성 세션 코드·QR·질문 표시 + 확대 다이얼로그',
      (tester) async {
    final manager = await _makeManager(tester, role: 'class');
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final fake = _FakeClassSessionService();
    fake.publicSession = fake.buildSnapshot(
      joinCode: '482913',
      question: '준비가 되었으면 O를 눌러 주세요!',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassSessionBanner(
            manager: manager,
            service: fake,
            pollInterval: const Duration(seconds: 1),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(fake.publicReadCalls, 1);
    expect(fake.lastSchoolCode, '7081508');
    expect(fake.lastClassKey, '2-3');
    expect(find.byKey(const Key('class_session_banner')), findsOneWidget);
    final codeText = tester.widget<Text>(
      find.byKey(const Key('class_session_banner_code')),
    );
    expect(codeText.data, '482913');
    final qr = tester.widget<BodockLocalQrView>(
      find.byKey(const Key('class_session_banner_qr')),
    );
    expect(qr.data, BodockDomains.studentJoinUrl('482913'));
    expect(find.textContaining('준비가 되었으면'), findsOneWidget);

    // 배너 탭 → 전자칠판용 확대 다이얼로그(큰 코드·큰 QR·URL).
    await tester.tap(find.byKey(const Key('class_session_banner')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('닫기'), findsOneWidget);
    expect(find.byType(BodockLocalQrView), findsNWidgets(2));
    await tester.tap(find.text('닫기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('닫기'), findsNothing);

    // 6초(테스트 1초) 주기 공개 재조회.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(fake.publicReadCalls, 2);

    await tester.pumpWidget(const SizedBox());
    expect(fake.disposed, isTrue);
    final afterDispose = fake.publicReadCalls;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(fake.publicReadCalls, afterDispose);
  });

  testWidgets('ClassSessionBanner: 활성 세션 없음/종료/만료 → 표시하지 않음(SizedBox.shrink)',
      (tester) async {
    final manager = await _makeManager(tester, role: 'class');
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final fake = _FakeClassSessionService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClassSessionBanner(
            manager: manager,
            service: fake,
            pollInterval: const Duration(seconds: 1),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(fake.publicReadCalls, 1);
    expect(find.byKey(const Key('class_session_banner')), findsNothing);
    expect(find.byType(BodockLocalQrView), findsNothing);

    // 종료된 세션 → 미표시.
    fake.publicSession = fake.buildSnapshot(status: 'ended');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(fake.publicReadCalls, 2);
    expect(find.byKey(const Key('class_session_banner')), findsNothing);

    // 만료된 활성 세션 → 미표시.
    fake.publicSession = fake.buildSnapshot(
      expiresAt: fake.nowMs - 1000,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(fake.publicReadCalls, 3);
    expect(find.byKey(const Key('class_session_banner')), findsNothing);

    // 정상 활성 세션 → 표시.
    fake.publicSession = fake.buildSnapshot(joinCode: '665544');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byKey(const Key('class_session_banner')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('class_session_banner_code')))
          .data,
      '665544',
    );

    await tester.pumpWidget(const SizedBox());
  });

  test('bodock_class_shell 이 교사 학생 참여 빠른 실행과 교실 ClassSessionBanner 를 배선한다', () {
    final source =
        File('lib/screens/bodock_class_shell.dart').readAsStringSync();
    expect(source, contains("label: '학생 참여'"));
    expect(source, contains('onTap: _openClassSessionPanel'));
    expect(source, contains("title: const Text('학생 무가입 실시간 참여')"));
    expect(source, contains('ClassSessionPanel(manager: _manager)'));
    expect(source, contains('ClassSessionBanner(manager: _manager)'));
    expect(source, contains("_manager.userRole == 'class'"));
  });
}
