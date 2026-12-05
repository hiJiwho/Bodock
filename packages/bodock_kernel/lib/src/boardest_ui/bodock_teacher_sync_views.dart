import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

const String _kRtdbBaseUrl =
    'https://jiwhosboardest-default-rtdb.firebaseio.com';

/// MealCallDock (`mod-mealcall-teacher`) — Teacher Real-Time Meal Call Console.
/// Sends live Firebase RTDB meal calls to:
/// `https://jiwhosboardest-default-rtdb.firebaseio.com/calls/$schoolId/${grade}_$classNo.json`
/// (matching classroom `EatDock`).
class BodockMealCallTeacherView extends StatefulWidget {
  const BodockMealCallTeacherView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BodockMealCallTeacherView> createState() =>
      _BodockMealCallTeacherViewState();
}

class _BodockMealCallTeacherViewState extends State<BodockMealCallTeacherView> {
  final TextEditingController _messageCtrl = TextEditingController(
    text: '지금 급식실로 질서 있게 이동해 주세요!',
  );

  bool _allClasses = false;
  int _targetGrade = 1;
  int _targetClass = 1;
  bool _sending = false;
  final List<Map<String, dynamic>> _history = [];

  static const List<String> _presets = [
    '지금 급식실로 질서 있게 이동해 주세요!',
    '배식 시작되었습니다. 1열로 이동해 주세요.',
    '잔반 줄이기 캠페인! 먹을 만큼만 받아 주세요.',
    '배식 마감 10분 전입니다. 아직 식사 전인 학생은 이동해 주세요.',
  ];

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  @override
  void initState() {
    super.initState();
    _targetGrade = widget.manager.grade;
    _targetClass = widget.manager.classNo;
    _loadHistory();
  }

