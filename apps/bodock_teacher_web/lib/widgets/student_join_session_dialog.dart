import 'dart:async';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/teacher_console_models.dart';
import 'console_widgets.dart';

/// Responsive modal dialog for running a no-signup student participation session
/// with a 6-digit code + QR code and live response aggregation (O-1).
class StudentJoinSessionDialog extends StatefulWidget {
  const StudentJoinSessionDialog({
    super.key,
    required this.session,
    this.service,
    this.pollInterval = const Duration(seconds: 4),
  });

  final TeacherSession session;
  final BodockClassSessionService? service;
  final Duration pollInterval;

  @override
  State<StudentJoinSessionDialog> createState() =>
      _StudentJoinSessionDialogState();
}

class _StudentJoinSessionDialogState extends State<StudentJoinSessionDialog> {
  late final BodockClassSessionService _service;
  late final bool _ownsService;

  final TextEditingController _titleController = TextEditingController(
    text: '실시간 학급 참여',
  );
  final TextEditingController _questionController = TextEditingController(
    text: '오늘 수업 준비가 되었으면 O를 눌러 주세요!',
  );
  final TextEditingController _optionsController = TextEditingController(
    text: '1번, 2번, 3번, 4번',
  );

  BodockClassSessionPromptType _promptType = BodockClassSessionPromptType.ox;
  BodockClassSessionSnapshot? _activeSession;
  bool _busy = false;
  int _sessionGeneration = 0;
  String? _statusMessage;
  bool _statusIsError = false;
  Timer? _pollTimer;

  String get _classKey => BodockClassSessionService.buildClassKey(
    widget.session.homeroomGrade,
    widget.session.homeroomClass,
  );

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _service = widget.service ?? BodockClassSessionService();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _titleController.dispose();
    _questionController.dispose();
    _optionsController.dispose();
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  List<String> _parsedOptions() {
    if (_promptType == BodockClassSessionPromptType.choice) {
      final parsed = _optionsController.text
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .take(6)
          .toList(growable: false);
      if (parsed.isNotEmpty) return parsed;
    }
    return BodockClassSessionService.defaultOptionsFor(_promptType);
  }

  void _startPolling() {
    _pollTimer?.cancel();
    if (widget.pollInterval <= Duration.zero) return;
    _pollTimer = Timer.periodic(widget.pollInterval, (_) {
      if (_activeSession?.isActive == true && !_busy) {
        _refreshSession(silent: true);
      }
    });
  }

