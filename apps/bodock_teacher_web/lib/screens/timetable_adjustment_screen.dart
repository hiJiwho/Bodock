import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 5: 시간표 조정
/// - `BodockTimetableAdjustmentService` 연동
/// - 보강 / 교체 / 자습 / 단축 등록 · 목록 · 삭제 · 학교 메신저용 공지문 복사
class TimetableAdjustmentScreen extends StatefulWidget {
  const TimetableAdjustmentScreen({
    super.key,
    required this.session,
  });

  final TeacherSession session;

  /// Formats active timetable adjustments into a clean Korean announcement
  /// ready to paste into school messengers.
  static String buildAnnouncementText({
    required String schoolName,
    required List<BodockTimetableAdjustment> adjustments,
    DateTime? now,
  }) {
    final date = now ?? DateTime.now();
    final dateLabel =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

    final sorted = List<BodockTimetableAdjustment>.from(adjustments)
      ..sort((a, b) {
        final gradeCmp = a.grade.compareTo(b.grade);
        if (gradeCmp != 0) return gradeCmp;
        final classCmp = a.classNo.compareTo(b.classNo);
        if (classCmp != 0) return classCmp;
        final dayCmp = a.weekdayIndex.compareTo(b.weekdayIndex);
        if (dayCmp != 0) return dayCmp;
        return a.period.compareTo(b.period);
      });

    final buf = StringBuffer()
      ..writeln('[$schoolName 시간표 조정 안내] ($dateLabel 기준)')
      ..writeln('총 ${sorted.length}건의 시간표 변경 사항을 안내드립니다.')
      ..writeln();

    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      final dayLabel = item.weekdayIndex >= 0 &&
              item.weekdayIndex < TeacherConsoleConstants.weekdayLabels.length
          ? TeacherConsoleConstants.weekdayLabels[item.weekdayIndex]
          : '월';
      final teacherPart =
          item.teacher.trim().isNotEmpty ? ' (담당: ${item.teacher.trim()})' : '';
      final notePart =
          item.note.trim().isNotEmpty ? ' - ${item.note.trim()}' : '';
      buf.writeln(
        '${i + 1}. [${item.adjustmentType}] ${item.grade}학년 ${item.classNo}반 · '
        '$dayLabel요일 ${item.period}교시 · ${item.subject}$teacherPart$notePart',
      );
    }

    buf
      ..writeln()
      ..write('※ 학급 및 학생들에게 변경된 시간표를 안내해 주시기 바랍니다.');
    return buf.toString();
  }

  @override
  State<TimetableAdjustmentScreen> createState() =>
      _TimetableAdjustmentScreenState();
}

class _TimetableAdjustmentScreenState extends State<TimetableAdjustmentScreen> {
  static const List<String> _adjustmentTypes = ['보강', '교체', '자습', '단축'];

  final TextEditingController _subjectCtrl = TextEditingController();
  final TextEditingController _teacherCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  int _grade = 2;
  int _classNo = 3;
  int _weekdayIndex = 0; // 0=월 .. 4=금
  int _period = 1;
  String _adjustmentType = '보강';
  bool _saving = false;

  List<BodockTimetableAdjustment> _adjustments = const [];

