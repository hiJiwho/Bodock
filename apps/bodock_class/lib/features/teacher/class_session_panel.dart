import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';

/// 교사 실계정 Firebase Auth 세션 인증 값 (`teacherAuthIdToken` + `teacherAuthUid`).
///
/// R61에서 `BodockModuleManager.teacherAuthIdToken` / `teacherAuthUid` 게터가
/// 추가된다. R60 베이스에서는 [ClassSessionPanel.authToken] ·
/// [ClassSessionPanel.teacherUid] 파라미터(또는 [ClassSessionPanel.authResolver])
/// 로 주입할 수 있고, R61이 머지되면 기본 리더가 매니저 게터를 자동으로 읽는다.
class ClassSessionAuth {
  const ClassSessionAuth({this.idToken = '', this.teacherUid = ''});

  final String idToken;
  final String teacherUid;

  /// 숨김 교실 계정(`…@<school>.bodock.local`) 토큰은 규칙이 거부하므로
  /// 실계정 idToken과 그 uid가 둘 다 있어야 세션 쓰기가 가능하다.
  bool get isComplete =>
      idToken.trim().isNotEmpty && teacherUid.trim().isNotEmpty;
}

/// 교사 세션 인증 값 해석기. 기본 구현은 명시 파라미터 → R61 매니저 게터 순.
typedef ClassSessionAuthResolver = ClassSessionAuth Function(
  BodockModuleManager manager,
);

/// R61 게터(`teacherAuthIdToken` / `teacherAuthUid`)를 R60 베이스에서도
/// 컴파일 오류 없이 읽는다. 아직 게터가 없으면(R60) 빈 문자열을 돌려주고
/// 호출부가 명시 토큰 주입/로그인 안내로 처리한다.
String _readManagerTeacherAuthString(
  BodockModuleManager manager, {
  required bool uid,
}) {
  final dynamic dynamicManager = manager;
  try {
    final Object? value = uid
        ? dynamicManager.teacherAuthUid
        : dynamicManager.teacherAuthIdToken;
    return value is String ? value.trim() : '';
  } on NoSuchMethodError {
    // R60 베이스에는 R61 게터가 아직 없다 — 명시 파라미터/리졸버 경로를 쓴다.
    return '';
  }
}

/// 교사용 실시간 학급 참여 세션 콘솔 (Track 87 SPEC §4).
///
/// - 세션 열기 / 6자리 코드·QR(`BodockLocalQrView`) / 재발급 / 질문 4종 전환 /
///   응답 초기화 / 종료 / 참여 현황(6초 폴링, dispose 시 타이머 정리).
/// - 교사 실계정 토큰(`teacherAuthIdToken` + `teacherAuthUid`)이 없으면
///   숨김 교실 토큰으로 시도하지 않고 "교사 Google 로그인 필요" 안내를 띄운다.
class ClassSessionPanel extends StatefulWidget {
  const ClassSessionPanel({
    super.key,
    required this.manager,
    this.service,
    this.authToken,
    this.teacherUid,
    this.authResolver,
    this.pollInterval = const Duration(seconds: 6),
  });

  final BodockModuleManager manager;

  /// 테스트/스테이징 주입용 서비스 (없으면 내부 생성·dispose).
  final BodockClassSessionService? service;

  /// R60 베이스 토큰 주입 경로. R61 머지 후에는 비워 두면 매니저 게터를 읽는다.
  final String? authToken;
  final String? teacherUid;
  final ClassSessionAuthResolver? authResolver;
  final Duration pollInterval;

  @override
  State<ClassSessionPanel> createState() => _ClassSessionPanelState();
}

class _ClassSessionPanelState extends State<ClassSessionPanel> {
  late final BodockClassSessionService _service;
  final TextEditingController _titleCtrl =
      TextEditingController(text: '실시간 학급 참여');
  final TextEditingController _questionCtrl =
      TextEditingController(text: '준비가 되었으면 O를 눌러 주세요!');
  final List<TextEditingController> _optionCtrls = <TextEditingController>[
    TextEditingController(text: '1번'),
    TextEditingController(text: '2번'),
    TextEditingController(text: '3번'),
    TextEditingController(text: '4번'),
  ];

