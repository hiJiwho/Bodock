import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 7: 특별실 관리
/// - `BodockSpecialRoomService` 연동
/// - 특별실 유형 0~3 설정, 교실 태그 저장, 예약 등록 · 목록 · 삭제
class SpecialRoomScreen extends StatefulWidget {
  const SpecialRoomScreen({
    super.key,
    required this.session,
  });

  final TeacherSession session;

  @override
  State<SpecialRoomScreen> createState() => _SpecialRoomScreenState();
}

class _SpecialRoomScreenState extends State<SpecialRoomScreen> {
  final TextEditingController _tagRoomNameCtrl = TextEditingController();
  final TextEditingController _tagTeacherAbbrCtrl = TextEditingController();

  final TextEditingController _resRoomNameCtrl = TextEditingController(
    text: '과학실 A',
  );
  final TextEditingController _resDateCtrl = TextEditingController();
  final TextEditingController _resSubjectCtrl = TextEditingController();
  final TextEditingController _resTeacherCtrl = TextEditingController();

  BodockSpecialRoomType _roomType = BodockSpecialRoomType.regularClassroom;
  int _resPeriod = 3;
  int _resGrade = 2;
  int _resClassNo = 3;
  bool _savingSettings = false;
  bool _savingRes = false;

  List<BodockSpecialRoomReservation> _reservations = const [];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _resDateCtrl.text =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    _resGrade = widget.session.homeroomGrade;
    _resClassNo = widget.session.homeroomClass;
    _resTeacherCtrl.text = widget.session.teacherName;
    _loadAll();
  }

  @override
  void dispose() {
    _tagRoomNameCtrl.dispose();
    _tagTeacherAbbrCtrl.dispose();
    _resRoomNameCtrl.dispose();
    _resDateCtrl.dispose();
    _resSubjectCtrl.dispose();
    _resTeacherCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final settings = await BodockSpecialRoomService.loadSettings();
    final reservations = await BodockSpecialRoomService.loadReservations();
    if (!mounted) return;
    setState(() {
      _roomType = settings.type;
      _tagRoomNameCtrl.text = settings.roomName;
      _tagTeacherAbbrCtrl.text = settings.teacherAbbr;
      _reservations = reservations;
    });
  }

  Future<void> _saveRoomSettings() async {
    setState(() => _savingSettings = true);
    await BodockSpecialRoomService.saveSettings(
      type: _roomType,
      roomName: _tagRoomNameCtrl.text,
      teacherAbbr: _tagTeacherAbbrCtrl.text,
    );
    if (!mounted) return;
    setState(() => _savingSettings = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('특별실 설정 저장 완료 (${_roomType.code}: ${_roomType.label})'),
        backgroundColor: BodockColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _addReservation() async {
    final roomName = _resRoomNameCtrl.text.trim();
    final subject = _resSubjectCtrl.text.trim();
    final date = _resDateCtrl.text.trim();
    if (roomName.isEmpty || subject.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('특별실 이름과 과목명을 입력해 주세요.'),
          backgroundColor: BodockColors.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _savingRes = true);
    final roomId =
        'room_${roomName.replaceAll(RegExp(r'\s+'), '_').toLowerCase()}';
    final res = BodockSpecialRoomReservation(
      id: 'res_${DateTime.now().millisecondsSinceEpoch}',
      roomId: roomId,
      roomName: roomName,
      date: date,
      period: _resPeriod,
      grade: _resGrade,
      classNo: _resClassNo,
      subject: subject,
      teacherName: _resTeacherCtrl.text.trim().isEmpty
          ? widget.session.teacherName
          : _resTeacherCtrl.text.trim(),
    );

    final updated = await BodockSpecialRoomService.addReservation(
      res,
      schoolCode: widget.session.enableRemoteSync
          ? widget.session.schoolCode
          : null,
    );

    if (!mounted) return;
    setState(() {
      _reservations = updated;
      _savingRes = false;
      _resSubjectCtrl.clear();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$roomName ($date $_resPeriod교시) 예약이 등록되었습니다.'),
        backgroundColor: BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _removeReservation(BodockSpecialRoomReservation res) async {
    final updated = await BodockSpecialRoomService.removeReservation(
      res.id,
      schoolCode: widget.session.enableRemoteSync
          ? widget.session.schoolCode
          : null,
      roomId: res.roomId,
    );
    if (!mounted) return;
    setState(() => _reservations = updated);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ConsolePageHeader(
            icon: Icons.meeting_room_rounded,
            title: '특별실 관리',
            subtitle:
                'BodockSpecialRoomService 연동 · 특별실 유형 0~3 설정, 교실 태그, 예약 등록 · 삭제',
            accentColor: BodockColors.success,
          ),
          const SizedBox(height: 16),
          _buildRoomSettingsCard(),
          const SizedBox(height: 16),
          _buildReservationFormCard(),
          const SizedBox(height: 16),
          _buildReservationListCard(),
        ],
      ),
    );
  }

  Widget _buildRoomSettingsCard() {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '특별실 유형 (0~3) 및 교실 태그 설정',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ConsoleBadge(
                label: '유형 ${_roomType.code}',
                color: BodockColors.success,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: BodockSpecialRoomType.values.map((t) {
              final selected = _roomType == t;
              return ChoiceChip(
                selected: selected,
                onSelected: (_) => setState(() => _roomType = t),
                backgroundColor: BodockColors.card,
                selectedColor: BodockColors.success.withValues(alpha: 0.24),
                side: BorderSide(
                  color: selected ? BodockColors.success : BodockColors.border,
                ),
                label: Text(
                  '${t.code}. ${t.label}',
                  style: TextStyle(
                    color: selected
                        ? BodockColors.success
                        : BodockColors.textSecondary,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('special_room_tag_name_field'),
                  controller: _tagRoomNameCtrl,
                  decoration: consoleInputDecoration(
                    label: '교실 태그 (특별실 이름)',
                    hint: '예: 물리실험실, AI 정보실',
                  ),
                ),
              ),
              SizedBox(
                width: 180,
                child: TextField(
                  key: const Key('special_room_teacher_abbr_field'),
                  controller: _tagTeacherAbbrCtrl,
                  decoration: consoleInputDecoration(
                    label: '담당 교사 약어',
                    hint: '예: 김지호(수)',
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('special_room_save_settings_button'),
                onPressed: _savingSettings ? null : _saveRoomSettings,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.success,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                ),
                icon: const Icon(Icons.save_rounded, size: 17),
                label: Text(
                  _savingSettings ? '저장 중...' : '특별실 설정 저장',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReservationFormCard() {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '특별실 예약 등록',
            style: TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 180,
                child: TextField(
                  key: const Key('special_res_room_field'),
                  controller: _resRoomNameCtrl,
                  decoration: consoleInputDecoration(
                    label: '특별실 이름',
                    hint: '예: 과학실 A',
                  ),
                ),
              ),
              SizedBox(
                width: 150,
                child: TextField(
                  key: const Key('special_res_date_field'),
                  controller: _resDateCtrl,
                  decoration: consoleInputDecoration(
                    label: '예약 날짜',
                    hint: 'YYYY-MM-DD',
                  ),
                ),
              ),
              SizedBox(
                width: 180,
                child: TextField(
                  key: const Key('special_res_subject_field'),
                  controller: _resSubjectCtrl,
                  decoration: consoleInputDecoration(
                    label: '수업 과목',
                    hint: '예: 통합과학 실험',
                  ),
                ),
              ),
              SizedBox(
                width: 160,
                child: TextField(
                  key: const Key('special_res_teacher_field'),
                  controller: _resTeacherCtrl,
                  decoration: consoleInputDecoration(
                    label: '담당 교사',
                    hint: '예: 김지호 선생님',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConsoleNumberStepper(
                label: '교시',
                value: _resPeriod,
                min: 1,
                max: 10,
                onChanged: (v) => setState(() => _resPeriod = v),
              ),
              ConsoleNumberStepper(
                label: '학년',
                value: _resGrade,
                min: 1,
                max: 6,
                onChanged: (v) => setState(() => _resGrade = v),
              ),
              ConsoleNumberStepper(
                label: '반',
                value: _resClassNo,
                min: 1,
                max: 15,
                onChanged: (v) => setState(() => _resClassNo = v),
              ),
              FilledButton.icon(
                key: const Key('special_res_submit_button'),
                onPressed: _savingRes ? null : _addReservation,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.event_available_rounded, size: 18),
                label: Text(
                  _savingRes ? '등록 중...' : '특별실 예약 등록',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReservationListCard() {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '특별실 예약 현황',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 8),
              ConsoleBadge(
                label: '${_reservations.length}건',
                color: BodockColors.cyan,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_reservations.isEmpty)
            const Text(
              '등록된 특별실 예약이 없습니다.',
              style: TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 13,
              ),
            )
          else
            ..._reservations.map((res) {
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
                      label: res.roomName,
                      color: BodockColors.success,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${res.date} ${res.period}교시 · ${res.classLabel} · ${res.subject}',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '담당: ${res.teacherName}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _removeReservation(res),
                      tooltip: '예약 삭제',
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
