import 'dart:async';

import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../services/teacher_parity_service.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_period_time_editor.dart';

/// Boardest Dark Slate / Emerald Glassmorphism Palette
const Color _kBgDark = BodockColors.background;
const Color _kPanelEmerald = BodockColors.surface;
const Color _kTileEmerald = BodockColors.card;
const Color _kNextEmerald = BodockColors.elevated;
const Color _kActiveEmerald = Color(0xFF1D3566);
const Color _kAccentCyan = BodockColors.cyan;
const Color _kAccentTeal = BodockColors.primary;
const Color _kAccentMint = BodockColors.indigo;
const Color _kAccentAmber = BodockColors.warning;
const Color _kAccentCoral = BodockColors.danger;

class _TimetableEntry {
  const _TimetableEntry({
    required this.subject,
    required this.teacher,
    this.isChanged = false,
  });

  final String subject;
  final String teacher;
  final bool isChanged;

  Map<String, dynamic> toJson() => {
        'subject': subject,
        'teacher': teacher,
        if (isChanged) 'isChanged': true,
      };

  static _TimetableEntry fromJson(
    Map<String, dynamic> map, {
    bool isTeacherMode = false,
  }) {
    final subject =
        (map['subject'] ?? map['name'] ?? map['ITRT_CNTNT'] ?? '')
            .toString()
            .trim();
    String teacher;
    if (isTeacherMode) {
      final classLabel = (map['classLabel'] ?? '').toString().trim();
      if (classLabel.isNotEmpty) {
        teacher = classLabel;
      } else if (map['grade'] != null && map['classNo'] != null) {
        teacher = '${map['grade']}-${map['classNo']}';
      } else {
        teacher = (map['classroom'] ??
                map['room'] ??
                map['teacher'] ??
                map['teacherName'] ??
                '')
            .toString()
            .trim();
      }
    } else {
      teacher = (map['teacher'] ??
              map['teacherName'] ??
              map['classroom'] ??
              map['room'] ??
              '')
          .toString()
          .trim();
    }
    final isChanged = map['isChanged'] == true;
    return _TimetableEntry(
      subject: subject,
      teacher: teacher,
      isChanged: isChanged,
    );
  }
}

/// Ported Boardest Timetable Grid + Verbatim `BstTodayTimetablePanel` screen
/// supporting class / teacher / student modes and live Comcigan / NEIS sync.
class BoardestTimetableView extends StatefulWidget {
  const BoardestTimetableView({
    super.key,
    required this.manager,
    this.mode = 'class',
  });

  final BodockModuleManager manager;

  /// `'class'` (교실 시간표), `'teacher'` (교사용 담당 학급 시간표), `'student'` (학생용 우리 반 시간표)
  final String mode;

  @override
  State<BoardestTimetableView> createState() => _BoardestTimetableViewState();
}

class _BoardestTimetableViewState extends State<BoardestTimetableView> {
  static const List<String> _weekdays = ['월', '화', '수', '목', '금'];
  static const int _defaultPeriods = 7;
  static const int _hardMaxPeriods = 10;

  // grid[dayIndex 0..4][periodIndex 0.._periodCount-1]
  int _periodCount = _defaultPeriods;
  late List<List<_TimetableEntry>> _grid;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _hasPersistedGrid = false;
  bool _showTodayPanel = true;
  String _sourceBadge = '로컬 저장';
  List<BodockTimetableAdjustment> _adjustments = [];
  BodockSpecialRoomType _specialRoomType =
      BodockSpecialRoomType.regularClassroom;
  String _specialRoomName = '';
  String _specialRoomTeacherAbbr = '';
  List<BodockSpecialRoomReservation> _specialRoomReservations = const [];
  late DateTime _now;
  late int _selectedDayIdx;
  Timer? _tickTimer;

  String get _kvNamespace => 'boardest_timetable_${widget.mode}';
  static const String _kvKey = 'grid_v1';

  bool get _isTeacherMode => widget.mode == 'teacher';

  String get _modeTitle {
    switch (widget.mode) {
      case 'teacher':
        return '교사용 담당 학급 시간표';
      case 'student':
        return '학생용 우리 반 시간표';
      case 'class':
      default:
        return '교실 시간표';
    }
  }

  String get _secondaryFieldLabel =>
      _isTeacherMode ? '담당 학급 (예: 2-3)' : '담당 교사 / 교실';

  static DateTime _kstNow() =>
      DateTime.now().toUtc().add(const Duration(hours: 9));