  BodockClassSessionPromptType _promptType = BodockClassSessionPromptType.ox;
  BodockClassSessionSnapshot? _session;
  bool _busy = false;
  bool _signingIn = false;
  bool _refreshing = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? BodockClassSessionService();
  }

  @override
  void dispose() {
    _stopPolling();
    _service.dispose();
    _titleCtrl.dispose();
    _questionCtrl.dispose();
    for (final c in _optionCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  String get _schoolCode {
    final m = widget.manager;
    final raw = m.schoolCode.trim().isNotEmpty
        ? m.schoolCode.trim()
        : m.schoolId.trim();
    return raw.toLowerCase();
  }

  String get _classKey => BodockClassSessionService.buildClassKey(
        widget.manager.grade,
        widget.manager.classNo,
      );

  ClassSessionAuth _currentAuth() {
    final resolver = widget.authResolver;
    if (resolver != null) {
      return resolver(widget.manager);
    }
    final explicitToken = (widget.authToken ?? '').trim();
    final explicitUid = (widget.teacherUid ?? '').trim();
    if (explicitToken.isNotEmpty || explicitUid.isNotEmpty) {
      return ClassSessionAuth(
        idToken: explicitToken,
        teacherUid: explicitUid,
      );
    }
    return ClassSessionAuth(
      idToken: _readManagerTeacherAuthString(widget.manager, uid: false),
      teacherUid: _readManagerTeacherAuthString(widget.manager, uid: true),
    );
  }

  String _sanitizeError(Object error) {
    final raw = BodockErrorSanitizer.sanitize(error);
    if (raw.contains('(401)') || raw.contains('(403)')) {
      return '$raw · 교사 로그인 토큰이 만료되었거나 권한이 없습니다. '
          '교사 Google 로그인을 다시 시도해 주세요.';
    }
    return raw;
  }

  List<String>? _selectedOptions() {
    if (_promptType != BodockClassSessionPromptType.choice) return null;
    return _optionCtrls
        .map((c) => c.text.trim())
        .where((o) => o.isNotEmpty)
        .toList(growable: false);
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  void _startPolling() {
    _stopPolling();
    final session = _session;
    if (session == null || !session.isActive) return;
    _poll = Timer.periodic(widget.pollInterval, (_) => _refreshSession());
  }

  Future<void> _refreshSession() async {
    if (!mounted || _refreshing) return;
    final session = _session;
    if (session == null || !session.isActive) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    _refreshing = true;
    try {
      final next = await _service.fetchSession(
        session.schoolCode,
        session.classKey,
        authToken: auth.idToken,
      );
      if (!mounted) return;
      if (next == null) return;
      if (!next.isActive || next.isExpiredAt()) {
        _stopPolling();
        setState(() {
          _session = next.copyWith(status: 'ended');
        });
        return;
      }
      setState(() => _session = next);
    } catch (e) {
      if (!mounted) return;
      final safe = _sanitizeError(e);
      if (safe.contains('(401)') || safe.contains('(403)')) {
        _stopPolling();
        setState(() => _error = safe);
      } else {
        debugPrint('[ClassSessionPanel] poll failed: $safe');
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String actionLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _create() async {
    if (_busy) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final snapshot = await _service.createSession(
        schoolCode: _schoolCode,
        classKey: _classKey,
        title: _titleCtrl.text.trim(),
        promptType: _promptType,
        question: _questionCtrl.text.trim(),
        options: _selectedOptions(),
        authToken: auth.idToken,
        teacherUid: auth.teacherUid,
      );
      if (!mounted) return;
      setState(() {
        _session = snapshot;
        _busy = false;
      });
      messenger?.showSnackBar(
        SnackBar(content: Text('세션을 열었습니다 · 코드 ${snapshot.joinCode}')),
      );
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _sanitizeError(e);
      });
    }
  }

  Future<void> _regenerate() async {
    final session = _session;
    if (session == null || _busy) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    final ok = await _confirm(
      title: '입장 코드 재발급',
      message: '기존 6자리 코드는 즉시 사용할 수 없게 되고 새 코드가 발급됩니다.',
      actionLabel: '재발급',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await _service.regenerateCode(
        session: session,
        authToken: auth.idToken,
        teacherUid: auth.teacherUid,
      );
      if (!mounted) return;
      setState(() {
        _session = next;
        _busy = false;
      });
      messenger?.showSnackBar(
        SnackBar(content: Text('새 입장 코드 · ${next.joinCode}')),
      );
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _sanitizeError(e);
      });
    }
  }

  Future<void> _sendPrompt() async {
    final session = _session;
    if (session == null || _busy) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    final question = _questionCtrl.text.trim();
    if (question.isEmpty) {
      setState(() => _error = '질문 내용을 입력해 주세요.');
      return;
    }
    final ok = await _confirm(
      title: '질문 보내기',
      message: '기존 응답을 지우고 새 질문을 보낼까요?',
      actionLabel: '보내기',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = await _service.updatePrompt(
        session: session,
        type: _promptType,
        question: question,
        options: _selectedOptions(),
        clearResponses: true,
        authToken: auth.idToken,
      );
      if (!mounted) return;
      setState(() {
        _session = next;
        _busy = false;
      });
      messenger?.showSnackBar(
        const SnackBar(content: Text('새 질문을 보냈습니다.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _sanitizeError(e);
      });
    }
  }

  Future<void> _resetResponses() async {
    final session = _session;
    if (session == null || _busy) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    final ok = await _confirm(
      title: '응답 초기화',
      message: '모든 학생 응답과 손들기를 초기화할까요?',
      actionLabel: '초기화',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.resetResponses(
        schoolCode: session.schoolCode,
        classKey: session.classKey,
        participants: session.participants,
        authToken: auth.idToken,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _session = session.copyWith(
          responses: const <BodockClassSessionResponse>[],
          participants: session.participants
              .map(
                (p) => p.handRaised
                    ? BodockClassSessionParticipant(
                        participantId: p.participantId,
                        nickname: p.nickname,
                        joinedAt: p.joinedAt,
                      )
                    : p,
              )
              .toList(growable: false),
        );
      });
      messenger?.showSnackBar(
        const SnackBar(content: Text('응답을 초기화했습니다.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _sanitizeError(e);
      });
    }
  }

  Future<void> _endSession() async {
    final session = _session;
    if (session == null || _busy) return;
    final auth = _currentAuth();
    if (!auth.isComplete) return;
    final ok = await _confirm(
      title: '세션 종료',
      message: '세션을 종료하면 학생들은 더 이상 입장할 수 없습니다.',
      actionLabel: '종료',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ended = await _service.endSession(
        session: session,
        authToken: auth.idToken,
      );
      if (!mounted) return;
      _stopPolling();
      setState(() {
        _session = ended;
        _busy = false;
      });
      messenger?.showSnackBar(
        const SnackBar(content: Text('세션이 종료되었습니다')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _sanitizeError(e);
      });
    }
  }

  Future<void> _handleTeacherGoogleLogin() async {
    if (_signingIn) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _signingIn = true);
    try {
      final result = await widget.manager.startTeacherGoogleLogin(
        loginPortalBaseUrl: BodockDomains.loginPortalBaseUrl,
      );
      if (!mounted) return;
      final ok = result.success || widget.manager.isTeacherSignedIn;
      final msg = ok
          ? '교사 Google 계정이 연결되었습니다.'
          : (result.error?.trim().isNotEmpty == true
              ? BodockErrorSanitizer.sanitize(result.error!.trim())
              : 'Google 로그인이 취소되었거나 완료되지 않았습니다.');
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Google 로그인 오류: ${BodockErrorSanitizer.sanitize(e)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  String _remainingLabel(BodockClassSessionSnapshot session) {
    if (session.expiresAt <= 0) return '제한 없음';
    final diff = session.expiresAt - DateTime.now().millisecondsSinceEpoch;
    if (diff <= 0) return '만료됨';
    final totalMinutes = diff ~/ 60000;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return hours > 0 ? '$hours시간 $minutes분' : '$minutes분';
  }

  Widget _buildPromptTypeSelector() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SegmentedButton<BodockClassSessionPromptType>(
        key: const Key('class_session_prompt_type_selector'),
        segments: [
          for (final type in BodockClassSessionPromptType.values)
            ButtonSegment<BodockClassSessionPromptType>(
              value: type,
              label: Text(type.label),
            ),
        ],
        selected: <BodockClassSessionPromptType>{_promptType},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;
          setState(() => _promptType = selection.first);
        },
      ),
    );
  }

  List<Widget> _buildOptionFields() {
    return [
      const SizedBox(height: 8),
      const Text('보기 (최대 4개)', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      for (var i = 0; i < _optionCtrls.length; i++) ...[
        TextField(
          key: Key('class_session_option_$i'),
          controller: _optionCtrls[i],
          maxLength: 60,
          decoration: InputDecoration(
            labelText: '보기 ${i + 1}',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
      ],
    ];
  }

  Widget _buildLoginRequiredCard() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BoardestCard(
        child: Column(
          key: const Key('class_session_login_required'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_person_rounded, color: BodockColors.warning),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '교사 Google 로그인 필요',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '학생 참여 세션과 응답 현황은 교사 실계정 로그인 후에만 열 수 있어요. '
              '숨김 교실 계정으로는 세션을 쓸 수 없습니다.',
            ),
            const SizedBox(height: 6),
            const Text(
              kBodockBrowserRequirementNotice,
              key: Key('class_session_browser_requirement_notice'),
              style: TextStyle(
                fontSize: 12.5,
                color: BodockColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('class_session_login_button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, kMinTouchTarget),
              ),
              onPressed: _signingIn ? null : _handleTeacherGoogleLogin,
              icon: const Icon(Icons.login_rounded),
              label: const Text('교사 Google 로그인'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        key: const Key('class_session_error'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: BodockColors.danger.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: BodockColors.danger.withValues(alpha: 0.6)),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, color: BodockColors.danger),
            const SizedBox(width: 8),
            Expanded(child: Text(_error ?? '')),
            TextButton(
              onPressed: () => setState(() => _error = null),
              child: const Text('닫기'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStartSessionCard(ClassSessionAuth auth) {
    final ended = _session != null && _session!.status == 'ended';
    return BoardestCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (ended) ...[
            const Row(
              key: Key('class_session_ended_notice'),
              children: [
                Icon(Icons.stop_circle_rounded, color: BodockColors.textSecondary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '세션이 종료되었습니다',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          const Text(
            '새 세션 시작',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '학교 ${_schoolCode.isEmpty ? '-' : _schoolCode} · 학급 $_classKey',
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('class_session_title_field'),
            controller: _titleCtrl,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: '세션 제목',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          const Text('질문 유형', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _buildPromptTypeSelector(),
          const SizedBox(height: 12),
          TextField(
            key: const Key('class_session_question_field'),
            controller: _questionCtrl,
            maxLength: 240,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '첫 질문',
              border: OutlineInputBorder(),
            ),
          ),
          if (_promptType == BodockClassSessionPromptType.choice)
            ..._buildOptionFields(),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('class_session_create_button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, kMinTouchTarget),
            ),
            onPressed: (!auth.isComplete || _busy) ? null : _create,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('세션 열기'),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveSessionCard(BodockClassSessionSnapshot session) {
    final remaining = _remainingLabel(session);
    return BoardestCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.qr_code_2_rounded, color: BodockColors.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  session.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: BodockColors.success.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: const Text(
                  '진행 중',
                  style: TextStyle(
                    color: BodockColors.success,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 20,
            runSpacing: 12,
            children: [
              Semantics(
                label: '학생 참여 코드 ${session.joinCode}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '학생 참여 코드',
                      style: TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    SelectableText(
                      session.joinCode,
                      key: const Key('class_session_join_code'),
                      style: const TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 4,
                      ),
                    ),
                    SelectableText(
                      session.joinUrl,
                      key: const Key('class_session_join_url'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '남은 시간 $remaining',
                      key: const Key('class_session_remaining'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              Semantics(
                label: '학생 참여 QR 코드',
                child: BodockLocalQrView(
                  key: const Key('class_session_qr'),
                  data: session.joinUrl,
                  size: 180,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPromptControlCard() {
    return BoardestCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '질문 제어',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          _buildPromptTypeSelector(),
          const SizedBox(height: 12),
          TextField(
            key: const Key('class_session_question_field'),
            controller: _questionCtrl,
            maxLength: 240,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '질문 내용',
              border: OutlineInputBorder(),
            ),
          ),
          if (_promptType == BodockClassSessionPromptType.choice)
            ..._buildOptionFields(),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const Key('class_session_send_prompt_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                ),
                onPressed: _busy ? null : _sendPrompt,
                icon: const Icon(Icons.send_rounded),
                label: const Text('질문 보내기'),
              ),
              OutlinedButton.icon(
                key: const Key('class_session_reset_button'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                ),
                onPressed: _busy ? null : _resetResponses,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('응답 초기화'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildParticipantsCard(BodockClassSessionSnapshot session) {
    final summary = BodockClassSessionService.aggregateResponses(session);
    final total = summary.optionCounts.values.fold<int>(0, (a, b) => a + b);
    return BoardestCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '참여 현황',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            '참가자 ${summary.participantCount}명 · 응답 ${summary.responseCount}건 · '
            '손들기 ${summary.handRaisedCount}명',
            key: const Key('class_session_summary'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (session.prompt.question.isNotEmpty) ...[
            Text(
              '현재 질문: ${session.prompt.question}',
              key: const Key('class_session_current_prompt'),
            ),
            const SizedBox(height: 8),
          ],
          if (session.prompt.type == BodockClassSessionPromptType.shortAnswer)
            for (final r in summary.shortAnswers)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('${r.nickname} · ${r.answer}'),
              )
          else
            for (final entry in summary.optionCounts.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: Text(entry.key, overflow: TextOverflow.ellipsis),
                    ),
                    Expanded(
                      child: LinearProgressIndicator(
                        value: total == 0 ? 0 : entry.value / total,
                        minHeight: 8,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 28,
                      child: Text('${entry.value}', textAlign: TextAlign.right),
                    ),
                  ],
                ),
              ),
          if (session.participants.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in session.participants)
                  Chip(
                    key: Key('class_session_participant_${p.participantId}'),
                    label: Text(p.handRaised ? '${p.nickname} ✋' : p.nickname),
                  ),
              ],
            ),
          ] else
            const Text(
              '아직 입장한 학생이 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _buildSessionActions() {
    return BoardestCard(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            key: const Key('class_session_regenerate_button'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, kMinTouchTarget),
            ),
            onPressed: _busy ? null : _regenerate,
            icon: const Icon(Icons.autorenew_rounded),
            label: const Text('입장 코드 재발급'),
          ),
          FilledButton.icon(
            key: const Key('class_session_end_button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, kMinTouchTarget),
              backgroundColor: BodockColors.danger,
            ),
            onPressed: _busy ? null : _endSession,
            icon: const Icon(Icons.stop_rounded),
            label: const Text('세션 종료'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = _currentAuth();
    final session = _session;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        if (!auth.isComplete) _buildLoginRequiredCard(),
        if (_error != null) _buildErrorCard(),
        if (session != null && session.isActive) ...[
          _buildActiveSessionCard(session),
          const SizedBox(height: 12),
          _buildPromptControlCard(),
          const SizedBox(height: 12),
          _buildParticipantsCard(session),
          const SizedBox(height: 12),
          _buildSessionActions(),
        ] else
          _buildStartSessionCard(auth),
      ],
    );
  }
}
