import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// Boardest Assessments & Class Notices View with KV persistence and D-Day badges.
class BoardestAssessmentView extends StatefulWidget {
  const BoardestAssessmentView({
    super.key,
    required this.manager,
    this.mode = 'student',
  });

  final BodockModuleManager manager;
  final String mode;

  @override
  State<BoardestAssessmentView> createState() => _BoardestAssessmentViewState();
}

class _BoardestAssessmentViewState extends State<BoardestAssessmentView> {
  static const String _kvNamespace = 'boardest_assessments';
  static const String _itemsKey = 'items';
  static const String _noticesKey = 'notices';

  static const Color _bgDark = BodockColors.background;
  static const Color _surfaceDark = BodockColors.surface;
  static const Color _cardDark = BodockColors.card;
  static const Color _cyan = BodockColors.cyan;
  static const Color _purple = BodockColors.primary;
  static const Color _orange = BodockColors.warning;
  static const Color _green = BodockColors.success;

  final TextEditingController _subjectCtrl = TextEditingController(text: '정보');
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _rangeCtrl = TextEditingController();
  final TextEditingController _noticeCtrl = TextEditingController();

  DateTime _selectedDueDate = DateTime.now().add(const Duration(days: 5));
  bool _isLoading = true;
  bool _showForms = false;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _notices = [];