  @override
  void dispose() {
    _messageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final saved = await widget.manager.syscalls
          .kvGet('mod-mealcall-teacher', 'history_v1');
      if (saved is List && mounted) {
        setState(() {
          _history
            ..clear()
            ..addAll(
              saved.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
            );
        });
      }
    } catch (_) {}
  }

  Future<void> _sendMealCall() async {
    final msg = _messageCtrl.text.trim().isEmpty
        ? '지금 급식실로 이동해 주세요!'
        : _messageCtrl.text.trim();

    setState(() => _sending = true);
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final targetKey = _allClasses ? 'ALL' : '${_targetGrade}_$_targetClass';
    final targetLabel =
        _allClasses ? '전체 학급' : '$_targetGrade학년 $_targetClass반';
    final sender = widget.manager.teacherName.isNotEmpty
        ? widget.manager.teacherName
        : '교사';

    final payload = <String, dynamic>{
      'schoolId': _effectiveSchoolId,
      'target': targetKey,
      'targetLabel': targetLabel,
      'grade': _allClasses ? 0 : _targetGrade,
      'classNo': _allClasses ? 0 : _targetClass,
      'message': msg,
      'sender': sender,
      'sentAt': now.millisecondsSinceEpoch,
      'timeLabel': hhmm,
      'active': true,
    };

    var rtdbSynced = false;
    try {
      final endpoint = Uri.parse(
        '$_kRtdbBaseUrl/calls/${Uri.encodeComponent(_effectiveSchoolId)}/$targetKey.json',
      );
      final resp = await http
          .put(
            endpoint,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      rtdbSynced = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      rtdbSynced = false;
    }

    try {
      await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'schoolCode': _effectiveSchoolId,
        'targetClass': _allClasses ? 'ALL' : '$_targetGrade-$_targetClass',
        'message': msg,
      });
    } catch (_) {}

    final record = {
      ...payload,
      'synced': rtdbSynced,
    };

    if (!mounted) return;
    setState(() {
      _sending = false;
      _history.insert(0, record);
      if (_history.length > 15) _history.removeLast();
    });
    await widget.manager.syscalls
        .kvSet('mod-mealcall-teacher', 'history_v1', _history);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          rtdbSynced
              ? '$targetLabel 급식 호출 실시간 전송 완료! ($hhmm)'
              : '$targetLabel 급식 호출 로컬 기록 완료 (오프라인)',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor:
            rtdbSynced ? BodockColors.orange : BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetPath = _allClasses
        ? 'calls/$_effectiveSchoolId/ALL.json'
        : 'calls/$_effectiveSchoolId/${_targetGrade}_$_targetClass.json';

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BodockModuleHeader(
              moduleId: 'mod-mealcall-teacher',
              title: 'MealCallDock',
              subtitle:
                  '교사용 급식 호출 · RTDB 실시간 EatDock 연동 ($_effectiveSchoolId)',
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: BodockColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: BodockColors.orange.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '호출 대상 학급 선택',
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        selected: _allClasses,
                        onSelected: (v) => setState(() => _allClasses = v),
                        backgroundColor: BodockColors.card,
                        selectedColor:
                            BodockColors.orange.withValues(alpha: 0.25),
                        side: BorderSide(
                          color: _allClasses
                              ? BodockColors.orange
                              : BodockColors.border,
                        ),
                        label: Text(
                          '전체 학급 호출',
                          style: TextStyle(
                            color: _allClasses
                                ? BodockColors.orange
                                : BodockColors.textSecondary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (!_allClasses) ...[
                        _numberStepper(
                          label: '학년',
                          value: _targetGrade,
                          min: 1,
                          max: 6,
                          onChanged: (v) => setState(() => _targetGrade = v),
                        ),
                        _numberStepper(
                          label: '반',
                          value: _targetClass,
                          min: 1,
                          max: 15,
                          onChanged: (v) => setState(() => _targetClass = v),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '호출 안내 문구',
                    style: TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _presets.map((preset) {
                      return ActionChip(
                        backgroundColor: BodockColors.card,
                        side: const BorderSide(color: BodockColors.border),
                        label: Text(
                          preset,
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 12,
                          ),
                        ),
                        onPressed: () =>
                            setState(() => _messageCtrl.text = preset),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _messageCtrl,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: BodockColors.background,
                      hintText: '교실 전자칠판 EatDock에 표시할 급식 호출 문구...',
                      hintStyle:
                          const TextStyle(color: BodockColors.textSecondary),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: BodockColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'RTDB 경로: /$targetPath',
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _sending ? null : _sendMealCall,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockColors.orange,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.campaign_rounded),
                      label: Text(
                        _allClasses
                            ? '전체 학급 급식 호출 전송'
                            : '$_targetGrade학년 $_targetClass반 급식 호출 전송',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildHistoryCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '최근 급식 호출 기록 (${_history.length}건)',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_history.isEmpty)
            const Text(
              '아직 전송된 급식 호출 기록이 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ..._history.map((item) {
              final synced = item['synced'] == true;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BodockColors.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      synced
                          ? Icons.cloud_done_rounded
                          : Icons.schedule_rounded,
                      size: 18,
                      color: synced ? BodockColors.success : BodockColors.warning,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '[${item['targetLabel'] ?? item['target']}] ${item['message'] ?? ''}',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item['timeLabel'] ?? ''} · ${item['sender'] ?? '교사'}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _numberStepper({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// MsgDock (`mod-msgdock-teacher`) — Teacher Instant Classroom Notes & Announcements.
/// Sends live Firebase RTDB messages to:
/// `https://jiwhosboardest-default-rtdb.firebaseio.com/messages/$schoolId/${grade}_$classNo.json`
/// and displays sent history with priority badges (`긴급` / `일반`).
class BodockMsgDockTeacherView extends StatefulWidget {
  const BodockMsgDockTeacherView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BodockMsgDockTeacherView> createState() =>
      _BodockMsgDockTeacherViewState();
}

class _BodockMsgDockTeacherViewState extends State<BodockMsgDockTeacherView> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  bool _allClasses = false;
  int _targetGrade = 1;
  int _targetClass = 1;
  String _priority = 'normal'; // 'normal' (일반) | 'urgent' (긴급)
  bool _sending = false;
  final List<Map<String, dynamic>> _sentHistory = [];

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  @override
  void initState() {
    super.initState();
    _targetGrade = widget.manager.grade;
    _targetClass = widget.manager.classNo;
    _loadSentHistory();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSentHistory() async {
    try {
      final saved = await widget.manager.syscalls
          .kvGet('mod-msgdock-teacher', 'history_v1');
      if (saved is List && mounted) {
        setState(() {
          _sentHistory
            ..clear()
            ..addAll(
              saved.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
            );
        });
      }
    } catch (_) {}
  }

  Future<void> _sendMessage() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) return;

    setState(() => _sending = true);
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final targetKey = _allClasses ? 'ALL' : '${_targetGrade}_$_targetClass';
    final targetLabel =
        _allClasses ? '전체 학급' : '$_targetGrade학년 $_targetClass반';
    final sender = widget.manager.teacherName.isNotEmpty
        ? widget.manager.teacherName
        : '교사';

    final payload = <String, dynamic>{
      'id': 'msg_${now.millisecondsSinceEpoch}',
      'schoolId': _effectiveSchoolId,
      'target': targetKey,
      'targetLabel': targetLabel,
      'title': title.isNotEmpty ? title : '교실 안내 쪽지',
      'body': body,
      'priority': _priority,
      'priorityLabel': _priority == 'urgent' ? '긴급' : '일반',
      'sender': sender,
      'sentAt': now.millisecondsSinceEpoch,
      'timeLabel': hhmm,
    };

    var rtdbSynced = false;
    try {
      final endpoint = Uri.parse(
        '$_kRtdbBaseUrl/messages/${Uri.encodeComponent(_effectiveSchoolId)}/$targetKey.json',
      );
      final resp = await http
          .post(
            endpoint,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      rtdbSynced = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      rtdbSynced = false;
    }

    try {
      await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
        'schoolCode': _effectiveSchoolId,
        'targetClass': _allClasses ? 'ALL' : '$_targetGrade-$_targetClass',
        'message':
            '[${payload['priorityLabel']}] ${payload['title']}${body.isNotEmpty ? ' — $body' : ''}',
        'sender': sender,
      });
    } catch (_) {}

    final record = {
      ...payload,
      'synced': rtdbSynced,
    };

    if (!mounted) return;
    setState(() {
      _sending = false;
      _sentHistory.insert(0, record);
      if (_sentHistory.length > 20) _sentHistory.removeLast();
      _titleCtrl.clear();
      _bodyCtrl.clear();
    });
    await widget.manager.syscalls
        .kvSet('mod-msgdock-teacher', 'history_v1', _sentHistory);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          rtdbSynced
              ? '$targetLabel 교실 쪽지 실시간 전송 완료! ($hhmm)'
              : '$targetLabel 교실 쪽지 로컬 저장 완료 (오프라인)',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor:
            _priority == 'urgent' ? BodockColors.danger : BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetPath = _allClasses
        ? 'messages/$_effectiveSchoolId/ALL.json'
        : 'messages/$_effectiveSchoolId/${_targetGrade}_$_targetClass.json';

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BodockModuleHeader(
              moduleId: 'mod-msgdock-teacher',
              title: 'MsgDock',
              subtitle:
                  '교사용 교실 쪽지 · 긴급/일반 알림 실시간 전송 ($_effectiveSchoolId)',
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: BodockColors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: BodockColors.primary.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        selected: _allClasses,
                        onSelected: (v) => setState(() => _allClasses = v),
                        backgroundColor: BodockColors.card,
                        selectedColor:
                            BodockColors.primary.withValues(alpha: 0.25),
                        side: BorderSide(
                          color: _allClasses
                              ? BodockColors.cyan
                              : BodockColors.border,
                        ),
                        label: Text(
                          '전체 학급',
                          style: TextStyle(
                            color: _allClasses
                                ? BodockColors.cyan
                                : BodockColors.textSecondary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (!_allClasses) ...[
                        _stepper('학년', _targetGrade, 1, 6,
                            (v) => setState(() => _targetGrade = v)),
                        _stepper('반', _targetClass, 1, 15,
                            (v) => setState(() => _targetClass = v)),
                      ],
                      ChoiceChip(
                        selected: _priority == 'normal',
                        onSelected: (_) => setState(() => _priority = 'normal'),
                        backgroundColor: BodockColors.card,
                        selectedColor:
                            BodockColors.cyan.withValues(alpha: 0.22),
                        side: BorderSide(
                          color: _priority == 'normal'
                              ? BodockColors.cyan
                              : BodockColors.border,
                        ),
                        label: Text(
                          '일반',
                          style: TextStyle(
                            color: _priority == 'normal'
                                ? BodockColors.cyan
                                : BodockColors.textSecondary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      ChoiceChip(
                        selected: _priority == 'urgent',
                        onSelected: (_) => setState(() => _priority = 'urgent'),
                        backgroundColor: BodockColors.card,
                        selectedColor:
                            BodockColors.danger.withValues(alpha: 0.24),
                        side: BorderSide(
                          color: _priority == 'urgent'
                              ? BodockColors.danger
                              : BodockColors.border,
                        ),
                        label: Text(
                          '긴급',
                          style: TextStyle(
                            color: _priority == 'urgent'
                                ? BodockColors.danger
                                : BodockColors.textSecondary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _titleCtrl,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: BodockColors.background,
                      hintText: '쪽지 제목 (예: 4교시 이동수업 안내)',
                      hintStyle:
                          const TextStyle(color: BodockColors.textSecondary),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: BodockColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _bodyCtrl,
                    maxLines: 3,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: BodockColors.background,
                      hintText: '교실 화면에 표시할 상세 내용을 입력하세요...',
                      hintStyle:
                          const TextStyle(color: BodockColors.textSecondary),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: BodockColors.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'RTDB 경로: /$targetPath',
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _sending ? null : _sendMessage,
                      style: FilledButton.styleFrom(
                        backgroundColor: _priority == 'urgent'
                            ? BodockColors.danger
                            : BodockColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded),
                      label: Text(
                        _priority == 'urgent' ? '긴급 교실 쪽지 전송' : '교실 쪽지 전송',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildSentHistory(),
          ],
        ),
      ),
    );
  }

  Widget _buildSentHistory() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '전송한 쪽지 내역 (${_sentHistory.length}건)',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_sentHistory.isEmpty)
            const Text(
              '아직 전송한 교실 쪽지가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ..._sentHistory.map((item) {
              final isUrgent = item['priority'] == 'urgent';
              final badgeColor =
                  isUrgent ? BodockColors.danger : BodockColors.cyan;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isUrgent
                        ? BodockColors.danger.withValues(alpha: 0.45)
                        : BodockColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isUrgent ? '긴급' : '일반',
                            style: TextStyle(
                              color: badgeColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item['title']?.toString() ?? '',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          '${item['targetLabel'] ?? ''} · ${item['timeLabel'] ?? ''}',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                    if ((item['body']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        item['body'].toString(),
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _stepper(
    String label,
    int value,
    int min,
    int max,
    ValueChanged<int> onChanged,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
