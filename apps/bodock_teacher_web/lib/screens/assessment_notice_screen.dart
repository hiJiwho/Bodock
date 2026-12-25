import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 4: 수행평가 · 공지
/// - 수행평가 등록 / D-Day 목록
/// - 학교 공지 / 행사 카드 등록 · 삭제 · 48시간 만료 배지 및 자동 정리(pruning)
class AssessmentNoticeScreen extends StatefulWidget {
  const AssessmentNoticeScreen({
    super.key,
    required this.session,
    this.httpClient,
  });

  final TeacherSession session;
  final http.Client? httpClient;

  @override
  State<AssessmentNoticeScreen> createState() => _AssessmentNoticeScreenState();
}

class _AssessmentNoticeScreenState extends State<AssessmentNoticeScreen> {
  static const String _assessmentsPrefKey = 'bodock_teacher_web_assessments_v1';
  static const String _noticesPrefKey = 'bodock_teacher_web_notices_v1';

  final TextEditingController _subjectCtrl = TextEditingController();
  final TextEditingController _assessmentTitleCtrl = TextEditingController();
  final TextEditingController _targetClassCtrl = TextEditingController(
    text: '2학년 3반',
  );
  final TextEditingController _dueDateCtrl = TextEditingController();

  final TextEditingController _noticeTitleCtrl = TextEditingController();
  final TextEditingController _noticeBodyCtrl = TextEditingController();
  String _noticeCategory = '공지';

  final List<AssessmentItem> _assessments = [];
  final Map<String, int> _assessmentTombstones = <String, int>{};
  final List<SchoolNoticeItem> _notices = [];
  int _lastPrunedCount = 0;