  Future<void> _startSession() async {
    final gen = ++_sessionGeneration;
    setState(() => _busy = true);
    try {
      final created = await _service.createSession(
        schoolCode: widget.session.normalizedSchoolCode,
        classKey: _classKey,
        title: _titleController.text.trim(),
        promptType: _promptType,
        question: _questionController.text.trim(),
        options: _parsedOptions(),
        authToken: widget.session.activeRtdbAuthToken,
      );
      if (!mounted || gen != _sessionGeneration) return;
      setState(() {
        _activeSession = created;
      });
      _startPolling();
      _setStatus('참여 세션이 시작되었습니다. 학생들에게 6자리 코드 또는 QR을 안내해 주세요.');
    } catch (err) {
      _setStatus(
        '세션을 시작하지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshSession({bool silent = false}) async {
    final current = _activeSession;
    if (current == null) return;
    final gen = _sessionGeneration;
    if (!silent) setState(() => _busy = true);
    try {
      final fresh = await _service.fetchSession(
        current.schoolCode,
        current.classKey,
        authToken: widget.session.activeRtdbAuthToken,
      );
      if (!mounted || gen != _sessionGeneration) return;
      if (fresh != null && fresh.sessionId == current.sessionId) {
        setState(() => _activeSession = fresh);
        if (!silent) _setStatus('참가자 및 응답 현황을 새로고침했습니다.');
      }
    } catch (err) {
      if (!silent) {
        _setStatus(
          '현황을 불러오지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
          isError: true,
        );
      }
    } finally {
      if (!silent && mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updatePrompt() async {
    final current = _activeSession;
    if (current == null) return;
    final gen = _sessionGeneration;
    setState(() => _busy = true);
    try {
      final updated = await _service.updatePrompt(
        session: current,
        type: _promptType,
        question: _questionController.text.trim(),
        options: _parsedOptions(),
        clearResponses: true,
        authToken: widget.session.activeRtdbAuthToken,
      );
      if (!mounted || gen != _sessionGeneration) return;
      setState(() => _activeSession = updated);
      _setStatus('새 질문을 전송하고 이전 응답을 초기화했습니다.');
    } catch (err) {
      _setStatus(
        '질문을 갱신하지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _regenerateCode() async {
    final current = _activeSession;
    if (current == null) return;
    final gen = _sessionGeneration;
    setState(() => _busy = true);
    try {
      final updated = await _service.regenerateCode(
        session: current,
        authToken: widget.session.activeRtdbAuthToken,
      );
      if (!mounted || gen != _sessionGeneration) return;
      setState(() => _activeSession = updated);
      _setStatus('새 6자리 코드(${updated.joinCode})가 발급되었습니다.');
    } catch (err) {
      _setStatus(
        '코드를 재발급하지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmResetResponses() async {
    final current = _activeSession;
    if (current == null) return;
    final gen = _sessionGeneration;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BodockColors.surface,
        title: const Text(
          '응답 초기화',
          style: TextStyle(color: BodockColors.textPrimary),
        ),
        content: const Text(
          '현재까지 수집된 학생 응답과 손들기 표시를 모두 초기화할까요?',
          style: TextStyle(color: BodockColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('초기화'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || gen != _sessionGeneration) return;

    setState(() => _busy = true);
    try {
      await _service.resetResponses(
        schoolCode: current.schoolCode,
        classKey: current.classKey,
        participants: current.participants,
        authToken: widget.session.activeRtdbAuthToken,
      );
      if (!mounted || gen != _sessionGeneration) return;
      await _refreshSession(silent: true);
      if (!mounted || gen != _sessionGeneration) return;
      _setStatus('학생 응답과 손들기를 초기화했습니다.');
    } catch (err) {
      _setStatus(
        '응답을 초기화하지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endSession() async {
    final current = _activeSession;
    if (current == null) return;
    _sessionGeneration++;
    setState(() => _busy = true);
    try {
      final ended = await _service.endSession(
        session: current,
        authToken: widget.session.activeRtdbAuthToken,
      );
      _pollTimer?.cancel();
      if (!mounted) return;
      setState(() => _activeSession = ended);
      _setStatus('참여 세션을 종료하고 6자리 코드를 비활성화했습니다.');
    } catch (err) {
      _setStatus(
        '세션을 종료하지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeSession;
    final summary = active == null
        ? null
        : BodockClassSessionService.aggregateResponses(active);

    return Dialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: BodockColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.groups_2_rounded,
                    color: BodockColors.success,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '학생 무가입 코드 · QR 참여 세션',
                          style: TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${widget.session.schoolName} · ${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반 (계정·실명 수집 없음)',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: BodockColors.textSecondary,
                    ),
                  ),
                ],
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: (_statusIsError
                            ? BodockColors.danger
                            : BodockColors.success)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (_statusIsError
                              ? BodockColors.danger
                              : BodockColors.success)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      color: _statusIsError
                          ? BodockColors.danger
                          : BodockColors.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildPromptConfigCard(active),
                      if (active != null && summary != null) ...[
                        const SizedBox(height: 14),
                        _buildLiveSessionPanel(active, summary),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPromptConfigCard(BodockClassSessionSnapshot? active) {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '세션 · 질문 설정',
            style: TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: BodockClassSessionPromptType.values.map((type) {
              return ChoiceChip(
                key: Key('student_join_type_${type.wireValue}'),
                label: Text(type.label),
                selected: _promptType == type,
                onSelected: _busy
                    ? null
                    : (_) {
                        setState(() => _promptType = type);
                      },
              );
            }).toList(growable: false),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('student_join_question_input'),
            controller: _questionController,
            maxLength: BodockClassSessionService.maxQuestionLength,
            style: const TextStyle(color: BodockColors.textPrimary),
            decoration: const InputDecoration(
              labelText: '학생 화면에 표시할 질문',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          if (_promptType == BodockClassSessionPromptType.choice) ...[
            const SizedBox(height: 10),
            TextField(
              key: const Key('student_join_options_input'),
              controller: _optionsController,
              style: const TextStyle(color: BodockColors.textPrimary),
              decoration: const InputDecoration(
                labelText: '객관식 보기 (쉼표로 구분, 최대 6개)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (active == null || !active.isActive)
                FilledButton.icon(
                  key: const Key('student_join_start_button'),
                  onPressed: _busy ? null : _startSession,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 46),
                    backgroundColor: BodockColors.success,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('참여 세션 시작 (코드 · QR 발급)'),
                )
              else ...[
                FilledButton.icon(
                  key: const Key('student_join_update_prompt_button'),
                  onPressed: _busy ? null : _updatePrompt,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 46),
                  ),
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: const Text('질문 반영 · 새 투표'),
                ),
                OutlinedButton.icon(
                  key: const Key('student_join_refresh_button'),
                  onPressed: _busy ? null : () => _refreshSession(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 46),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('현황 새로고침'),
                ),
                OutlinedButton.icon(
                  key: const Key('student_join_regen_code_button'),
                  onPressed: _busy ? null : _regenerateCode,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 46),
                  ),
                  icon: const Icon(Icons.password_rounded, size: 18),
                  label: const Text('코드 재발급'),
                ),
                OutlinedButton.icon(
                  key: const Key('student_join_reset_responses_button'),
                  onPressed: _busy ? null : _confirmResetResponses,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 46),
                  ),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('응답 초기화'),
                ),
                FilledButton.icon(
                  key: const Key('student_join_end_button'),
                  onPressed: _busy ? null : _endSession,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 46),
                    backgroundColor: BodockColors.danger,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text('세션 종료'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveSessionPanel(
    BodockClassSessionSnapshot active,
    BodockClassSessionSummary summary,
  ) {
    final qrBox = ConsoleCard(
      borderColor: (active.isActive ? BodockColors.success : BodockColors.border)
          .withValues(alpha: 0.55),
      child: Column(
        children: [
          ConsoleBadge(
            label: active.isActive ? '진행 중 · 학생 무가입 입장 가능' : '세션 종료됨',
            color: active.isActive ? BodockColors.success : BodockColors.danger,
            icon: active.isActive ? Icons.wifi_tethering_rounded : Icons.stop,
          ),
          const SizedBox(height: 10),
          SelectableText(
            active.joinCode,
            key: const Key('student_join_code_text'),
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 34,
              fontWeight: FontWeight.w900,
              letterSpacing: 6,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: BodockLocalQrView(
              key: const Key('student_join_qr_view'),
              data: active.joinUrl,
              size: 168,
            ),
          ),
          const SizedBox(height: 10),
          SelectableText(
            active.joinUrl,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: BodockColors.cyan,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: active.joinUrl));
              _setStatus('학생 참여 링크를 복사했습니다: ${active.joinUrl}');
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('참여 링크 복사'),
          ),
        ],
      ),
    );

    final tallyBox = ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ConsoleBadge(
                label: '참가자 ${summary.participantCount}명',
                color: BodockColors.primary,
                icon: Icons.people_alt_rounded,
              ),
              ConsoleBadge(
                label: '응답 ${summary.responseCount}건',
                color: BodockColors.success,
                icon: Icons.poll_rounded,
              ),
              ConsoleBadge(
                label: '손들기 ${summary.handRaisedCount}명',
                color: BodockColors.orange,
                icon: Icons.pan_tool_rounded,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            active.prompt.question.isEmpty
                ? '현재 질문이 없습니다.'
                : active.prompt.question,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (active.prompt.type == BodockClassSessionPromptType.shortAnswer)
            if (summary.shortAnswers.isEmpty)
              const Text(
                '아직 제출된 단답형 응답이 없습니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 13,
                ),
              )
            else
              ...summary.shortAnswers.map(
                (resp) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BodockColors.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BodockColors.border),
                    ),
                    child: Row(
                      children: [
                        Text(
                          resp.nickname,
                          style: const TextStyle(
                            color: BodockColors.cyan,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            resp.answer,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
          else
            ...summary.optionCounts.entries.map((entry) {
              final total = summary.responseCount == 0
                  ? 1
                  : summary.responseCount;
              final ratio = (entry.value / total).clamp(0.0, 1.0);
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          entry.key,
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${entry.value}명',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: summary.responseCount == 0 ? 0 : ratio,
                        minHeight: 10,
                        backgroundColor: BodockColors.card,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          BodockColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          if (active.participants.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              '참여 학생 (닉네임 · 번호)',
              style: TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: active.participants.map((p) {
                return Chip(
                  avatar: p.handRaised
                      ? const Icon(
                          Icons.pan_tool_rounded,
                          size: 16,
                          color: BodockColors.orange,
                        )
                      : null,
                  label: Text(p.nickname),
                );
              }).toList(growable: false),
            ),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 660) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 260, child: qrBox),
              const SizedBox(width: 14),
              Expanded(child: tallyBox),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            qrBox,
            const SizedBox(height: 14),
            tallyBox,
          ],
        );
      },
    );
  }
}
