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
  static const String _schoolNoticesKey = 'school_notices';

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
  final TextEditingController _schoolNoticeTitleCtrl = TextEditingController();
  final TextEditingController _schoolNoticeImageUrlCtrl =
      TextEditingController();
  final TextEditingController _schoolNoticeTeacherCtrl =
      TextEditingController();

  DateTime _selectedDueDate = DateTime.now().add(const Duration(days: 5));
  DateTime _selectedNoticeEndDate = DateTime.now().add(const Duration(days: 7));
  bool _isLoading = true;
  bool _showForms = false;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _notices = [];
  List<Map<String, dynamic>> _schoolNotices = [];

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
    _schoolNoticeTitleCtrl.dispose();
    _schoolNoticeImageUrlCtrl.dispose();
    _schoolNoticeTeacherCtrl.dispose();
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

      final rawSchoolNotices =
          await widget.manager.syscalls.kvGet(_kvNamespace, _schoolNoticesKey);
      final parsedSchoolNotices = <Map<String, dynamic>>[];
      if (rawSchoolNotices is List) {
        for (final entry in rawSchoolNotices) {
          if (entry is Map) {
            parsedSchoolNotices
                .add(entry.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }

      var mergedFromRemote = false;
      try {
        final snResp = await http
            .get(_schoolNoticesRtdbUri())
            .timeout(const Duration(seconds: 5));
        if (snResp.statusCode == 200 &&
            snResp.body.isNotEmpty &&
            snResp.body != 'null') {
          final decoded = jsonDecode(snResp.body);
          final remoteEntries = <Map<String, dynamic>>[];
          if (decoded is List) {
            for (final e in decoded) {
              if (e is Map) {
                remoteEntries.add(e.map((k, v) => MapEntry(k.toString(), v)));
              }
            }
          } else if (decoded is Map) {
            if (decoded['items'] is List) {
              for (final e in decoded['items'] as List) {
                if (e is Map) {
                  remoteEntries
                      .add(e.map((k, v) => MapEntry(k.toString(), v)));
                }
              }
            } else {
              for (final entry in decoded.entries) {
                if (entry.value is Map) {
                  final mapped = (entry.value as Map)
                      .map((k, v) => MapEntry(k.toString(), v));
                  mapped.putIfAbsent('id', () => entry.key.toString());
                  remoteEntries.add(mapped);
                }
              }
            }
          }
          if (remoteEntries.isNotEmpty) {
            final existingIds =
                parsedSchoolNotices.map((e) => e['id']?.toString()).toSet();
            for (final remote in remoteEntries) {
              final id = remote['id']?.toString();
              if (id == null || !existingIds.contains(id)) {
                parsedSchoolNotices.add(remote);
                mergedFromRemote = true;
              }
            }
          }
        }
      } catch (_) {}

      final beforePruneCount = parsedSchoolNotices.length;
      final activeSchoolNotices =
          _pruneExpiredSchoolNotices(parsedSchoolNotices)
            ..sort((a, b) => (a['endDate']?.toString() ?? '')
                .compareTo(b['endDate']?.toString() ?? ''));
      final prunedAny = activeSchoolNotices.length != beforePruneCount;
      if (prunedAny || mergedFromRemote) {
        await widget.manager.syscalls
            .kvSet(_kvNamespace, _schoolNoticesKey, activeSchoolNotices);
        if (prunedAny) {
          _syncSchoolNoticesToRtdb(activeSchoolNotices);
        }
      }

      if (!mounted) return;
      setState(() {
        _items = parsedItems;
        _notices = parsedNotices;
        _schoolNotices = activeSchoolNotices;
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

  String get _effectiveSchoolCode {
    final code = widget.manager.schoolCode.trim();
    if (code.isNotEmpty) return code;
    return _effectiveSchoolId;
  }

  Uri _schoolNoticesRtdbUri() {
    return Uri.parse(
      '$_rtdbBase/school_notices/${Uri.encodeComponent(_effectiveSchoolCode)}.json',
    );
  }

  bool _isSchoolNoticeExpiredOver48h(
    Map<String, dynamic> notice,
    DateTime now,
  ) {
    final rawEnd = notice['endDate']?.toString().trim() ?? '';
    final parsed = DateTime.tryParse(rawEnd);
    if (parsed == null) return false;
    final endOfDay =
        DateTime(parsed.year, parsed.month, parsed.day, 23, 59, 59);
    return now.difference(endOfDay) > const Duration(hours: 48);
  }

  List<Map<String, dynamic>> _pruneExpiredSchoolNotices(
    List<Map<String, dynamic>> list,
  ) {
    final now = DateTime.now();
    return list.where((n) => !_isSchoolNoticeExpiredOver48h(n, now)).toList();
  }

  Future<void> _syncSchoolNoticesToRtdb(
    List<Map<String, dynamic>> notices,
  ) async {
    try {
      await http
          .put(
            _schoolNoticesRtdbUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'items': notices,
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
              'schoolCode': _effectiveSchoolCode,
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> _saveSchoolNotices() async {
    final pruned = _pruneExpiredSchoolNotices(_schoolNotices)
      ..sort((a, b) => (a['endDate']?.toString() ?? '')
          .compareTo(b['endDate']?.toString() ?? ''));
    if (mounted) {
      setState(() => _schoolNotices = pruned);
    }
    await widget.manager.syscalls
        .kvSet(_kvNamespace, _schoolNoticesKey, pruned);
    await _syncSchoolNoticesToRtdb(pruned);
  }

  Future<void> _pickNoticeEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedNoticeEndDate,
      firstDate: DateTime.now().subtract(const Duration(days: 7)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedNoticeEndDate = picked);
    }
  }

  Future<void> _addSchoolNotice() async {
    final title = _schoolNoticeTitleCtrl.text.trim();
    if (title.isEmpty) return;
    final imageUrl = _schoolNoticeImageUrlCtrl.text.trim();
    final teacherName = _schoolNoticeTeacherCtrl.text.trim().isEmpty
        ? (widget.mode == 'teacher' ? '담당 교사' : '학급 임원')
        : _schoolNoticeTeacherCtrl.text.trim();

    final newNotice = <String, dynamic>{
      'id': 'sn_${DateTime.now().millisecondsSinceEpoch}',
      'title': title,
      'imageUrl': imageUrl,
      'teacherName': teacherName,
      'endDate': _formatDate(_selectedNoticeEndDate),
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    };

    setState(() {
      _schoolNotices.insert(0, newNotice);
      _schoolNoticeTitleCtrl.clear();
      _schoolNoticeImageUrlCtrl.clear();
    });
    await _saveSchoolNotices();
    if (mounted) {
      _showToast('학교/학급 행사 포스터 공지가 등록되었습니다.', _cyan);
    }
  }

  Future<void> _deleteSchoolNotice(int index) async {
    setState(() {
      _schoolNotices.removeAt(index);
    });
    await _saveSchoolNotices();
    if (mounted) {
      _showToast('포스터 공지가 삭제되었습니다.', _orange);
    }
  }

  void _showPosterPreviewDialog(Map<String, dynamic> notice) {
    final title = notice['title']?.toString() ?? '포스터 공지';
    final imageUrl = notice['imageUrl']?.toString().trim() ?? '';
    final teacherName = notice['teacherName']?.toString() ?? '';
    final endDate = notice['endDate']?.toString() ?? '';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: _cyan.withValues(alpha: 0.35)),
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (imageUrl.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    imageUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => Container(
                      height: 160,
                      color: _bgDark,
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 36,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                '담당: $teacherName · 종료일: $endDate',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('닫기', style: TextStyle(color: _cyan)),
          ),
        ],
      ),
    );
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
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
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
                  _buildSchoolNoticesSection(),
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
        final schoolNoticeForm = _buildAddSchoolNoticeCard();
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              assessmentForm,
              const SizedBox(height: 14),
              noticeForm,
              const SizedBox(height: 14),
              schoolNoticeForm,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: assessmentForm),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: noticeForm),
              ],
            ),
            const SizedBox(height: 14),
            schoolNoticeForm,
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

  Widget _buildAddSchoolNoticeCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _orange.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.event_note_rounded, color: _orange, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '학교 · 학급 행사 포스터 공지 (SchoolNotice)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _orange.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _orange.withValues(alpha: 0.4)),
                ),
                child: const Text(
                  '종료 48시간 후 자동 만료',
                  style: TextStyle(
                    color: _orange,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _buildField(
                  _schoolNoticeTitleCtrl,
                  '행사 / 포스터 공지 제목 (예: 체육대회 안내)',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: _buildField(
                  _schoolNoticeTeacherCtrl,
                  '담당 교사명 (예: 김교사)',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: _buildField(
                  _schoolNoticeImageUrlCtrl,
                  '포스터 이미지 URL (선택, https://...)',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: _pickNoticeEndDate,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _orange,
                    side: BorderSide(color: _orange.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.event_available_rounded, size: 16),
                  label: Text(
                    '종료 ${_formatDate(_selectedNoticeEndDate)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _addSchoolNotice,
              style: ElevatedButton.styleFrom(
                backgroundColor: _orange,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
              label: const Text(
                '포스터 공지 등록 · 학교 RTDB 동기화',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSchoolNoticesSection() {
    final activeNotices = _pruneExpiredSchoolNotices(_schoolNotices);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cyan.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.photo_library_rounded, color: _cyan, size: 19),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '학교 · 학급 행사 포스터 공지',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: _cyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _cyan.withValues(alpha: 0.35)),
                ),
                child: Text(
                  '48h 자동만료 · ${activeNotices.length}건',
                  style: const TextStyle(
                    color: _cyan,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (activeNotices.isEmpty)
            Text(
              '등록된 학교/학급 행사 포스터 공지가 없습니다.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            )
          else
            ...List.generate(activeNotices.length, (idx) {
              final notice = activeNotices[idx];
              final title = notice['title']?.toString() ?? '';
              final imageUrl = notice['imageUrl']?.toString().trim() ?? '';
              final teacherName = notice['teacherName']?.toString() ?? '담당 교사';
              final endDate = notice['endDate']?.toString() ?? '';
              final diff = _daysUntil(endDate);
              final badgeColor = _dDayColor(diff, false);
              final origIdx = _schoolNotices.indexOf(notice);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _cardDark,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: badgeColor.withValues(alpha: 0.38),
                  ),
                ),
                child: Row(
                  children: [
                    if (imageUrl.isNotEmpty) ...[
                      GestureDetector(
                        onTap: () => _showPosterPreviewDialog(notice),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.network(
                            imageUrl,
                            width: 56,
                            height: 72,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 56,
                              height: 72,
                              color: _bgDark,
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.image_not_supported_outlined,
                                color: Colors.white38,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Text(
                        _dDayLabel(diff),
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
                          Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            diff < 0
                                ? '$teacherName · 종료일 $endDate (48시간 내 자동 삭제)'
                                : '$teacherName · 종료일 $endDate',
                            style: TextStyle(
                              color: diff < 0
                                  ? _orange.withValues(alpha: 0.9)
                                  : Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (imageUrl.isNotEmpty)
                      IconButton(
                        tooltip: '포스터 크게 보기',
                        onPressed: () => _showPosterPreviewDialog(notice),
                        icon: const Icon(
                          Icons.zoom_in_rounded,
                          color: _cyan,
                        ),
                      ),
                    IconButton(
                      tooltip: '삭제',
                      onPressed: origIdx >= 0
                          ? () => _deleteSchoolNotice(origIdx)
                          : null,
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