  @override
  void initState() {
    super.initState();
    final nextWeek = DateTime.now().add(const Duration(days: 7));
    _dueDateCtrl.text =
        '${nextWeek.year}-${nextWeek.month.toString().padLeft(2, '0')}-${nextWeek.day.toString().padLeft(2, '0')}';
    _targetClassCtrl.text =
        '${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반';
    _loadData();
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _assessmentTitleCtrl.dispose();
    _targetClassCtrl.dispose();
    _dueDateCtrl.dispose();
    _noticeTitleCtrl.dispose();
    _noticeBodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawA = prefs.getString(_assessmentsPrefKey);
      final rawN = prefs.getString(_noticesPrefKey);
      if (!mounted) return;
      final now = DateTime.now();
      var prunedOnLoad = 0;

      setState(() {
        if (rawA != null && rawA.isNotEmpty) {
          final list = jsonDecode(rawA);
          if (list is List) {
            _assessments
              ..clear()
              ..addAll(
                list.whereType<Map>().map(
                      (m) => AssessmentItem.fromJson(
                        Map<String, dynamic>.from(m),
                      ),
                    ),
              );
          }
        }
        if (rawN != null && rawN.isNotEmpty) {
          final list = jsonDecode(rawN);
          if (list is List) {
            final parsed = list
                .whereType<Map>()
                .map(
                  (m) => SchoolNoticeItem.fromJson(
                    Map<String, dynamic>.from(m),
                  ),
                )
                .toList();
            final active = parsed.where((n) => !n.isExpired(now)).toList();
            prunedOnLoad = parsed.length - active.length;
            _notices
              ..clear()
              ..addAll(active);
            _lastPrunedCount = prunedOnLoad;
          }
        }
      });

      if (prunedOnLoad > 0) {
        await _saveData();
      }
    } catch (e) {
      debugPrint('[AssessmentNotice] Failed to load cached data: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  Future<void> _saveData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _assessmentsPrefKey,
        jsonEncode(_assessments.map((e) => e.toJson()).toList()),
      );
      await prefs.setString(
        _noticesPrefKey,
        jsonEncode(_notices.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('[AssessmentNotice] Failed to save cached data: ${BodockErrorSanitizer.sanitize(e)}');
    }
    await _syncAssessmentsToRtdb();
  }

  Future<void> _syncAssessmentsToRtdb() async {
    if (!widget.session.enableRemoteSync) return;
    final schoolCode = widget.session.normalizedSchoolCode;
    final classId =
        '${widget.session.homeroomGrade}-${widget.session.homeroomClass}';
    if (schoolCode.isEmpty) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final taskItems = _assessments
        .map(
          (a) => <String, dynamic>{
            'id': a.id,
            'subject': a.subject,
            'title': a.title,
            'dueDate': a.dueDate,
            'targetClass': a.targetClass,
            'done': a.done,
            'updatedAt': a.updatedAt > 0 ? a.updatedAt : nowMs,
          },
        )
        .toList();
    final payload = BodockClassTaskSync.buildRtdbPayload(
      schoolCode: schoolCode,
      classId: classId,
      items: taskItems,
      tombstones: _assessmentTombstones,
      updatedBy: widget.session.teacherName,
      nowMs: nowMs,
    );
    final client = widget.httpClient ?? http.Client();
    var ok = false;
    int? statusCode;
    try {
      final resp = await widget.session.rtdbRequestWithRetry(
        client,
        method: 'PUT',
        relativePath:
            'class_tasks/${Uri.encodeComponent(schoolCode)}/$classId.json',
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
      statusCode = resp.statusCode;
      ok = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      ok = false;
    } finally {
      if (widget.httpClient == null) client.close();
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '수행평가 원격 동기화 실패${statusCode != null ? ' (HTTP $statusCode)' : ' (네트워크 확인)'} — 로컬에는 저장됨',
          ),
          backgroundColor: BodockColors.warning,
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '재시도',
            textColor: Colors.white,
            onPressed: _syncAssessmentsToRtdb,
          ),
        ),
      );
    }
  }

  Future<void> _addAssessment() async {
    final subject = _subjectCtrl.text.trim();
    final title = _assessmentTitleCtrl.text.trim();
    final due = _dueDateCtrl.text.trim();
    if (subject.isEmpty || title.isEmpty) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final item = AssessmentItem(
      id: 'asmt_$nowMs',
      subject: subject,
      title: title,
      targetClass: _targetClassCtrl.text.trim().isEmpty
          ? '전체'
          : _targetClassCtrl.text.trim(),
      dueDate: due,
      updatedAt: nowMs,
    );

    setState(() {
      _assessments.insert(0, item);
      _subjectCtrl.clear();
      _assessmentTitleCtrl.clear();
    });
    await _saveData();
  }

  Future<void> _deleteAssessment(String id) async {
    _assessmentTombstones[id] = DateTime.now().millisecondsSinceEpoch;
    setState(() => _assessments.removeWhere((e) => e.id == id));
    await _saveData();
  }

  Future<void> _addNotice() async {
    final title = _noticeTitleCtrl.text.trim();
    final body = _noticeBodyCtrl.text.trim();
    if (title.isEmpty) return;

    final now = DateTime.now();
    final expiresAt = now.add(SchoolNoticeItem.defaultTtl);
    final notice = SchoolNoticeItem(
      id: 'notice_${now.millisecondsSinceEpoch}',
      category: _noticeCategory,
      title: title,
      content: body,
      dateLabel:
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
      createdAtIso: now.toIso8601String(),
      expiresAtIso: expiresAt.toIso8601String(),
    );

    setState(() {
      _notices.insert(0, notice);
      _noticeTitleCtrl.clear();
      _noticeBodyCtrl.clear();
    });
    await _saveData();
  }

  Future<void> _pruneExpiredNotices() async {
    final now = DateTime.now();
    final before = _notices.length;
    setState(() {
      _notices.removeWhere((n) => n.isExpired(now));
      _lastPrunedCount = before - _notices.length;
    });
    await _saveData();

    if (!mounted) return;
    final msg = _lastPrunedCount > 0
        ? '48시간 만료 공지 $_lastPrunedCount건을 정리했습니다.'
        : '만료된 공지가 없습니다 (모든 공지 48시간 이내 활성).';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: BodockColors.indigo,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _deleteNotice(String id) async {
    setState(() => _notices.removeWhere((e) => e.id == id));
    await _saveData();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ConsolePageHeader(
            icon: Icons.assignment_turned_in_rounded,
            title: '수행평가 · 공지',
            subtitle: '수행평가 D-Day 일정 관리 및 48시간 자동 만료 학교 공지 · 행사 카드',
            accentColor: BodockColors.pink,
            trailing: ConsoleBadge(
              label: '48시간 자동 만료',
              color: BodockColors.warning,
              icon: Icons.timer_outlined,
            ),
          ),
          const SizedBox(height: 16),
          _buildAssessmentSection(),
          const SizedBox(height: 16),
          _buildNoticeSection(),
        ],
      ),
    );
  }

  Widget _buildAssessmentSection() {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.task_alt_rounded,
                  color: BodockColors.pink, size: 20),
              const SizedBox(width: 8),
              const Text(
                '수행평가 등록 / D-Day 목록',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              ConsoleBadge(
                label: '${_assessments.length}건',
                color: BodockColors.pink,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 150,
                child: TextField(
                  controller: _subjectCtrl,
                  decoration: consoleInputDecoration(
                    label: '과목',
                    hint: '예: 수학',
                  ),
                ),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  controller: _assessmentTitleCtrl,
                  decoration: consoleInputDecoration(
                    label: '수행평가 제목',
                    hint: '예: 함수 그래프 탐구 보고서',
                  ),
                ),
              ),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _targetClassCtrl,
                  decoration: consoleInputDecoration(
                    label: '대상 학급',
                    hint: '2학년 3반',
                  ),
                ),
              ),
              SizedBox(
                width: 150,
                child: TextField(
                  controller: _dueDateCtrl,
                  decoration: consoleInputDecoration(
                    label: '마감일 (YYYY-MM-DD)',
                    hint: '2026-12-20',
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _addAssessment,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.pink,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text(
                  '수행평가 등록',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_assessments.isEmpty)
            const Text(
              '등록된 수행평가가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 13),
            )
          else
            ..._assessments.map((item) {
              final dDay = item.dDayLabel();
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
                    ConsoleBadge(
                      label: dDay,
                      color: dDay == 'D-Day'
                          ? BodockColors.danger
                          : BodockColors.cyan,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '[${item.subject}] ${item.title}',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item.targetClass} · 마감 ${item.dueDate}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _deleteAssessment(item.id),
                      tooltip: '삭제',
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: BodockColors.textSecondary,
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

  Widget _buildNoticeSection() {
    const categories = ['공지', '행사', '긴급'];
    final now = DateTime.now();

    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.campaign_outlined,
                    color: BodockColors.indigo,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Text(
                    '학교 공지 / 행사 카드',
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConsoleBadge(
                    label: '${_notices.length}건 활성',
                    color: BodockColors.indigo,
                  ),
                  if (_lastPrunedCount > 0)
                    ConsoleBadge(
                      label: '만료 $_lastPrunedCount건 정리됨',
                      color: BodockColors.warning,
                      icon: Icons.auto_delete_rounded,
                    ),
                  OutlinedButton.icon(
                    key: const Key('prune_expired_notices_button'),
                    onPressed: _pruneExpiredNotices,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BodockColors.warning,
                      side: BorderSide(
                        color: BodockColors.warning.withValues(alpha: 0.55),
                      ),
                    ),
                    icon: const Icon(Icons.cleaning_services_rounded, size: 15),
                    label: const Text('48h 만료 공지 정리'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: categories.map((cat) {
              final selected = _noticeCategory == cat;
              return ChoiceChip(
                selected: selected,
                onSelected: (_) => setState(() => _noticeCategory = cat),
                label: Text(cat),
                backgroundColor: BodockColors.card,
                selectedColor: BodockColors.indigo.withValues(alpha: 0.25),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('notice_title_field'),
            controller: _noticeTitleCtrl,
            decoration: consoleInputDecoration(
              label: '공지 · 행사 제목',
              hint: '예: 2학기 학부모 공개수업 안내',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('notice_body_field'),
            controller: _noticeBodyCtrl,
            maxLines: 2,
            decoration: consoleInputDecoration(
              label: '상세 내용',
              hint: '일시, 장소, 준비물 등을 입력하세요.',
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('notice_submit_button'),
              onPressed: _addNotice,
              style: FilledButton.styleFrom(
                backgroundColor: BodockColors.indigo,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.post_add_rounded, size: 17),
              label: const Text(
                '공지/행사 등록',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_notices.isEmpty)
            const Text(
              '등록된 학교 공지 또는 행사가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 13),
            )
          else
            ..._notices.map((notice) {
              final badgeColor = notice.category == '긴급'
                  ? BodockColors.danger
                  : (notice.category == '행사'
                      ? BodockColors.cyan
                      : BodockColors.indigo);
              final expired = notice.isExpired(now);
              final remaining = notice.remainingUntilExpiry(now);
              final expiryColor = expired
                  ? BodockColors.danger
                  : (remaining.inHours <= 6
                      ? BodockColors.warning
                      : BodockColors.success);

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: expired
                        ? BodockColors.danger.withValues(alpha: 0.6)
                        : BodockColors.border,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConsoleBadge(label: notice.category, color: badgeColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                notice.title,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              ConsoleBadge(
                                label: notice.expiryBadgeLabel(now),
                                color: expiryColor,
                                icon: Icons.schedule_rounded,
                              ),
                            ],
                          ),
                          if (notice.content.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              notice.content,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            notice.dateLabel,
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _deleteNotice(notice.id),
                      tooltip: '삭제',
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: BodockColors.textSecondary,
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
