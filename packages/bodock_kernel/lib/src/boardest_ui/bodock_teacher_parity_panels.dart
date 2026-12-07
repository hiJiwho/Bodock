import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../services/document_tools_service.dart';
import '../services/teacher_parity_service.dart';
import '../theme/bodock_design_system.dart';

const Color _kBgDark = BodockColors.background;
const Color _kSurfaceDark = BodockColors.surface;
const Color _kCardDark = BodockColors.card;
const Color _kElevatedDark = BodockColors.elevated;
const Color _kCyan = BodockColors.cyan;
const Color _kPrimary = BodockColors.primary;
const Color _kIndigo = BodockColors.indigo;
const Color _kAmber = BodockColors.warning;
const Color _kCoral = BodockColors.danger;
const Color _kGreen = BodockColors.success;

const List<String> _kWeekdays = ['월', '화', '수', '목', '금'];
const List<String> _kAdjustmentTypes = ['보강', '교체', '자습', '단축'];

Color _adjustmentTypeColor(String type) {
  switch (type) {
    case '보강':
      return _kCyan;
    case '교체':
      return _kAmber;
    case '자습':
      return _kIndigo;
    case '단축':
      return _kCoral;
    default:
      return _kPrimary;
  }
}

/// (a) 시간표 조정 · 보강 관리 패널 (`BodockTimetableAdjustmentService`).
class BodockTimetableAdjustmentPanel extends StatefulWidget {
  const BodockTimetableAdjustmentPanel({
    super.key,
    this.manager,
    this.embedded = false,
    this.onChanged,
  });

  final BodockModuleManager? manager;
  final bool embedded;
  final VoidCallback? onChanged;

  @override
  State<BodockTimetableAdjustmentPanel> createState() =>
      _BodockTimetableAdjustmentPanelState();
}