  @override
  void initState() {
    super.initState();
    _now = _kstNow();
    _selectedDayIdx =
        (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : 0;
    _periodCount = _resolvePeriodCount();
    _grid = _normalizeGrid(_defaultGridForMode(widget.mode), _periodCount);
    widget.manager.addListener(_onManagerChanged);
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _now = _kstNow();
        });
      }
    });
    _initializeTimetable();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    final resolved = _resolvePeriodCount();
    setState(() {
      if (resolved != _periodCount) {
        _periodCount = resolved;
        _grid = _normalizeGrid(_grid, _periodCount);
      }
    });
  }

  Future<void> _loadAdjustments() async {
    final loaded = await BodockTimetableAdjustmentService.loadLocal();
    if (!mounted) return;
    setState(() {
      _adjustments = loaded;
    });
  }

  bool get _isSpecialRoomMode =>
      _specialRoomType != BodockSpecialRoomType.regularClassroom;

  String get _specialRoomDisplayName =>
      _specialRoomName.isNotEmpty ? _specialRoomName : _specialRoomType.label;

  Future<void> _loadSpecialRoomState() async {
    final settings = await BodockSpecialRoomService.loadSettings();
    final reservations = await BodockSpecialRoomService.loadReservations();
    if (!mounted) return;
    setState(() {
      _specialRoomType = settings.type;
      _specialRoomName = settings.roomName.trim();
      _specialRoomTeacherAbbr = settings.teacherAbbr.trim();
      _specialRoomReservations = reservations;
    });
  }

  List<List<BodockSpecialRoomSlot?>> _resolveSpecialRoomGrid() {
    if (!_isSpecialRoomMode) return const [];
    final classKey = '${widget.manager.grade}-${widget.manager.classNo}';
    final schoolTimetables = <String, List<List<Map<String, dynamic>>>>{
      classKey: _grid
          .map(
            (day) => day
                .map(
                  (e) => <String, dynamic>{
                    'subject': e.subject,
                    'teacher': e.teacher,
                  },
                )
                .toList(),
          )
          .toList(),
    };
    final effectiveType = _specialRoomReservations.isNotEmpty
        ? BodockSpecialRoomType.reservableSpecialRoom
        : _specialRoomType;
    return BodockSpecialRoomTimetableResolver.buildWeeklyGrid(
      schoolTimetables: schoolTimetables,
      teacherAbbr: _specialRoomTeacherAbbr,
      type: effectiveType,
      reservations: _specialRoomReservations,
      maxPeriods: _periodCount,
    );
  }

  BodockSpecialRoomSlot? _specialRoomSlotAt(
    List<List<BodockSpecialRoomSlot?>> specialGrid,
    int dayIdx,
    int periodNum,
  ) {
    final pIdx = periodNum - 1;
    if (dayIdx < 0 || dayIdx >= specialGrid.length) return null;
    final row = specialGrid[dayIdx];
    if (pIdx < 0 || pIdx >= row.length) return null;
    return row[pIdx];
  }

  BodockTimetableAdjustment? _adjustmentFor(int dayIdx, int periodNum) {
    final g = widget.manager.grade;
    final c = widget.manager.classNo;
    for (final adj in _adjustments) {
      if (adj.grade == g &&
          adj.classNo == c &&
          adj.weekdayIndex == dayIdx &&
          adj.period == periodNum) {
        return adj;
      }
    }
    return null;
  }

  Color _adjustmentBadgeColor(String type) {
    switch (type) {
      case '보강':
        return _kAccentCyan;
      case '교체':
        return _kAccentAmber;
      case '자습':
        return _kAccentMint;
      case '단축':
        return _kAccentCoral;
      default:
        return _kAccentAmber;
    }
  }

  Future<void> _showTimetableAdjustmentDialog({
    int? initialDayIdx,
    int? initialPeriod,
  }) async {
    int grade = widget.manager.grade.clamp(1, 6);
    int classNo = widget.manager.classNo.clamp(1, 20);
    int weekdayIndex = (initialDayIdx ?? _selectedDayIdx).clamp(0, 4);
    int period = (initialPeriod ?? 1).clamp(1, 10);
    String adjType = '보강';

    final existing = _adjustmentFor(weekdayIndex, period);
    final subjectCtrl = TextEditingController(text: existing?.subject ?? '');
    final teacherCtrl = TextEditingController(text: existing?.teacher ?? '');
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    if (existing != null && existing.adjustmentType.isNotEmpty) {
      adjType = existing.adjustmentType;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return Localizations(
          locale: const Locale('en'),
          delegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          child: Theme(
            data: ThemeData.dark(useMaterial3: true),
            child: StatefulBuilder(
              builder: (ctx, setDialogState) {
                return AlertDialog(
              backgroundColor: _kPanelEmerald,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.35)),
              ),
              title: const Row(
                children: [
                  Icon(Icons.edit_calendar_rounded, color: _kAccentCyan, size: 22),
                  SizedBox(width: 8),
                  Text(
                    '시간표 조정 · 보강',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          DropdownButton<int>(
                            value: grade,
                            dropdownColor: _kTileEmerald,
                            style: const TextStyle(color: Colors.white),
                            items: const [1, 2, 3, 4, 5, 6]
                                .map((g) => DropdownMenuItem(
                                      value: g,
                                      child: Text('$g학년'),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDialogState(() => grade = v);
                            },
                          ),
                          DropdownButton<int>(
                            value: classNo,
                            dropdownColor: _kTileEmerald,
                            style: const TextStyle(color: Colors.white),
                            items: List.generate(15, (i) => i + 1)
                                .map((c) => DropdownMenuItem(
                                      value: c,
                                      child: Text('$c반'),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDialogState(() => classNo = v);
                            },
                          ),
                          DropdownButton<int>(
                            value: weekdayIndex,
                            dropdownColor: _kTileEmerald,
                            style: const TextStyle(color: Colors.white),
                            items: List.generate(_weekdays.length, (i) => i)
                                .map((d) => DropdownMenuItem(
                                      value: d,
                                      child: Text('${_weekdays[d]}요일'),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setDialogState(() => weekdayIndex = v);
                              }
                            },
                          ),
                          DropdownButton<int>(
                            value: period,
                            dropdownColor: _kTileEmerald,
                            style: const TextStyle(color: Colors.white),
                            items: List.generate(10, (i) => i + 1)
                                .map((p) => DropdownMenuItem(
                                      value: p,
                                      child: Text('$p교시'),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDialogState(() => period = v);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        children: const ['보강', '교체', '자습', '단축'].map((t) {
                          final sel = adjType == t;
                          final c = _adjustmentBadgeColor(t);
                          return ChoiceChip(
                            label: Text(t),
                            selected: sel,
                            selectedColor: c.withValues(alpha: 0.28),
                            backgroundColor: _kTileEmerald,
                            labelStyle: TextStyle(
                              color: sel ? c : Colors.white70,
                              fontWeight: FontWeight.w800,
                            ),
                            onSelected: (_) => setDialogState(() => adjType = t),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: subjectCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: '과목명',
                          hintText: '예: 수학, 자습',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: teacherCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: '담당 교사',
                          hintText: '예: 김선생',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: noteCtrl,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: '메모 (선택)',
                          hintText: '예: 출장 보강',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                      ),
                      if (_adjustments.isNotEmpty) ...[
                        const Divider(height: 22, color: Colors.white12),
                        const Text(
                          '적용 중인 시간표 조정',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ..._adjustments.map((adj) {
                          final dLabel = (adj.weekdayIndex >= 0 &&
                                  adj.weekdayIndex < _weekdays.length)
                              ? _weekdays[adj.weekdayIndex]
                              : '월';
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '[${adj.adjustmentType}] ${adj.grade}-${adj.classNo} $dLabel ${adj.period}교시 · ${adj.subject}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: adj.teacher.isNotEmpty || adj.note.isNotEmpty
                                ? Text(
                                    [adj.teacher, adj.note]
                                        .where((s) => s.isNotEmpty)
                                        .join(' · '),
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 11.5,
                                    ),
                                  )
                                : null,
                            trailing: IconButton(
                              tooltip: '삭제',
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: _kAccentCoral,
                                size: 19,
                              ),
                              onPressed: () async {
                                final updated = await BodockTimetableAdjustmentService
                                    .removeAdjustment(
                                  adj.slotKey,
                                  schoolCode: widget.manager.schoolCode,
                                  grade: adj.grade,
                                  classNo: adj.classNo,
                                );
                                if (mounted) {
                                  setState(() => _adjustments = updated);
                                }
                                setDialogState(() {});
                              },
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('닫기'),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    final subj = subjectCtrl.text.trim();
                    if (subj.isEmpty) return;
                    final slotId = '${grade}_${classNo}_${weekdayIndex}_$period';
                    final updated =
                        await BodockTimetableAdjustmentService.upsertAdjustment(
                      BodockTimetableAdjustment(
                        id: slotId,
                        grade: grade,
                        classNo: classNo,
                        weekdayIndex: weekdayIndex,
                        period: period,
                        subject: subj,
                        teacher: teacherCtrl.text.trim(),
                        adjustmentType: adjType,
                        note: noteCtrl.text.trim(),
                      ),
                      schoolCode: widget.manager.schoolCode,
                    );
                    if (mounted) {
                      setState(() => _adjustments = updated);
                    }
                    if (dialogCtx.mounted) {
                      Navigator.of(dialogCtx).pop();
                    }
                  },
                  icon: const Icon(Icons.save_rounded, size: 16),
                  label: const Text('저장'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _kAccentCyan,
                    foregroundColor: _kBgDark,
                  ),
                ),
              ],
            );
          },
            ),
          ),
        );
      },
    );

    subjectCtrl.dispose();
    teacherCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _initializeTimetable() async {
    await _loadPersistedGrid();
    await _loadAdjustments();
    await _loadSpecialRoomState();
    // Apply cached live timetable from manager immediately if available
    final cached = _isTeacherMode
        ? widget.manager.cachedTeacherTimetable
        : widget.manager.cachedTodayTimetable;
    if (cached != null && mounted) {
      final parsed = _parseWeeklyGrid(cached);
      if (parsed != null) {
        final origin = (cached['origin'] ?? '').toString();
        final badge = _isTeacherMode && origin.isEmpty
            ? (cached['showingHomeroomFallback'] == true ? '담임반 기준' : '교사 LIVE')
            : _formatOriginBadge(origin);
        setState(() {
          _periodCount = parsed.first.length;
          _grid = parsed;
          _sourceBadge = badge;
        });
      }
    }
    if (mounted) {
      await _refreshFromNeis(showToast: false);
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    _tickTimer?.cancel();
    super.dispose();
  }

  int? _parseInt(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  int? _parseTimeToMinutes(Object? raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final parts = s.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0].trim());
    final m = int.tryParse(parts[1].trim());
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  String _formatMinutes(int totalMinutes) {
    final h = (totalMinutes ~/ 60).toString().padLeft(2, '0');
    final m = (totalMinutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Map<int, int> _parsePeriodStartTimes(Object? raw) {
    final result = <int, int>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        final p = _parseInt(key);
        final mins = _parseTimeToMinutes(value);
        if (p != null && p >= 1 && p <= _hardMaxPeriods && mins != null) {
          result[p] = mins;
        }
      });
    } else if (raw is List) {
      for (var i = 0; i < raw.length && i < _hardMaxPeriods; i++) {
        final mins = _parseTimeToMinutes(raw[i]);
        if (mins != null) {
          result[i + 1] = mins;
        }
      }
    }
    return result;
  }

  int _resolvePeriodCount({int? dataMaxPeriod}) {
    final ts = widget.manager.timeSettings;
    var count = _parseInt(
          ts['maxPeriods'] ?? ts['periodCount'] ?? ts['totalPeriods'],
        ) ??
        _defaultPeriods;
    final customStarts = _parsePeriodStartTimes(ts['periodStartTimes']);
    for (final p in customStarts.keys) {
      if (p > count) count = p;
    }
    if (dataMaxPeriod != null && dataMaxPeriod > count) {
      count = dataMaxPeriod;
    }
    return count.clamp(_defaultPeriods, _hardMaxPeriods);
  }

  List<List<_TimetableEntry>> _normalizeGrid(
    List<List<_TimetableEntry>> rawGrid,
    int targetPeriods,
  ) {
    return List<List<_TimetableEntry>>.generate(5, (d) {
      final sourceRow = d < rawGrid.length ? rawGrid[d] : const <_TimetableEntry>[];
      return List<_TimetableEntry>.generate(targetPeriods, (p) {
        if (p < sourceRow.length) return sourceRow[p];
        return const _TimetableEntry(subject: '', teacher: '');
      });
    });
  }

  List<({int startMin, int endMin, String range})> _computePeriodTimes(
    int count,
  ) {
    final ts = widget.manager.timeSettings;
    final schoolKind = widget.manager.schoolKind;
    final defaultLessonDur = schoolKind.contains('고등')
        ? 50
        : (schoolKind.contains('초등') ? 40 : 45);
    final lessonDur =
        (_parseInt(ts['lessonDuration']) ?? defaultLessonDur).clamp(10, 120);
    final breakDur = (_parseInt(ts['breakDuration']) ?? 10).clamp(0, 60);
    final lunchDur = (_parseInt(ts['lunchDuration']) ?? 60).clamp(0, 120);
    final lunchAfter =
        (_parseInt(ts['lunchAfterPeriod']) ?? 4).clamp(1, _hardMaxPeriods);
    final customStarts = _parsePeriodStartTimes(ts['periodStartTimes']);
    final firstStart = customStarts[1] ??
        _parseTimeToMinutes(ts['firstPeriodStart']) ??
        (8 * 60 + 50);

    final slots = <({int startMin, int endMin, String range})>[];
    var cursor = firstStart;
    for (var p = 1; p <= count; p++) {
      final startMin = customStarts[p] ?? cursor;
      final endMin = startMin + lessonDur;
      final range = '${_formatMinutes(startMin)}~${_formatMinutes(endMin)}';
      slots.add((startMin: startMin, endMin: endMin, range: range));
      cursor = endMin + (p == lunchAfter ? lunchDur : breakDur);
    }
    return slots;
  }

  List<List<_TimetableEntry>> _defaultGridForMode(String mode) {
    if (mode == 'teacher') {
      return [
        const [
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-1'),
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '동아리', teacher: '컴퓨터실'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-2'),
          _TimetableEntry(subject: '정보', teacher: '2-4'),
          _TimetableEntry(subject: '정보', teacher: '1-1'),
          _TimetableEntry(subject: '공강', teacher: '수업준비'),
          _TimetableEntry(subject: '정보', teacher: '1-3'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '창체', teacher: '2-1'),
          _TimetableEntry(subject: '창체', teacher: '2-1'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '1-1'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-2'),
          _TimetableEntry(subject: '정보', teacher: '2-4'),
          _TimetableEntry(subject: '정보', teacher: '1-3'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '2-1'),
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '자치', teacher: '담임반'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
      ];
    }

    return [
      const [
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '정보', teacher: '최교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '체육', teacher: '한교사'),
        _TimetableEntry(subject: '자율', teacher: '담임'),
      ],
      const [
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '사회', teacher: '윤교사'),
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '음악', teacher: '강교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
      const [
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '역사', teacher: '조교사'),
        _TimetableEntry(subject: '미술', teacher: '서교사'),
        _TimetableEntry(subject: '동아리', teacher: '담당'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
      const [
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '정보', teacher: '최교사'),
        _TimetableEntry(subject: '체육', teacher: '한교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '사회', teacher: '윤교사'),
        _TimetableEntry(subject: '진로', teacher: '오교사'),
      ],
      const [
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '역사', teacher: '조교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '창체', teacher: '담임'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
    ];
  }

  Future<void> _loadPersistedGrid() async {
    try {
      final saved = await widget.manager.syscalls.kvGet(_kvNamespace, _kvKey);
      if (saved is Map && saved['days'] is List) {
        final days = saved['days'] as List;
        if (days.length == 5) {
          var detectedMax = _defaultPeriods;
          for (var d = 0; d < 5; d++) {
            final row = days[d];
            if (row is List && row.length > detectedMax) {
              detectedMax = row.length;
            }
          }
          final targetPeriods = _resolvePeriodCount(dataMaxPeriod: detectedMax);
          final parsed = <List<_TimetableEntry>>[];
          for (var d = 0; d < 5; d++) {
            final row = days[d];
            final entries = <_TimetableEntry>[];
            for (var p = 0; p < targetPeriods; p++) {
              if (row is List && p < row.length && row[p] is Map) {
                entries.add(
                  _TimetableEntry.fromJson(
                    Map<String, dynamic>.from(row[p] as Map),
                    isTeacherMode: _isTeacherMode,
                  ),
                );
              } else {
                entries.add(const _TimetableEntry(subject: '', teacher: ''));
              }
            }
            parsed.add(entries);
          }
          if (mounted) {
            setState(() {
              _periodCount = targetPeriods;
              _grid = parsed;
              _hasPersistedGrid = true;
              _sourceBadge = saved['origin']?.toString() ?? '사용자 편집';
              _isLoading = false;
            });
            return;
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _persistGrid({String origin = '사용자 편집'}) async {
    final payload = {
      'mode': widget.mode,
      'origin': origin,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'days': _grid
          .map((dayRow) => dayRow.map((entry) => entry.toJson()).toList())
          .toList(),
    };
    await widget.manager.syscalls.kvSet(_kvNamespace, _kvKey, payload);
  }

  int? _parseDayIndex(dynamic rawDay) {
    if (rawDay == null) return null;
    if (rawDay is num) {
      final v = rawDay.toInt();
      if (v >= 0 && v <= 4) return v;
      if (v >= 1 && v <= 5) return v - 1;
      return null;
    }
    final s = rawDay.toString().trim().toLowerCase();
    switch (s) {
      case '0':
      case '월':
      case '월요일':
      case 'mon':
      case 'monday':
        return 0;
      case '1':
      case '화':
      case '화요일':
      case 'tue':
      case 'tuesday':
        return 1;
      case '2':
      case '수':
      case '수요일':
      case 'wed':
      case 'wednesday':
        return 2;
      case '3':
      case '목':
      case '목요일':
      case 'thu':
      case 'thursday':
        return 3;
      case '4':
      case '금':
      case '금요일':
      case 'fri':
      case 'friday':
        return 4;
      default:
        return null;
    }
  }

  int _detectMaxPeriodInList(List<dynamic> rawPeriods) {
    var maxP = 0;
    for (var i = 0; i < rawPeriods.length; i++) {
      final item = rawPeriods[i];
      if (item is Map) {
        final p = _parseInt(item['period']) ?? (i + 1);
        final subj =
            (item['subject'] ?? item['name'] ?? item['ITRT_CNTNT'] ?? '')
                .toString()
                .trim();
        if (subj.isNotEmpty && p > maxP) {
          maxP = p;
        }
      } else if (item is String && item.trim().isNotEmpty) {
        if (i + 1 > maxP) maxP = i + 1;
      }
    }
    return maxP.clamp(0, _hardMaxPeriods);
  }

  List<_TimetableEntry> _parseDayRow(
    List<dynamic> rawPeriods, {
    required int targetPeriods,
  }) {
    final entries = List<_TimetableEntry>.filled(
      targetPeriods,
      const _TimetableEntry(subject: '', teacher: ''),
    );
    var hasExplicitPeriod = false;
    for (final item in rawPeriods) {
      if (item is Map && item['period'] is num) {
        hasExplicitPeriod = true;
        break;
      }
    }
    for (var i = 0; i < rawPeriods.length; i++) {
      final item = rawPeriods[i];
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final pIdx = hasExplicitPeriod
            ? ((map['period'] as num?)?.toInt() ?? (i + 1)) - 1
            : i;
        if (pIdx >= 0 && pIdx < targetPeriods) {
          entries[pIdx] = _TimetableEntry.fromJson(
            map,
            isTeacherMode: _isTeacherMode,
          );
        }
      } else if (item is String && i < targetPeriods) {
        entries[i] = _TimetableEntry(subject: item.trim(), teacher: '');
      }
    }
    return entries;
  }

  List<List<_TimetableEntry>>? _parseWeeklyGrid(Map<String, dynamic> res) {
    final rawWeek =
        res['days'] ?? res['week'] ?? res['weekly'] ?? res['grid'] ?? res['timetable'];

    if (rawWeek is List && rawWeek.isNotEmpty) {
      if (rawWeek.length >= 5 && rawWeek.first is List) {
        var detectedMax = 0;
        for (var d = 0; d < 5; d++) {
          final dayRaw = rawWeek[d];
          if (dayRaw is List) {
            final dayMax = _detectMaxPeriodInList(dayRaw);
            if (dayMax > detectedMax) detectedMax = dayMax;
          }
        }
        final targetPeriods = _resolvePeriodCount(dataMaxPeriod: detectedMax);
        final parsed = <List<_TimetableEntry>>[];
        for (var d = 0; d < 5; d++) {
          final dayRaw = rawWeek[d];
          if (dayRaw is List) {
            parsed.add(_parseDayRow(dayRaw, targetPeriods: targetPeriods));
          } else {
            parsed.add(
              List<_TimetableEntry>.filled(
                targetPeriods,
                const _TimetableEntry(subject: '', teacher: ''),
              ),
            );
          }
        }
        return parsed;
      }
    } else if (rawWeek is Map && rawWeek.isNotEmpty) {
      var detectedMax = 0;
      rawWeek.forEach((_, value) {
        if (value is List) {
          final dayMax = _detectMaxPeriodInList(value);
          if (dayMax > detectedMax) detectedMax = dayMax;
        }
      });
      final targetPeriods = _resolvePeriodCount(dataMaxPeriod: detectedMax);
      final parsed = _normalizeGrid(_grid, targetPeriods);

      // Detect 1-based weekday map keys ('1'..'5', e.g., from fetchTeacherTimetable)
      final usesOneBasedKeys =
          (rawWeek.containsKey('5') || rawWeek.containsKey(5)) &&
              !rawWeek.containsKey('0') &&
              !rawWeek.containsKey(0);

      var matchedAny = false;
      rawWeek.forEach((key, value) {
        int? dayIdx;
        if (usesOneBasedKeys) {
          final numeric = _parseInt(key);
          if (numeric != null && numeric >= 1 && numeric <= 5) {
            dayIdx = numeric - 1;
          }
        }
        dayIdx ??= _parseDayIndex(key);
        if (dayIdx != null && value is List) {
          parsed[dayIdx] = _parseDayRow(value, targetPeriods: targetPeriods);
          matchedAny = true;
        }
      });
      if (matchedAny) return parsed;
    }

    if (res['periods'] is List) {
      final periods = res['periods'] as List;
      if (periods.isEmpty) return null;

      final detectedMax = _detectMaxPeriodInList(periods);
      final targetPeriods = _resolvePeriodCount(dataMaxPeriod: detectedMax);

      final hasDayField = periods.any(
        (item) =>
            item is Map &&
            (item.containsKey('day') ||
                item.containsKey('dayIndex') ||
                item.containsKey('weekday')),
      );

      final parsed = _normalizeGrid(_grid, targetPeriods);

      if (hasDayField) {
        final clearedDays = <int>{};
        for (final item in periods) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final dayIdx = _parseDayIndex(
              map['dayIndex'] ?? map['day'] ?? map['weekday'],
            );
            final pNum = (map['period'] as num?)?.toInt();
            if (dayIdx != null &&
                pNum != null &&
                pNum >= 1 &&
                pNum <= targetPeriods) {
              if (clearedDays.add(dayIdx)) {
                parsed[dayIdx] = List<_TimetableEntry>.filled(
                  targetPeriods,
                  const _TimetableEntry(subject: '', teacher: ''),
                );
              }
              parsed[dayIdx][pNum - 1] = _TimetableEntry.fromJson(
                map,
                isTeacherMode: _isTeacherMode,
              );
            }
          }
        }
        if (clearedDays.isNotEmpty) return parsed;
      } else {
        final targetDayIdx =
            (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : 0;
        final updatedDay = List<_TimetableEntry>.from(parsed[targetDayIdx]);
        var updatedAny = false;
        for (var i = 0; i < periods.length; i++) {
          final item = periods[i];
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final pNum = (map['period'] as num?)?.toInt() ?? (i + 1);
            if (pNum >= 1 && pNum <= targetPeriods) {
              updatedDay[pNum - 1] = _TimetableEntry.fromJson(
                map,
                isTeacherMode: _isTeacherMode,
              );
              updatedAny = true;
            }
          }
        }
        if (updatedAny) {
          parsed[targetDayIdx] = updatedDay;
          return parsed;
        }
      }
    }

    return null;
  }

  String _formatOriginBadge(String originRaw) {
    final lower = originRaw.toLowerCase();
    if (lower.contains('comcigan')) return '컴시간 LIVE';
    if (lower.contains('neis') && !lower.contains('fallback')) return 'NEIS LIVE';
    if (lower.contains('cache')) return '캐시 동기화';
    if (lower == 'fallback' || lower == 'default') return '기본 시간표';
    if (lower.isEmpty) return 'LIVE 동기화';
    return 'LIVE 동기화';
  }

  Future<void> _refreshFromNeis({bool showToast = true}) async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
    });

    try {
      final Object? res = _isTeacherMode
          ? await widget.manager.fetchTeacherTimetable()
          : await widget.manager.syscalls.ipcCall(
              'sys-neis',
              'getTimetable',
              {'mode': widget.mode},
            );

      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final originRaw = (map['origin'] ?? map['source'] ?? '').toString();
        final isFallback = originRaw.toLowerCase() == 'fallback' ||
            originRaw.toLowerCase() == 'default';
        final parsedGrid = _parseWeeklyGrid(map);

        if (parsedGrid != null && mounted) {
          if (isFallback && _hasPersistedGrid && !showToast) {
            return;
          }

          final badge = _isTeacherMode && originRaw.isEmpty
              ? (map['showingHomeroomFallback'] == true ? '담임반 기준' : '교사 LIVE')
              : _formatOriginBadge(originRaw);
          setState(() {
            _periodCount = parsedGrid.first.length;
            _grid = parsedGrid;
            _sourceBadge = badge;
          });

          if (!isFallback || !_hasPersistedGrid) {
            await _persistGrid(origin: badge);
            _hasPersistedGrid = true;
          }

          if (showToast && mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                backgroundColor: _kActiveEmerald,
                content: Text(
                  '실시간 시간표를 반영했습니다 ($badge)',
                  style: const TextStyle(
                    color: _kAccentCyan,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted && showToast) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: _kAccentAmber,
            content: Text(
              '시간표 새로고침 실패: $e',
              style: const TextStyle(
                color: _kBgDark,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  int? _currentPeriodNumber(
    List<({int startMin, int endMin, String range})> periodTimes,
  ) {
    if (_now.weekday < 1 || _now.weekday > 5) return null;
    final mins = _now.hour * 60 + _now.minute;
    for (var i = 0; i < periodTimes.length; i++) {
      final slot = periodTimes[i];
      if (mins >= slot.startMin && mins < slot.endMin) {
        return i + 1;
      }
    }
    return null;
  }

  int? _nextPeriodNumber(
    List<({int startMin, int endMin, String range})> periodTimes,
  ) {
    if (_now.weekday < 1 || _now.weekday > 5) return null;
    final mins = _now.hour * 60 + _now.minute;
    for (var i = 0; i < periodTimes.length; i++) {
      if (mins < periodTimes[i].startMin) {
        return i + 1;
      }
    }
    return null;
  }

  double _currentPeriodProgress(
    int periodNum,
    List<({int startMin, int endMin, String range})> periodTimes,
  ) {
    final slot = periodTimes[(periodNum - 1).clamp(0, periodTimes.length - 1)];
    final nowSec = _now.hour * 3600 + _now.minute * 60 + _now.second;
    final startSec = slot.startMin * 60;
    final endSec = slot.endMin * 60;
    if (endSec <= startSec) return 0.0;
    return ((nowSec - startSec) / (endSec - startSec)).clamp(0.0, 1.0);
  }

  String _currentPeriodCountdown(
    int periodNum,
    List<({int startMin, int endMin, String range})> periodTimes,
  ) {
    final slot = periodTimes[(periodNum - 1).clamp(0, periodTimes.length - 1)];
    final nowSec = _now.hour * 3600 + _now.minute * 60 + _now.second;
    final maxSec = ((slot.endMin - slot.startMin) * 60).clamp(0, 7200);
    final rem = (slot.endMin * 60 - nowSec).clamp(0, maxSec);
    final m = rem ~/ 60;
    final s = (rem % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _editCell(int dayIndex, int periodIndex) async {
    final existing = _grid[dayIndex][periodIndex];
    final subjectCtrl = TextEditingController(text: existing.subject);
    final teacherCtrl = TextEditingController(text: existing.teacher);

    final result = await showDialog<_TimetableEntry?>(
      context: context,
      builder: (ctx) {
        return Localizations(
          locale: const Locale('en'),
          delegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          child: Theme(
            data: ThemeData.dark(useMaterial3: true),
            child: AlertDialog(
          backgroundColor: _kPanelEmerald,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.25)),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _kAccentCyan.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${_weekdays[dayIndex]} ${periodIndex + 1}교시',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kAccentCyan,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '수업 편집',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: subjectCtrl,
                autofocus: true,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  labelText: '과목명',
                  labelStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.65)),
                  hintText: '예: 수학, 정보, 영어',
                  hintStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                  filled: true,
                  fillColor: _kTileEmerald,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: teacherCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: _secondaryFieldLabel,
                  labelStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.65)),
                  hintText: widget.mode == 'teacher' ? '예: 2-3' : '예: 김교사',
                  hintStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                  filled: true,
                  fillColor: _kTileEmerald,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                ctx,
                const _TimetableEntry(subject: '', teacher: ''),
              ),
              child: const Text(
                '비우기',
                style: TextStyle(
                  color: _kAccentAmber,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                '취소',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccentCyan,
                foregroundColor: _kBgDark,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(
                ctx,
                _TimetableEntry(
                  subject: subjectCtrl.text.trim(),
                  teacher: teacherCtrl.text.trim(),
                ),
              ),
              child: const Text(
                '저장',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
            ),
          ),
        );
      },
    );

    subjectCtrl.dispose();
    teacherCtrl.dispose();

    if (result != null && mounted) {
      setState(() {
        _grid[dayIndex][periodIndex] = result;
        _sourceBadge = '사용자 편집';
        _hasPersistedGrid = true;
      });
      await _persistGrid(origin: '사용자 편집');
    }
  }

  @override
  Widget build(BuildContext context) {
    final todayIdx =
        (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : -1;
    final periodTimes = _computePeriodTimes(_periodCount);
    final currentPeriod = _currentPeriodNumber(periodTimes);
    final nextPeriod = _nextPeriodNumber(periodTimes);
    final specialRoomGrid = _resolveSpecialRoomGrid();

    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kPanelEmerald,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          tooltip: '뒤로가기',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            height: 1,
            color: _kAccentCyan.withValues(alpha: 0.18),
          ),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BodockPluginLogo(
              moduleId: 'mod-timetable',
              size: 32,
              showBadge: false,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'TimetableDock · $_modeTitle',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: BodockColors.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
            ),
            if (_isSpecialRoomMode) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _kBgDark,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _kAccentCyan.withValues(alpha: 0.75),
                  ),
                ),
                child: Text(
                  '[특별실 · $_specialRoomDisplayName]',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: _kAccentCyan,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton.icon(
              onPressed: () async {
                final loaded =
                    await BodockPeriodTimeStore.load(periodCount: _periodCount);
                final dayRow = _grid[_selectedDayIdx];
                final slots = List.generate(loaded.length, (i) {
                  final s = loaded[i];
                  final subj = s.subject.isNotEmpty
                      ? s.subject
                      : (i < dayRow.length ? dayRow[i].subject : '');
                  return BodockPeriodTimeSlot(
                    period: s.period,
                    startMin: s.startMin,
                    endMin: s.endMin,
                    subject: subj,
                  );
                });
                if (!mounted) return;
                final updated =
                    await showGeneralDialog<List<BodockPeriodTimeSlot>>(
                  context: context,
                  barrierDismissible: true,
                  barrierLabel: '닫기',
                  barrierColor: Colors.black54,
                  pageBuilder: (ctx, _, _) =>
                      BodockPeriodTimeEditorDialog(initialSlots: slots),
                );
                if (updated != null && mounted) {
                  var gridChanged = false;
                  for (var i = 0;
                      i < updated.length && i < _grid[_selectedDayIdx].length;
                      i++) {
                    final nextSubj = updated[i].subject.trim();
                    final cur = _grid[_selectedDayIdx][i];
                    if (nextSubj.isNotEmpty && nextSubj != cur.subject) {
                      _grid[_selectedDayIdx][i] = _TimetableEntry(
                        subject: nextSubj,
                        teacher: cur.teacher,
                        isChanged: true,
                      );
                      gridChanged = true;
                    }
                  }
                  if (gridChanged) {
                    await _persistGrid(origin: '사용자 편집');
                  }
                  if (mounted) setState(() {});
                }
              },
              icon: const Icon(
                Icons.schedule_outlined,
                size: 17,
                color: _kAccentCyan,
              ),
              label: const Text(
                '교시 시간',
                style: TextStyle(
                  color: _kAccentCyan,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: TextButton.icon(
              onPressed: () => _showTimetableAdjustmentDialog(),
              icon: const Icon(
                Icons.edit_calendar_rounded,
                size: 17,
                color: _kAccentAmber,
              ),
              label: const Text(
                '시간표 조정',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kAccentAmber,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: _kAccentAmber.withValues(alpha: 0.14),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: _kAccentAmber.withValues(alpha: 0.45)),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: _isRefreshing
                  ? null
                  : () => _refreshFromNeis(showToast: true),
              icon: _isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _kAccentCyan,
                      ),
                    )
                  : const Icon(
                      Icons.refresh_rounded,
                      size: 18,
                      color: _kAccentCyan,
                    ),
              label: const Text(
                '실시간 새로고침',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kAccentCyan,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: _kActiveEmerald.withValues(alpha: 0.65),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.45)),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned(
            top: -120,
            right: -100,
            child: IgnorePointer(
              child: Container(
                width: 320,
                height: 320,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _kAccentTeal.withValues(alpha: 0.12),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: _kAccentCyan),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        child: _buildHeroCard(
                          todayIdx: todayIdx,
                          currentPeriod: currentPeriod,
                          nextPeriod: nextPeriod,
                          periodTimes: periodTimes,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _buildViewToolbar(),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: _showTodayPanel
                            ? _buildTodayVerticalPanel(
                                todayIdx: todayIdx,
                                currentPeriod: currentPeriod,
                                nextPeriod: nextPeriod,
                                periodTimes: periodTimes,
                                specialRoomGrid: specialRoomGrid,
                              )
                            : _buildTimetableGrid(
                                todayIdx: todayIdx,
                                currentPeriod: currentPeriod,
                                periodTimes: periodTimes,
                                specialRoomGrid: specialRoomGrid,
                              ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewToolbar() {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _kPanelEmerald,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _kAccentCyan.withValues(alpha: 0.18)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildViewToggleChip(
                selected: _showTodayPanel,
                icon: Icons.view_agenda_rounded,
                label: '오늘의 시간표',
                onTap: () {
                  if (!_showTodayPanel) {
                    setState(() {
                      _showTodayPanel = true;
                    });
                  }
                },
              ),
              const SizedBox(width: 4),
              _buildViewToggleChip(
                selected: !_showTodayPanel,
                icon: Icons.grid_view_rounded,
                label: '주간 (월~금)',
                onTap: () {
                  if (_showTodayPanel) {
                    setState(() {
                      _showTodayPanel = false;
                    });
                  }
                },
              ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isRefreshing) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _kAccentCyan.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _kAccentCyan.withValues(alpha: 0.35)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: _kAccentCyan,
                      ),
                    ),
                    SizedBox(width: 6),
                    Text(
                      '동기화 중',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _kAccentCyan,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _kActiveEmerald.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccentCyan.withValues(alpha: 0.45)),
              ),
              child: Text(
                _sourceBadge,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: _kAccentCyan,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildViewToggleChip({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? _kActiveEmerald : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: selected
                ? Border.all(color: _kAccentCyan.withValues(alpha: 0.6))
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? _kAccentCyan : Colors.white60,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: selected ? _kAccentCyan : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard({
    required int todayIdx,
    required int? currentPeriod,
    required int? nextPeriod,
    required List<({int startMin, int endMin, String range})> periodTimes,
  }) {
    final schoolTitle = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : (widget.manager.schoolId.isNotEmpty
            ? widget.manager.schoolId
            : 'Boardest 스마트 교실');
    final gradeClassBadge = _isTeacherMode &&
            widget.manager.teacherName.trim().isNotEmpty
        ? '${widget.manager.teacherName.trim()} 선생님'
        : '${widget.manager.grade}학년 ${widget.manager.classNo}반';

    _TimetableEntry? currentEntry;
    if (todayIdx >= 0 &&
        currentPeriod != null &&
        currentPeriod - 1 < _grid[todayIdx].length) {
      currentEntry = _grid[todayIdx][currentPeriod - 1];
    }

    _TimetableEntry? nextEntry;
    if (todayIdx >= 0 &&
        nextPeriod != null &&
        nextPeriod - 1 < _grid[todayIdx].length) {
      nextEntry = _grid[todayIdx][nextPeriod - 1];
    }

    final currentSubjectText =
        (currentEntry != null && currentEntry.subject.isNotEmpty)
            ? '$currentPeriod교시 · ${currentEntry.subject}'
            : (todayIdx < 0 ? '주말 · 월요일 시간표 미리보기' : '현재 정규 수업 없음');
    final currentSubText =
        (currentEntry != null && currentEntry.subject.isNotEmpty)
            ? '${currentEntry.teacher.isNotEmpty ? '${currentEntry.teacher} · ' : ''}${periodTimes[currentPeriod! - 1].range}'
            : (todayIdx < 0
                ? '월~금 실시간 시간표를 확인하고 탭하여 편집하세요'
                : '쉬는 시간 · 점심 시간 또는 방과 후입니다');

    final nextSubjectText =
        (nextEntry != null && nextEntry.subject.isNotEmpty)
            ? '$nextPeriod교시 · ${nextEntry.subject}'
            : '다음 정규 수업 없음';
    final nextSubText = (nextEntry != null && nextEntry.subject.isNotEmpty)
        ? '${nextEntry.teacher.isNotEmpty ? '${nextEntry.teacher} · ' : ''}${periodTimes[nextPeriod! - 1].range}'
        : '오늘 남은 교시가 없습니다';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kPanelEmerald,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: _kAccentCyan.withValues(alpha: 0.18),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.school_rounded, size: 18, color: _kAccentCyan),
                  const SizedBox(width: 8),
                  Text(
                    schoolTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  if (widget.manager.schoolKind.isNotEmpty)
                    _buildPill(widget.manager.schoolKind, _kAccentTeal),
                  _buildPill(gradeClassBadge, _kAccentCyan),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final nowBox = _buildLessonHeroBox(
                label: '지금 수업',
                title: currentSubjectText,
                subtitle: currentSubText,
                accent: _kAccentCyan,
                bgColor: _kActiveEmerald.withValues(alpha: 0.5),
                icon: Icons.play_circle_fill_rounded,
              );
              final nextBox = _buildLessonHeroBox(
                label: '다음 수업',
                title: nextSubjectText,
                subtitle: nextSubText,
                accent: _kAccentTeal,
                bgColor: _kTileEmerald,
                icon: Icons.skip_next_rounded,
              );

              if (narrow) {
                return Column(
                  children: [
                    nowBox,
                    const SizedBox(height: 10),
                    nextBox,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: nowBox),
                  const SizedBox(width: 12),
                  Expanded(child: nextBox),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _buildLessonHeroBox({
    required String label,
    required String title,
    required String subtitle,
    required Color accent,
    required Color bgColor,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.65),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Verbatim Boardest `BstTodayTimetablePanel` emerald vertical period cards.
  Widget _buildTodayVerticalPanel({
    required int todayIdx,
    required int? currentPeriod,
    required int? nextPeriod,
    required List<({int startMin, int endMin, String range})> periodTimes,
    List<List<BodockSpecialRoomSlot?>> specialRoomGrid = const [],
  }) {
    final dayIdx = _selectedDayIdx.clamp(0, 4);
    final isViewingToday = dayIdx == todayIdx;
    final dayEntries = _grid[dayIdx];
    final nowMins = _now.hour * 60 + _now.minute;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _kPanelEmerald,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: _kAccentCyan.withValues(alpha: 0.16),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Panel header matching `BstTodayTimetablePanel`
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _kAccentCyan.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.dashboard_rounded,
                        color: _kAccentCyan,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              'Boardest',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.3,
                              ),
                            ),
                            SizedBox(width: 5),
                            Text(
                              'by Jiwho',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: _kAccentCyan,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          isViewingToday
                              ? '오늘의 시간표 (${_weekdays[dayIdx]}요일)'
                              : (todayIdx < 0 && dayIdx == 0
                                  ? '월요일 시간표'
                                  : '${_weekdays[dayIdx]}요일 시간표'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(5, (idx) {
                    final selected = idx == dayIdx;
                    final isToday = idx == todayIdx;
                    return Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Material(
                        color: selected
                            ? _kAccentCyan
                            : (isToday
                                ? _kActiveEmerald
                                : _kTileEmerald),
                        borderRadius: BorderRadius.circular(9),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () {
                            setState(() {
                              _selectedDayIdx = idx;
                            });
                          },
                          child: Container(
                            width: 34,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: selected
                                    ? _kAccentCyan
                                    : (isToday
                                        ? _kAccentCyan.withValues(alpha: 0.55)
                                        : _kAccentTeal.withValues(alpha: 0.3)),
                              ),
                            ),
                            child: Text(
                              _weekdays[idx],
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: selected
                                    ? _kBgDark
                                    : (isToday ? _kAccentCyan : Colors.white70),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
            const SizedBox(height: 12),
            ...List.generate(_periodCount, (periodIdx) {
              final periodNum = periodIdx + 1;
              final rawEntry = dayEntries[periodIdx];
              final adj = _adjustmentFor(dayIdx, periodNum);
              final specialSlot =
                  _specialRoomSlotAt(specialRoomGrid, dayIdx, periodNum);
              final baseEntry = adj == null
                  ? rawEntry
                  : _TimetableEntry(
                      subject: adj.subject.isNotEmpty
                          ? adj.subject
                          : rawEntry.subject,
                      teacher: adj.teacher.isNotEmpty
                          ? adj.teacher
                          : rawEntry.teacher,
                      isChanged: true,
                    );
              final entry = specialSlot == null
                  ? baseEntry
                  : _TimetableEntry(
                      subject: specialSlot.subject.isNotEmpty
                          ? specialSlot.subject
                          : baseEntry.subject,
                      teacher: specialSlot.teacher.isNotEmpty
                          ? specialSlot.teacher
                          : baseEntry.teacher,
                      isChanged: baseEntry.isChanged,
                    );
              final slot = periodTimes[periodIdx];
              final isNow = isViewingToday && currentPeriod == periodNum;
              final isNext =
                  isViewingToday && currentPeriod == null && nextPeriod == periodNum;
              final isPast = isViewingToday && nowMins >= slot.endMin;
              final isEmpty = entry.subject.isEmpty && specialSlot == null;

              return Padding(
                padding: EdgeInsets.only(
                  bottom: periodIdx == _periodCount - 1 ? 0 : 9,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _editCell(dayIdx, periodIdx),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isNow
                            ? _kActiveEmerald
                            : (isNext
                                ? _kNextEmerald
                                : _kTileEmerald.withValues(
                                    alpha: isPast ? 0.55 : 1.0,
                                  )),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isNow
                              ? _kAccentCyan
                              : (isNext
                                  ? _kAccentTeal.withValues(alpha: 0.75)
                                  : _kAccentTeal.withValues(alpha: 0.32)),
                          width: isNow ? 2.0 : 1.2,
                        ),
                        boxShadow: isNow
                            ? [
                                BoxShadow(
                                  color: _kAccentCyan.withValues(alpha: 0.35),
                                  blurRadius: 12,
                                  spreadRadius: 1,
                                ),
                              ]
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                      ),
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                // Period badge pill (verbatim Boardest style)
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isNow
                                            ? _kAccentCyan
                                            : Colors.white12,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '$periodNum교시',
                                        style: TextStyle(
                                          color: isNow
                                              ? Colors.black
                                              : Colors.white70,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      slot.range,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: Colors.white.withValues(
                                          alpha: isPast ? 0.35 : 0.55,
                                        ),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: isEmpty
                                      ? Text(
                                          '수업 없음 (탭하여 입력)',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white
                                                .withValues(alpha: 0.28),
                                          ),
                                        )
                                      : Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                entry.subject,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 19,
                                                  fontWeight: FontWeight.w900,
                                                  color: entry.isChanged
                                                      ? _kAccentCoral
                                                      : (isNow
                                                          ? _kAccentCyan
                                                          : (isPast
                                                              ? Colors.white60
                                                              : Colors.white)),
                                                ),
                                              ),
                                            ),
                                            if (specialSlot != null) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _kBgDark,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: _kAccentCyan
                                                        .withValues(
                                                      alpha: 0.75,
                                                    ),
                                                  ),
                                                ),
                                                child: Text(
                                                  specialSlot.classLabel,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w900,
                                                    color: _kAccentCyan,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (adj != null) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _adjustmentBadgeColor(
                                                    adj.adjustmentType,
                                                  ).withValues(alpha: 0.2),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color:
                                                        _adjustmentBadgeColor(
                                                      adj.adjustmentType,
                                                    ).withValues(alpha: 0.65),
                                                  ),
                                                ),
                                                child: Text(
                                                  adj.adjustmentType,
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w900,
                                                    color:
                                                        _adjustmentBadgeColor(
                                                      adj.adjustmentType,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (entry.teacher.isNotEmpty) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: (isNow
                                                          ? _kAccentCyan
                                                          : _kAccentTeal)
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(7),
                                                ),
                                                child: Text(
                                                  entry.teacher,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: isNow
                                                        ? _kAccentCyan
                                                        : _kAccentMint,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                ),
                                const SizedBox(width: 8),
                                if (isNow)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          _kAccentCyan.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: _kAccentCyan,
                                        width: 0.9,
                                      ),
                                    ),
                                    child: Text(
                                      '${_currentPeriodCountdown(periodNum, periodTimes)} 남음',
                                      style: const TextStyle(
                                        color: _kAccentCyan,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  )
                                else if (isNext)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          _kAccentTeal.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      '다음 수업',
                                      style: TextStyle(
                                        color: _kAccentMint,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  )
                                else if (isPast)
                                  Text(
                                    '종료',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          Colors.white.withValues(alpha: 0.35),
                                    ),
                                  )
                                else
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 16,
                                    color: Colors.white.withValues(alpha: 0.3),
                                  ),
                              ],
                            ),
                          ),
                          if (isNow)
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: ClipRRect(
                                borderRadius: const BorderRadius.only(
                                  bottomLeft: Radius.circular(14),
                                  bottomRight: Radius.circular(14),
                                ),
                                child: LinearProgressIndicator(
                                  value: _currentPeriodProgress(periodNum, periodTimes),
                                  minHeight: 3.5,
                                  backgroundColor: Colors.white12,
                                  valueColor: const AlwaysStoppedAnimation(
                                    _kAccentCyan,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildTimetableGrid({
    required int todayIdx,
    required int? currentPeriod,
    required List<({int startMin, int endMin, String range})> periodTimes,
    List<List<BodockSpecialRoomSlot?>> specialRoomGrid = const [],
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tableWidth =
            constraints.maxWidth > 620 ? constraints.maxWidth : 620.0;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              width: tableWidth - 32,
              decoration: BoxDecoration(
                color: _kPanelEmerald,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _kAccentCyan.withValues(alpha: 0.18),
                  width: 1.2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Table(
                  border: TableBorder.all(
                    color: _kAccentTeal.withValues(alpha: 0.16),
                    width: 1,
                  ),
                  columnWidths: const {
                    0: FixedColumnWidth(68),
                    1: FlexColumnWidth(),
                    2: FlexColumnWidth(),
                    3: FlexColumnWidth(),
                    4: FlexColumnWidth(),
                    5: FlexColumnWidth(),
                  },
                  children: [
                    // Header row (Mon - Fri)
                    TableRow(
                      decoration: const BoxDecoration(color: _kTileEmerald),
                      children: [
                        const SizedBox(
                          height: 46,
                          child: Center(
                            child: Text(
                              '교시',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white60,
                              ),
                            ),
                          ),
                        ),
                        ...List.generate(5, (dayIdx) {
                          final isToday = dayIdx == todayIdx;
                          return Container(
                            height: 46,
                            color: isToday
                                ? _kActiveEmerald
                                : Colors.transparent,
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${_weekdays[dayIdx]}요일',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: isToday
                                          ? _kAccentCyan
                                          : Colors.white,
                                    ),
                                  ),
                                  if (isToday) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: _kAccentCyan,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),

                    // Period rows 1.._periodCount
                    ...List.generate(_periodCount, (periodIdx) {
                      final periodNum = periodIdx + 1;
                      final isCurrentRow = currentPeriod == periodNum;

                      return TableRow(
                        children: [
                          Container(
                            height: 76,
                            color: isCurrentRow
                                ? _kActiveEmerald.withValues(alpha: 0.65)
                                : _kPanelEmerald,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '$periodNum교시',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    color: isCurrentRow
                                        ? _kAccentCyan
                                        : _kAccentTeal,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  periodTimes[periodIdx].range.split('~').first,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.white.withValues(alpha: 0.5),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ...List.generate(5, (dayIdx) {
                            final rawEntry = _grid[dayIdx][periodIdx];
                            final adj = _adjustmentFor(dayIdx, periodNum);
                            final specialSlot = _specialRoomSlotAt(
                              specialRoomGrid,
                              dayIdx,
                              periodNum,
                            );
                            final baseEntry = adj == null
                                ? rawEntry
                                : _TimetableEntry(
                                    subject: adj.subject.isNotEmpty
                                        ? adj.subject
                                        : rawEntry.subject,
                                    teacher: adj.teacher.isNotEmpty
                                        ? adj.teacher
                                        : rawEntry.teacher,
                                    isChanged: true,
                                  );
                            final entry = specialSlot == null
                                ? baseEntry
                                : _TimetableEntry(
                                    subject: specialSlot.subject.isNotEmpty
                                        ? specialSlot.subject
                                        : baseEntry.subject,
                                    teacher: specialSlot.teacher.isNotEmpty
                                        ? specialSlot.teacher
                                        : baseEntry.teacher,
                                    isChanged: baseEntry.isChanged,
                                  );
                            final isCurrentCell =
                                dayIdx == todayIdx && isCurrentRow;
                            final isTodayCol = dayIdx == todayIdx;
                            final isEmpty =
                                entry.subject.isEmpty && specialSlot == null;

                            return Material(
                              color: isCurrentCell
                                  ? _kActiveEmerald
                                  : (isTodayCol
                                      ? _kNextEmerald.withValues(alpha: 0.55)
                                      : Colors.transparent),
                              child: InkWell(
                                onTap: () => _editCell(dayIdx, periodIdx),
                                child: Container(
                                  height: 76,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: specialSlot != null ? 3 : 6,
                                  ),
                                  decoration: isCurrentCell
                                      ? BoxDecoration(
                                          border: Border.all(
                                            color: _kAccentCyan,
                                            width: 1.8,
                                          ),
                                        )
                                      : null,
                                  child: isEmpty
                                      ? Center(
                                          child: Text(
                                            '-',
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.2),
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        )
                                      : Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            if (specialSlot != null)
                                              Container(
                                                margin: const EdgeInsets.only(
                                                  bottom: 2,
                                                ),
                                                padding: const EdgeInsets
                                                    .symmetric(
                                                  horizontal: 5,
                                                  vertical: 1,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _kBgDark,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  border: Border.all(
                                                    color: _kAccentCyan
                                                        .withValues(
                                                      alpha: 0.75,
                                                    ),
                                                  ),
                                                ),
                                                child: Text(
                                                  specialSlot.classLabel,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w900,
                                                    color: _kAccentCyan,
                                                  ),
                                                ),
                                              ),
                                            if (adj != null)
                                              Container(
                                                margin: const EdgeInsets.only(
                                                  bottom: 2,
                                                ),
                                                padding: const EdgeInsets
                                                    .symmetric(
                                                  horizontal: 5,
                                                  vertical: 1,
                                                ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      _adjustmentBadgeColor(
                                                    adj.adjustmentType,
                                                  ).withValues(alpha: 0.22),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  adj.adjustmentType,
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w900,
                                                    color:
                                                        _adjustmentBadgeColor(
                                                      adj.adjustmentType,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            if (entry.subject.isNotEmpty)
                                              Text(
                                                entry.subject,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize:
                                                      specialSlot != null
                                                          ? 13.5
                                                          : 15,
                                                  fontWeight: FontWeight.w900,
                                                  color: entry.isChanged
                                                      ? _kAccentCoral
                                                      : (isCurrentCell
                                                          ? _kAccentCyan
                                                          : Colors.white),
                                                ),
                                              ),
                                            if (entry.teacher.isNotEmpty) ...[
                                              SizedBox(
                                                height:
                                                    specialSlot != null ? 1 : 3,
                                              ),
                                              Text(
                                                entry.teacher,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: isCurrentCell
                                                      ? _kAccentMint
                                                      : _kAccentTeal,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                ),
                              ),
                            );
                          }),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