  @override
  void initState() {
    super.initState();
    _showForms = widget.mode == 'teacher';
    _loadPersistedData();
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _titleCtrl.dispose();
    _rangeCtrl.dispose();
    _noticeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPersistedData() async {
    setState(() => _isLoading = true);
    try {
      final rawItems =
          await widget.manager.syscalls.kvGet(_kvNamespace, _itemsKey);
      final rawNotices =
          await widget.manager.syscalls.kvGet(_kvNamespace, _noticesKey);

      final parsedItems = <Map<String, dynamic>>[];
      if (rawItems is List) {
        for (final entry in rawItems) {
          if (entry is Map) {
            parsedItems.add(entry.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }

      if (parsedItems.isEmpty) {
        final now = DateTime.now();
        parsedItems.addAll([
          {
            'id': 'as_seed_1',
            'subject': '정보',
            'title': '알고리즘 순서도 작성 수행평가',
            'range': '교과서 42~58쪽 · 실습 유인물 2장',
            'dueDate': _formatDate(now.add(const Duration(days: 3))),
            'completed': false,
          },
          {
            'id': 'as_seed_2',
            'subject': '과학',
            'title': '산과 염기 중화반응 실험 보고서',
            'range': '실험실 안전 수칙 및 결과 분석표',
            'dueDate': _formatDate(now.add(const Duration(days: 7))),
            'completed': false,
          },
        ]);
        await widget.manager.syscalls
            .kvSet(_kvNamespace, _itemsKey, parsedItems);
      }

      final parsedNotices = <Map<String, dynamic>>[];
      if (rawNotices is List) {
        for (final entry in rawNotices) {
          if (entry is Map) {
            parsedNotices.add(entry.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
      if (parsedNotices.isEmpty) {
        parsedNotices.add({
          'id': 'notice_seed_1',
          'text': '내일 1교시 전까지 수행평가 준비물을 책상 위에 올려두세요.',
          'date': _formatDate(DateTime.now()),
          'author': '담임 교사',
        });
        await widget.manager.syscalls
            .kvSet(_kvNamespace, _noticesKey, parsedNotices);
      }

      try {
        final resp = await http
            .get(_assessmentsRtdbUri())
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode == 200 &&
            resp.body.isNotEmpty &&
            resp.body != 'null') {
          final decoded = jsonDecode(resp.body);
          final remoteList = decoded is Map ? decoded['items'] : decoded;
          if (remoteList is List && remoteList.isNotEmpty) {
            final existingIds =
                parsedItems.map((e) => e['id']?.toString()).toSet();
            for (final entry in remoteList) {
              if (entry is Map) {
                final mapped =
                    entry.map((k, v) => MapEntry(k.toString(), v));
                final id = mapped['id']?.toString();
                if (id == null || !existingIds.contains(id)) {
                  parsedItems.insert(0, mapped);
                }
              }
            }
          }
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _items = parsedItems;
        _notices = parsedNotices;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  static const String _rtdbBase =
      'https://jiwhosboardest-default-rtdb.firebaseio.com';

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  Uri _assessmentsRtdbUri() {
    final classKey = '${widget.manager.grade}_${widget.manager.classNo}';
    return Uri.parse(
      '$_rtdbBase/assessments/${Uri.encodeComponent(_effectiveSchoolId)}/$classKey.json',
    );
  }

  Future<void> _saveItems() async {
    await widget.manager.syscalls.kvSet(_kvNamespace, _itemsKey, _items);
    if (widget.mode == 'teacher') {
      try {
        await http
            .put(
              _assessmentsRtdbUri(),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'items': _items,
                'updatedAt': DateTime.now().millisecondsSinceEpoch,
                'schoolId': _effectiveSchoolId,
                'grade': widget.manager.grade,
                'classNo': widget.manager.classNo,
              }),
            )
            .timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
  }

  Future<void> _saveNotices() async {
    await widget.manager.syscalls.kvSet(_kvNamespace, _noticesKey, _notices);
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  int _daysUntil(String dateStr) {
    final parsed = DateTime.tryParse(dateStr);
    if (parsed == null) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    return due.difference(today).inDays;
  }

  String _dDayLabel(int diff) {
    if (diff == 0) return 'D-Day';
    if (diff > 0) return 'D-$diff';
    return 'D+${diff.abs()}';
  }

  Color _dDayColor(int diff, bool completed) {
    if (completed) return _green;
    if (diff <= 3) return _orange;
    if (diff <= 7) return _cyan;
    return _purple;
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDueDate,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDueDate = picked);
    }
  }

  Future<void> _addAssessment() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    final subject =
        _subjectCtrl.text.trim().isEmpty ? '공통' : _subjectCtrl.text.trim();
    final range = _rangeCtrl.text.trim();

    final newItem = {
      'id': 'as_${DateTime.now().millisecondsSinceEpoch}',
      'subject': subject,
      'title': title,
      'range': range,
      'dueDate': _formatDate(_selectedDueDate),
      'completed': false,
    };

    setState(() {
      _items.insert(0, newItem);
      _titleCtrl.clear();
      _rangeCtrl.clear();
    });
    await _saveItems();
    if (mounted) _showToast('수행평가가 등록되었습니다.', _cyan);
  }

  Future<void> _toggleCompleted(int index) async {
    setState(() {
      final current = _items[index]['completed'] == true;
      _items[index]['completed'] = !current;
    });
    await _saveItems();
  }

  Future<void> _deleteAssessment(int index) async {
    setState(() {
      _items.removeAt(index);
    });
    await _saveItems();
    if (mounted) _showToast('수행평가가 삭제되었습니다.', _orange);
  }

  Future<void> _sendNotice() async {
    final text = _noticeCtrl.text.trim();
    if (text.isEmpty) return;

    final notice = {
      'id': 'notice_${DateTime.now().millisecondsSinceEpoch}',
      'text': text,
      'date': _formatDate(DateTime.now()),
      'author': widget.mode == 'teacher' ? '교사 알림장' : '학급 알림장',
    };

    setState(() {
      _notices.insert(0, notice);
      _noticeCtrl.clear();
    });
    await _saveNotices();
    try {
      await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
        'targetClass': '${widget.manager.grade}-${widget.manager.classNo}',
        'message': '[알림장] $text',
        'sender': widget.mode == 'teacher' ? '교사' : '학급',
      });
    } catch (_) {}
    if (mounted) _showToast('알림장이 발송 및 저장되었습니다.', _green);
  }

  void _showToast(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style:
              const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final completedCount = _items.where((e) => e['completed'] == true).length;

    return Container(
      color: _bgDark,
      child: _isLoading
          ? const Center(child: CircularProgressIndicator(color: _cyan))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(completedCount),
                  const SizedBox(height: 16),
                  if (_showForms) ...[
                    _buildManagementForms(),
                    const SizedBox(height: 18),
                  ],
                  _buildAssessmentsSection(),
                  const SizedBox(height: 18),
                  _buildNoticesSection(),
                ],
              ),
            ),
    );
  }

  Widget _buildHeader(int completedCount) {
    final isTeacher = widget.mode == 'teacher';
    return BodockModuleHeader(
      moduleId: 'mod-assessment',
      title: isTeacher ? 'TaskDock · 교사 관리' : 'TaskDock',
      subtitle:
          '${widget.manager.grade}학년 ${widget.manager.classNo}반 · 수행평가 D-Day & 알림장 (완료 $completedCount/${_items.length})',
      trailing: [
        ElevatedButton.icon(
          onPressed: () => setState(() => _showForms = !_showForms),
          style: ElevatedButton.styleFrom(
            backgroundColor: _showForms ? _purple : _cyan,
            foregroundColor: _showForms ? Colors.white : Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: Icon(
            _showForms ? Icons.expand_less_rounded : Icons.add_rounded,
            size: 18,
          ),
          label: Text(
            _showForms ? '작성 폼 접기' : '추가 · 알림장',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }

  Widget _buildManagementForms() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < 720;
        final assessmentForm = _buildAddAssessmentCard();
        final noticeForm = _buildSendNoticeCard();
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              assessmentForm,
              const SizedBox(height: 14),
              noticeForm,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: assessmentForm),
            const SizedBox(width: 16),
            Expanded(flex: 5, child: noticeForm),
          ],
        );
      },
    );
  }

  Widget _buildAddAssessmentCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cyan.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.add_task_rounded, color: _cyan, size: 20),
              SizedBox(width: 8),
              Text(
                '수행평가 추가',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: _buildField(_subjectCtrl, '과목 (예: 국어, 수학)'),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: OutlinedButton.icon(
                  onPressed: _pickDueDate,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _cyan,
                    side: BorderSide(color: _cyan.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.calendar_today_rounded, size: 16),
                  label: Text(
                    '마감 ${_formatDate(_selectedDueDate)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildField(_titleCtrl, '수행평가 / 과제 제목'),
          const SizedBox(height: 10),
          _buildField(_rangeCtrl, '평가 범위 또는 준비물 (선택)'),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _addAssessment,
              style: ElevatedButton.styleFrom(
                backgroundColor: _cyan,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('수행평가 등록',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSendNoticeCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _purple.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.campaign_rounded, color: _purple, size: 20),
              SizedBox(width: 8),
              Text(
                '알림장 작성 / 발송',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noticeCtrl,
            maxLines: 4,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: '학생 및 교실 칠판으로 보낼 알림장 내용을 입력하세요...',
              hintStyle:
                  TextStyle(color: Colors.white.withValues(alpha: 0.4)),
              filled: true,
              fillColor: _bgDark,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _sendNotice,
              style: ElevatedButton.styleFrom(
                backgroundColor: _purple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.send_rounded, size: 17),
              label: const Text('알림장 발송',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(TextEditingController ctrl, String hint) {
    return TextField(
      controller: ctrl,
      style: const TextStyle(color: Colors.white, fontSize: 13.5),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.42)),
        filled: true,
        fillColor: _bgDark,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildAssessmentsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '예정된 수행평가 (D-Day)',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (_items.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                '등록된 수행평가가 없습니다.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
              ),
            ),
          )
        else
          ...List.generate(_items.length, (idx) {
            final item = _items[idx];
            final subject = item['subject']?.toString() ?? '공통';
            final title = item['title']?.toString() ?? '';
            final range = item['range']?.toString() ?? '';
            final dueDate = item['dueDate']?.toString() ?? '';
            final completed = item['completed'] == true;
            final diff = _daysUntil(dueDate);
            final badgeColor = _dDayColor(diff, completed);

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _cardDark,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: badgeColor.withValues(alpha: completed ? 0.25 : 0.45),
                ),
              ),
              child: Row(
                children: [
                  Checkbox(
                    value: completed,
                    activeColor: _green,
                    checkColor: Colors.black,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                    onChanged: (_) => _toggleCompleted(idx),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border:
                          Border.all(color: badgeColor.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      completed ? '완료' : _dDayLabel(diff),
                      style: TextStyle(
                        color: badgeColor,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _purple.withValues(alpha: 0.24),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                subject,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(
                                  color: completed
                                      ? Colors.white54
                                      : Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  decoration: completed
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          range.isNotEmpty
                              ? '$dueDate · $range'
                              : '마감일: $dueDate',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '삭제',
                    onPressed: () => _deleteAssessment(idx),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildNoticesSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.notifications_active_rounded,
                  color: _orange, size: 19),
              SizedBox(width: 8),
              Text(
                '학급 알림장',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_notices.isEmpty)
            Text(
              '등록된 알림장이 없습니다.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            )
          else
            ..._notices.map((n) {
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _cardDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _orange.withValues(alpha: 0.22)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n['text']?.toString() ?? '',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${n['author'] ?? '교사'} · ${n['date'] ?? ''}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.5),
                        fontSize: 11,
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
}