class _BodockTimetableAdjustmentPanelState
    extends State<BodockTimetableAdjustmentPanel> {
  List<BodockTimetableAdjustment> _items = [];
  bool _loading = true;
  bool _saving = false;

  late int _grade;
  late int _classNo;
  int _weekdayIndex = 0;
  int _period = 1;
  String _adjustmentType = '보강';

  final TextEditingController _subjectCtrl = TextEditingController();
  final TextEditingController _teacherCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _grade = (widget.manager?.grade ?? 1).clamp(1, 6);
    _classNo = (widget.manager?.classNo ?? 1).clamp(1, 20);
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
    setState(() {
      _items = loaded;
      _loading = false;
    });
  }

  Future<void> _saveAdjustment() async {
    final subject = _subjectCtrl.text.trim();
    if (subject.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('변경할 과목명을 입력해 주세요.')),
      );
      return;
    }
    setState(() => _saving = true);
    final slotId = '${_grade}_${_classNo}_${_weekdayIndex}_$_period';
    final item = BodockTimetableAdjustment(
      id: slotId,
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
      schoolCode: widget.manager?.schoolCode,
    );
    if (!mounted) return;
    setState(() {
      _items = updated;
      _saving = false;
      _subjectCtrl.clear();
      _teacherCtrl.clear();
      _noteCtrl.clear();
    });
    widget.onChanged?.call();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          '$_grade학년 $_classNo반 ${_kWeekdays[_weekdayIndex]} $_period교시 $_adjustmentType 저장 완료',
        ),
      ),
    );
  }

  Future<void> _removeAdjustment(BodockTimetableAdjustment adj) async {
    final updated = await BodockTimetableAdjustmentService.removeAdjustment(
      adj.slotKey,
      schoolCode: widget.manager?.schoolCode,
      grade: adj.grade,
      classNo: adj.classNo,
    );
    if (!mounted) return;
    setState(() => _items = updated);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final body = ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _buildHeaderCard(
          icon: Icons.edit_calendar_rounded,
          accent: _kCyan,
          title: '시간표 조정 · 보강 관리',
          subtitle: '보강, 수업 교체, 자습, 단축 일정을 등록하면 TimetableDock에 즉시 반영됩니다.',
          trailing: _buildBadge('${_items.length}건 적용', _kCyan),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '새 시간표 조정 등록',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildIntDropdown(
                    label: '학년',
                    value: _grade,
                    values: const [1, 2, 3, 4, 5, 6],
                    suffix: '학년',
                    onChanged: (v) => setState(() => _grade = v),
                  ),
                  _buildIntDropdown(
                    label: '반',
                    value: _classNo,
                    values: List.generate(15, (i) => i + 1),
                    suffix: '반',
                    onChanged: (v) => setState(() => _classNo = v),
                  ),
                  _buildIntDropdown(
                    label: '교시',
                    value: _period,
                    values: List.generate(10, (i) => i + 1),
                    suffix: '교시',
                    onChanged: (v) => setState(() => _period = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                '요일 선택',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(_kWeekdays.length, (i) {
                  final selected = _weekdayIndex == i;
                  return ChoiceChip(
                    label: Text('${_kWeekdays[i]}요일'),
                    selected: selected,
                    onSelected: (_) => setState(() => _weekdayIndex = i),
                    selectedColor: _kCyan.withValues(alpha: 0.25),
                    backgroundColor: _kElevatedDark,
                    labelStyle: TextStyle(
                      color: selected ? _kCyan : BodockColors.textSecondary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  );
                }),
              ),
              const SizedBox(height: 12),
              const Text(
                '조정 유형',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _kAdjustmentTypes.map((type) {
                  final selected = _adjustmentType == type;
                  final accent = _adjustmentTypeColor(type);
                  return ChoiceChip(
                    label: Text(type),
                    selected: selected,
                    onSelected: (_) => setState(() => _adjustmentType = type),
                    selectedColor: accent.withValues(alpha: 0.25),
                    backgroundColor: _kElevatedDark,
                    labelStyle: TextStyle(
                      color: selected ? accent : BodockColors.textSecondary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      controller: _subjectCtrl,
                      label: '과목명',
                      hint: '예: 수학, 자습',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildTextField(
                      controller: _teacherCtrl,
                      label: '담당 교사',
                      hint: '예: 김선생',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildTextField(
                controller: _noteCtrl,
                label: '메모 (선택)',
                hint: '예: 출장으로 인한 보강',
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _saveAdjustment,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: const Text('조정 저장'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _kCyan,
                    foregroundColor: _kBgDark,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '저장된 시간표 조정 목록',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              if (_loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(color: _kCyan),
                  ),
                )
              else if (_items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '등록된 시간표 조정이 없습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: BodockColors.textSecondary),
                  ),
                )
              else
                ..._items.map((adj) {
                  final dayLabel = (adj.weekdayIndex >= 0 &&
                          adj.weekdayIndex < _kWeekdays.length)
                      ? _kWeekdays[adj.weekdayIndex]
                      : '월';
                  final accent = _adjustmentTypeColor(adj.adjustmentType);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _kElevatedDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        _buildBadge(adj.adjustmentType, accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${adj.grade}학년 ${adj.classNo}반 · $dayLabel요일 ${adj.period}교시 · ${adj.subject}',
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (adj.teacher.isNotEmpty || adj.note.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    [
                                      if (adj.teacher.isNotEmpty)
                                        '담당: ${adj.teacher}',
                                      if (adj.note.isNotEmpty) adj.note,
                                    ].join(' · '),
                                    style: const TextStyle(
                                      color: BodockColors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '조정 삭제',
                          onPressed: () => _removeAdjustment(adj),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: _kCoral,
                            size: 20,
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
    );

    if (widget.embedded) {
      return Container(color: _kBgDark, child: body);
    }
    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kSurfaceDark,
        foregroundColor: Colors.white,
        title: const Text('시간표 조정 · 보강'),
      ),
      body: body,
    );
  }
}

/// (b) 교과서 사진 검색 & 표지 URL/로컬 바인딩 패널 (`BodockTextbookLookupService`).
class BodockTextbookPhotoLookupPanel extends StatefulWidget {
  const BodockTextbookPhotoLookupPanel({
    super.key,
    this.manager,
    this.embedded = false,
  });

  final BodockModuleManager? manager;
  final bool embedded;

  @override
  State<BodockTextbookPhotoLookupPanel> createState() =>
      _BodockTextbookPhotoLookupPanelState();
}

class _BodockTextbookPhotoLookupPanelState
    extends State<BodockTextbookPhotoLookupPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _customCoverCtrl = TextEditingController();

  List<BodockTextbookCatalogEntry> _results =
      BodockTextbookLookupService.builtInCatalog;
  Map<String, String> _bindings = {};
  bool _loadingBindings = true;

  @override
  void initState() {
    super.initState();
    _loadBindings();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customCoverCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBindings() async {
    final map = await BodockTextbookCoverService.loadAll();
    if (!mounted) return;
    setState(() {
      _bindings = map;
      _loadingBindings = false;
    });
  }

  void _onSearchChanged(String query) {
    setState(() {
      _results = BodockTextbookLookupService.search(query);
    });
  }

  Future<void> _bindEntry(BodockTextbookCatalogEntry entry) async {
    final customUrl = _customCoverCtrl.text.trim();
    await BodockTextbookLookupService.bindCatalogEntry(
      entry,
      customImageUrlOrPath: customUrl.isNotEmpty ? customUrl : null,
    );
    await _loadBindings();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          '${entry.subject} (${entry.title}) 표지 바인딩 완료',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _buildHeaderCard(
          icon: Icons.menu_book_rounded,
          accent: _kAmber,
          title: '교과서 사진 검색 · 표지 바인딩',
          subtitle:
              '과목별 교과서를 검색해 자동 표지 또는 사용자 지정 URL/로컬 이미지 경로를 현재 수업 위젯에 바인딩합니다.',
          trailing: _buildBadge('${_bindings.length}과목 연결', _kAmber),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTextField(
                controller: _searchCtrl,
                label: '교과서 검색',
                hint: '과목, 교과서명, 출판사, 학교급 (예: 수학, 비상교육, 고등)',
                prefixIcon: Icons.search_rounded,
                onChanged: _onSearchChanged,
              ),
              const SizedBox(height: 10),
              _buildTextField(
                controller: _customCoverCtrl,
                label: '사용자 지정 표지 URL 또는 로컬 경로 (선택)',
                hint: 'https://... 또는 C:\\textbooks\\math.png (비우면 자동 SVG 표지)',
                prefixIcon: Icons.image_outlined,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_results.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: _kCardDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: BodockColors.border),
            ),
            child: const Text(
              '검색 조건에 맞는 교과서가 없습니다.',
              textAlign: TextAlign.center,
              style: TextStyle(color: BodockColors.textSecondary),
            ),
          )
        else
          ..._results.map((entry) {
            final accent = Color(entry.accentColorArgb);
            final isBound = _bindings.containsKey(entry.subject);
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kCardDark,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isBound
                      ? _kGreen.withValues(alpha: 0.55)
                      : BodockColors.border,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 62,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_kBgDark, accent],
                      ),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                    padding: const EdgeInsets.all(5),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          entry.schoolLevel,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (isBound) ...[
                              const SizedBox(width: 6),
                              _buildBadge('바인딩됨', _kGreen),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${entry.schoolLevel} · ${entry.subject} · ${entry.publisher}',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => _bindEntry(entry),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('표지 바인딩'),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent.withValues(alpha: 0.22),
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        if (!_loadingBindings && _bindings.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kCardDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BodockColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '현재 바인딩된 과목 표지',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                ..._bindings.entries.map((e) {
                  final preview = e.value.startsWith('data:image/svg+xml')
                      ? '자동 생성 SVG 표지'
                      : e.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${e.key}: $preview',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ],
    );

    if (widget.embedded) {
      return Container(color: _kBgDark, child: body);
    }
    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kSurfaceDark,
        foregroundColor: Colors.white,
        title: const Text('교과서 사진 검색'),
      ),
      body: body,
    );
  }
}

/// (c) 특별실 모드 설정 (0~3) & 예약 관리 패널 (`BodockSpecialRoomService`).
class BodockSpecialRoomPanel extends StatefulWidget {
  const BodockSpecialRoomPanel({
    super.key,
    this.manager,
    this.embedded = false,
  });

  final BodockModuleManager? manager;
  final bool embedded;

  @override
  State<BodockSpecialRoomPanel> createState() => _BodockSpecialRoomPanelState();
}

class _BodockSpecialRoomPanelState extends State<BodockSpecialRoomPanel> {
  BodockSpecialRoomType _roomType = BodockSpecialRoomType.regularClassroom;
  final TextEditingController _roomNameCtrl = TextEditingController();
  final TextEditingController _teacherAbbrCtrl = TextEditingController();

  List<BodockSpecialRoomReservation> _reservations = [];
  bool _loading = true;

  late final TextEditingController _dateCtrl;
  int _resPeriod = 1;
  late int _resGrade;
  late int _resClassNo;
  final TextEditingController _resSubjectCtrl = TextEditingController();
  final TextEditingController _resTeacherCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final ymd =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    _dateCtrl = TextEditingController(text: ymd);
    _resGrade = (widget.manager?.grade ?? 1).clamp(1, 6);
    _resClassNo = (widget.manager?.classNo ?? 1).clamp(1, 20);
    _loadData();
  }

  @override
  void dispose() {
    _roomNameCtrl.dispose();
    _teacherAbbrCtrl.dispose();
    _dateCtrl.dispose();
    _resSubjectCtrl.dispose();
    _resTeacherCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final settings = await BodockSpecialRoomService.loadSettings();
    final reservations = await BodockSpecialRoomService.loadReservations();
    if (!mounted) return;
    setState(() {
      _roomType = settings.type;
      _roomNameCtrl.text = settings.roomName;
      _teacherAbbrCtrl.text = settings.teacherAbbr;
      _reservations = reservations;
      _loading = false;
    });
  }

  Future<void> _saveSettings() async {
    await BodockSpecialRoomService.saveSettings(
      type: _roomType,
      roomName: _roomNameCtrl.text.trim(),
      teacherAbbr: _teacherAbbrCtrl.text.trim(),
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          '특별실 모드(${_roomType.code}: ${_roomType.label}) 저장 완료',
        ),
      ),
    );
  }

  Future<void> _addReservation() async {
    final subject = _resSubjectCtrl.text.trim();
    final teacher = _resTeacherCtrl.text.trim();
    if (subject.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('예약 과목명을 입력해 주세요.')),
      );
      return;
    }
    final roomName = _roomNameCtrl.text.trim().isEmpty
        ? '과학실'
        : _roomNameCtrl.text.trim();
    final date = _dateCtrl.text.trim();
    final roomId = 'room_${roomName.hashCode.abs()}';
    final id = '${roomId}_${date}_p$_resPeriod';
    final res = BodockSpecialRoomReservation(
      id: id,
      roomId: roomId,
      roomName: roomName,
      date: date,
      period: _resPeriod,
      grade: _resGrade,
      classNo: _resClassNo,
      subject: subject,
      teacherName: teacher.isEmpty ? '담당교사' : teacher,
    );
    final updated = await BodockSpecialRoomService.addReservation(
      res,
      schoolCode: widget.manager?.schoolCode,
    );
    if (!mounted) return;
    setState(() {
      _reservations = updated;
      _resSubjectCtrl.clear();
      _resTeacherCtrl.clear();
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('$roomName $date $_resPeriod교시 예약 완료')),
    );
  }

  Future<void> _removeReservation(BodockSpecialRoomReservation res) async {
    final updated = await BodockSpecialRoomService.removeReservation(
      res.id,
      schoolCode: widget.manager?.schoolCode,
      roomId: res.roomId,
    );
    if (!mounted) return;
    setState(() => _reservations = updated);
  }

  Map<String, List<List<Map<String, dynamic>>>>
      _buildSchoolTimetablesForPreview(String teacherAbbr) {
    final map = <String, List<List<Map<String, dynamic>>>>{};

    final cached = widget.manager?.cachedTodayTimetable;
    if (cached != null) {
      final rawDays = cached['days'] ?? cached['weekly'];
      if (rawDays is List && rawDays.length == 5) {
        final parsedDays = <List<Map<String, dynamic>>>[];
        for (final day in rawDays) {
          if (day is List) {
            parsedDays.add(
              day
                  .map(
                    (cell) => cell is Map
                        ? Map<String, dynamic>.from(cell)
                        : <String, dynamic>{},
                  )
                  .toList(),
            );
          } else {
            parsedDays.add(const []);
          }
        }
        final g = widget.manager?.grade ?? 1;
        final c = widget.manager?.classNo ?? 1;
        map['$g-$c'] = parsedDays;
      }
    }

    final abbr = teacherAbbr.trim();
    if (abbr.isNotEmpty) {
      final roomLabel = _roomNameCtrl.text.trim().isNotEmpty
          ? _roomNameCtrl.text.trim()
          : '특별실 수업';
      List<List<Map<String, dynamic>>> makeWeek(int periodIdx) {
        return List.generate(
          5,
          (_) => List.generate(
            7,
            (p) => p == periodIdx
                ? <String, dynamic>{'subject': roomLabel, 'teacher': abbr}
                : <String, dynamic>{},
          ),
        );
      }

      map.putIfAbsent('1-2', () => makeWeek(0));
      map.putIfAbsent('2-3', () => makeWeek(3));
    }

    return map;
  }

  Widget _buildTodayVisitingPreviewCard() {
    final now = DateTime.now();
    final todayIdx =
        (now.weekday >= 1 && now.weekday <= 5) ? now.weekday - 1 : 0;
    final teacherAbbr = _teacherAbbrCtrl.text.trim();
    final effectiveType = _reservations.isNotEmpty
        ? BodockSpecialRoomType.reservableSpecialRoom
        : (_roomType == BodockSpecialRoomType.regularClassroom
            ? BodockSpecialRoomType.fixedTeacherSpecialRoom
            : _roomType);
    final weeklyGrid = BodockSpecialRoomTimetableResolver.buildWeeklyGrid(
      schoolTimetables: _buildSchoolTimetablesForPreview(teacherAbbr),
      teacherAbbr: teacherAbbr,
      type: effectiveType,
      reservations: _reservations,
      maxPeriods: 7,
    );
    final todaySlots =
        weeklyGrid[todayIdx].whereType<BodockSpecialRoomSlot>().toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kCardDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kCyan.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.groups_rounded, color: _kCyan, size: 19),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '오늘 특별실 방문 학급 미리보기',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _buildBadge(
                '${_kWeekdays[todayIdx]}요일 · ${todaySlots.length}교시',
                _kCyan,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (todaySlots.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '오늘 예정된 특별실 방문 학급이 없습니다. 담당 교사 약칭을 입력하거나 예약을 등록해 주세요.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
            )
          else
            ...todaySlots.map((slot) {
              final accent = slot.isReservation ? _kCyan : _kGreen;
              final sourceLabel = slot.isReservation ? '예약' : '시간표';
              final detail = [
                if (slot.subject.isNotEmpty) slot.subject,
                if (slot.teacher.isNotEmpty) slot.teacher,
              ].join(' · ');
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: _kElevatedDark,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    _buildBadge('${slot.period}교시', accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            slot.classLabel,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (detail.isNotEmpty)
                            Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    _buildBadge(sourceLabel, accent),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = ListView(
      padding: const EdgeInsets.all(18),
      children: [
        _buildHeaderCard(
          icon: Icons.meeting_room_rounded,
          accent: _kGreen,
          title: '특별실 모드 설정 (0~3) · 예약 관리',
          subtitle: '일반 교실, 전용교사실, 교사 고정 특별실, 예약식 특별실 모드를 전환하고 교시별 예약을 관리합니다.',
          trailing: _buildBadge('모드 ${_roomType.code}', _kGreen),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '특별실 운영 모드 (0~3)',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: BodockSpecialRoomType.values.map((t) {
                  final selected = _roomType == t;
                  return ChoiceChip(
                    label: Text('${t.code}. ${t.label}'),
                    selected: selected,
                    onSelected: (_) => setState(() => _roomType = t),
                    selectedColor: _kGreen.withValues(alpha: 0.25),
                    backgroundColor: _kElevatedDark,
                    labelStyle: TextStyle(
                      color: selected ? _kGreen : BodockColors.textSecondary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      controller: _roomNameCtrl,
                      label: '특별실 이름 / 태그',
                      hint: '예: 제1과학실, 음악실',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildTextField(
                      controller: _teacherAbbrCtrl,
                      label: '담당 교사 약칭 (모드 1~2)',
                      hint: '예: 김과',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _saveSettings,
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: const Text('특별실 설정 저장'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _kGreen,
                    foregroundColor: _kBgDark,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildTodayVisitingPreviewCard(),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '특별실 예약 등록',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: 150,
                    child: _buildTextField(
                      controller: _dateCtrl,
                      label: '예약 날짜',
                      hint: 'YYYY-MM-DD',
                    ),
                  ),
                  _buildIntDropdown(
                    label: '교시',
                    value: _resPeriod,
                    values: List.generate(10, (i) => i + 1),
                    suffix: '교시',
                    onChanged: (v) => setState(() => _resPeriod = v),
                  ),
                  _buildIntDropdown(
                    label: '학년',
                    value: _resGrade,
                    values: const [1, 2, 3, 4, 5, 6],
                    suffix: '학년',
                    onChanged: (v) => setState(() => _resGrade = v),
                  ),
                  _buildIntDropdown(
                    label: '반',
                    value: _resClassNo,
                    values: List.generate(15, (i) => i + 1),
                    suffix: '반',
                    onChanged: (v) => setState(() => _resClassNo = v),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      controller: _resSubjectCtrl,
                      label: '수업 과목',
                      hint: '예: 물리학 실험',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _buildTextField(
                      controller: _resTeacherCtrl,
                      label: '예약 교사',
                      hint: '예: 박선생',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _addReservation,
                  icon: const Icon(Icons.event_available_rounded, size: 18),
                  label: const Text('예약 등록'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _kCyan,
                    foregroundColor: _kBgDark,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _kCardDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '예약 현황 (${_reservations.length}건)',
                style: const TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              if (_loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(color: _kGreen),
                  ),
                )
              else if (_reservations.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '등록된 특별실 예약이 없습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: BodockColors.textSecondary),
                  ),
                )
              else
                ..._reservations.map((res) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _kElevatedDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kGreen.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        _buildBadge('${res.period}교시', _kGreen),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${res.roomName} · ${res.date} · ${res.classLabel}',
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${res.subject} (${res.teacherName})',
                                style: const TextStyle(
                                  color: BodockColors.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '예약 취소',
                          onPressed: () => _removeReservation(res),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: _kCoral,
                            size: 20,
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
    );

    if (widget.embedded) {
      return Container(color: _kBgDark, child: body);
    }
    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kSurfaceDark,
        foregroundColor: Colors.white,
        title: const Text('특별실 모드 · 예약 관리'),
      ),
      body: body,
    );
  }
}

Widget _buildHeaderCard({
  required IconData icon,
  required Color accent,
  required String title,
  required String subtitle,
  Widget? trailing,
}) {
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _kSurfaceDark,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: accent.withValues(alpha: 0.35)),
    ),
    child: Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: accent, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          trailing,
        ],
      ],
    ),
  );
}

Widget _buildBadge(String label, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color,
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

Widget _buildTextField({
  required TextEditingController controller,
  required String label,
  required String hint,
  IconData? prefixIcon,
  ValueChanged<String>? onChanged,
}) {
  return TextField(
    controller: controller,
    onChanged: onChanged,
    style: const TextStyle(color: BodockColors.textPrimary, fontSize: 13.5),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(
        color: BodockColors.textSecondary,
        fontSize: 12.5,
      ),
      hintStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.35),
        fontSize: 12.5,
      ),
      prefixIcon: prefixIcon != null
          ? Icon(prefixIcon, color: BodockColors.textSecondary, size: 18)
          : null,
      filled: true,
      fillColor: _kElevatedDark,
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: BodockColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: BodockColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _kCyan),
      ),
    ),
  );
}

Widget _buildIntDropdown({
  required String label,
  required int value,
  required List<int> values,
  required String suffix,
  required ValueChanged<int> onChanged,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    decoration: BoxDecoration(
      color: _kElevatedDark,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: BodockColors.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label ',
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        DropdownButton<int>(
          value: values.contains(value) ? value : values.first,
          dropdownColor: _kSurfaceDark,
          underline: const SizedBox.shrink(),
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
          items: values
              .map(
                (v) => DropdownMenuItem<int>(
                  value: v,
                  child: Text('$v$suffix'),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ],
    ),
  );
}