  @override
  void initState() {
    super.initState();
    _grade = widget.session.homeroomGrade;
    _classNo = widget.session.homeroomClass;
    _teacherCtrl.text = widget.session.teacherName;
    _loadAdjustments();
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _teacherCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAdjustments() async {
    final loaded = await BodockTimetableAdjustmentService.loadLocal();
    if (!mounted) return;
    setState(() => _adjustments = loaded);
  }

  Future<void> _addAdjustment() async {
    final subject = _subjectCtrl.text.trim();
    if (subject.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('변경할 과목명을 입력해 주세요.'),
          backgroundColor: BodockColors.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    final item = BodockTimetableAdjustment(
      id: '${_grade}_${_classNo}_${_weekdayIndex}_$_period',
      grade: _grade,
      classNo: _classNo,
      weekdayIndex: _weekdayIndex,
      period: _period,
      subject: subject,
      teacher: _teacherCtrl.text.trim(),
      adjustmentType: _adjustmentType,
      note: _noteCtrl.text.trim(),
    );

    final updated = await BodockTimetableAdjustmentService.upsertAdjustment(
      item,
      schoolCode: widget.session.enableRemoteSync
          ? widget.session.schoolCode
          : null,
      idToken: widget.session.activeRtdbAuthToken,
    );

    if (!mounted) return;
    setState(() {
      _adjustments = updated;
      _saving = false;
      _subjectCtrl.clear();
      _noteCtrl.clear();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$_grade학년 $_classNo반 ${TeacherConsoleConstants.weekdayLabels[_weekdayIndex]}요일 $_period교시 ($_adjustmentType) 등록 완료',
        ),
        backgroundColor: BodockColors.indigo,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _removeAdjustment(BodockTimetableAdjustment item) async {
    final updated = await BodockTimetableAdjustmentService.removeAdjustment(
      item.slotKey,
      schoolCode: widget.session.enableRemoteSync
          ? widget.session.schoolCode
          : null,
      grade: item.grade,
      classNo: item.classNo,
      idToken: widget.session.activeRtdbAuthToken,
    );
    if (!mounted) return;
    setState(() => _adjustments = updated);
  }

  Future<void> _copyAnnouncement() async {
    if (_adjustments.isEmpty) return;
    final text = TimetableAdjustmentScreen.buildAnnouncementText(
      schoolName: widget.session.schoolName,
      adjustments: _adjustments,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
      SnackBar(
        content: Text('시간표 조정 공지문(${_adjustments.length}건)이 클립보드에 복사되었습니다.'),
        backgroundColor: BodockColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Color _typeColor(String type) {
    switch (type) {
      case '보강':
        return BodockColors.primary;
      case '교체':
        return BodockColors.cyan;
      case '자습':
        return BodockColors.warning;
      case '단축':
        return BodockColors.pink;
      default:
        return BodockColors.indigo;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ConsolePageHeader(
            icon: Icons.swap_horiz_rounded,
            title: '시간표 조정',
            subtitle:
                'BodockTimetableAdjustmentService 연동 · 보강 / 교체 / 자습 / 단축 관리',
            accentColor: BodockColors.indigo,
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '새 시간표 조정 등록',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _adjustmentTypes.map((type) {
                    final selected = _adjustmentType == type;
                    final color = _typeColor(type);
                    return ChoiceChip(
                      selected: selected,
                      onSelected: (_) => setState(() => _adjustmentType = type),
                      backgroundColor: BodockColors.card,
                      selectedColor: color.withValues(alpha: 0.24),
                      side: BorderSide(
                        color: selected ? color : BodockColors.border,
                      ),
                      label: Text(
                        type,
                        style: TextStyle(
                          color: selected ? color : BodockColors.textSecondary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConsoleNumberStepper(
                      label: '학년',
                      value: _grade,
                      min: 1,
                      max: 6,
                      onChanged: (v) => setState(() => _grade = v),
                    ),
                    ConsoleNumberStepper(
                      label: '반',
                      value: _classNo,
                      min: 1,
                      max: 15,
                      onChanged: (v) => setState(() => _classNo = v),
                    ),
                    ConsoleNumberStepper(
                      label: '교시',
                      value: _period,
                      min: 1,
                      max: 10,
                      onChanged: (v) => setState(() => _period = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(
                    TeacherConsoleConstants.weekdayLabels.length,
                    (idx) {
                      final selected = _weekdayIndex == idx;
                      return ChoiceChip(
                        selected: selected,
                        onSelected: (_) => setState(() => _weekdayIndex = idx),
                        backgroundColor: BodockColors.card,
                        selectedColor:
                            BodockColors.primary.withValues(alpha: 0.25),
                        label: Text(
                          '${TeacherConsoleConstants.weekdayLabels[idx]}요일',
                          style: TextStyle(
                            color: selected
                                ? BodockColors.cyan
                                : BodockColors.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: 220,
                      child: TextField(
                        key: const Key('timetable_subject_field'),
                        controller: _subjectCtrl,
                        decoration: consoleInputDecoration(
                          label: '과목명',
                          hint: '예: 물리학 I',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 180,
                      child: TextField(
                        key: const Key('timetable_teacher_field'),
                        controller: _teacherCtrl,
                        decoration: consoleInputDecoration(
                          label: '담당 교사',
                          hint: '예: 김지호',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: TextField(
                        key: const Key('timetable_note_field'),
                        controller: _noteCtrl,
                        decoration: consoleInputDecoration(
                          label: '비고 (선택)',
                          hint: '예: 과학실 A 이동 수업',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    key: const Key('timetable_submit_button'),
                    onPressed: _saving ? null : _addAdjustment,
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.add_task_rounded, size: 18),
                    label: Text(
                      _saving ? '저장 중...' : '시간표 조정 등록',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ConsoleCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '등록된 시간표 조정 목록',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConsoleBadge(
                      label: '${_adjustments.length}건',
                      color: BodockColors.cyan,
                    ),
                    const Spacer(),
                    OutlinedButton.icon(
                      key: const Key('timetable_copy_announcement_button'),
                      onPressed:
                          _adjustments.isEmpty ? null : _copyAnnouncement,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BodockColors.cyan,
                        side: BorderSide(
                          color: _adjustments.isEmpty
                              ? BodockColors.border
                              : BodockColors.cyan.withValues(alpha: 0.65),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text(
                        '공지문 복사',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_adjustments.isEmpty)
                  const Text(
                    '등록된 시간표 조정이 없습니다.',
                    style: TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 13,
                    ),
                  )
                else
                  ..._adjustments.map((item) {
                    final dayLabel = item.weekdayIndex >= 0 &&
                            item.weekdayIndex <
                                TeacherConsoleConstants.weekdayLabels.length
                        ? TeacherConsoleConstants
                            .weekdayLabels[item.weekdayIndex]
                        : '월';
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
                            label: item.adjustmentType,
                            color: _typeColor(item.adjustmentType),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${item.grade}학년 ${item.classNo}반 · $dayLabel요일 ${item.period}교시 · ${item.subject}',
                                  style: const TextStyle(
                                    color: BodockColors.textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (item.teacher.isNotEmpty)
                                      '교사: ${item.teacher}',
                                    if (item.note.isNotEmpty) item.note,
                                  ].join(' · '),
                                  style: const TextStyle(
                                    color: BodockColors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => _removeAdjustment(item),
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
          ),
        ],
      ),
    );
  }
}
