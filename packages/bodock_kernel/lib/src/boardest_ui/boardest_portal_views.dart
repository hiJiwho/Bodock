import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_teacher_parity_panels.dart';
import 'bodock_teacher_sync_views.dart';

const Color _bgDark = BodockColors.background;
const Color _surfaceDark = BodockColors.surface;
const Color _cardDark = BodockColors.card;
const Color _elevatedDark = BodockColors.elevated;
const Color _cyan = BodockColors.cyan;
const Color _primary = BodockColors.primary;
const Color _indigo = BodockColors.indigo;
const Color _orange = BodockColors.warning;
const Color _green = BodockColors.success;

/// Type alias preserving both `BoardestTeacherView` and `BoardestTeacherPortalView` names.
typedef BoardestTeacherPortalView = BoardestTeacherView;
typedef BodockTeacherHubView = BoardestTeacherView;
typedef BodockTeacherView = BoardestTeacherView;

/// Type alias preserving both `BoardestStudentView` and `BoardestStudentPortalView` names.
typedef BoardestStudentPortalView = BoardestStudentView;

/// Full Modularized `boardest_teacher`-grade Teacher Workspace (`TeacherDock`).
/// Responsive sidebar (`>= 840px`) / top tab bar (`< 840px`) with 7 dedicated tabs:
/// 0. 대시보드 (Dashboard)
/// 1. 교사 시간표 (Weekly Timetable)
/// 2. 급식 호출 (MealCallDock)
/// 3. 교실 쪽지 (MsgDock)
/// 4. 수행 · 공지 (TaskDock)
/// 5. 자료 · 교과서 (Drive & TBP)
/// 6. 학교 관리 (`sys-school`)
class BoardestTeacherView extends StatefulWidget {
  const BoardestTeacherView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestTeacherView> createState() => _BoardestTeacherViewState();
}

class _BoardestTeacherViewState extends State<BoardestTeacherView> {
  static const List<({String id, String label, String shortLabel, IconData icon, Color accent})>
      _tabs = [
    (
      id: 'dashboard',
      label: '대시보드',
      shortLabel: '대시보드',
      icon: Icons.dashboard_customize_rounded,
      accent: _cyan,
    ),
    (
      id: 'timetable',
      label: '교사 시간표',
      shortLabel: '시간표',
      icon: Icons.calendar_view_week_rounded,
      accent: _indigo,
    ),
    (
      id: 'mealcall',
      label: '급식 호출',
      shortLabel: '급식호출',
      icon: Icons.campaign_rounded,
      accent: BodockColors.orange,
    ),
    (
      id: 'msgdock',
      label: '교실 쪽지',
      shortLabel: '쪽지',
      icon: Icons.mark_chat_unread_rounded,
      accent: _primary,
    ),
    (
      id: 'taskdock',
      label: '수행 · 공지',
      shortLabel: '수행·공지',
      icon: Icons.assignment_turned_in_rounded,
      accent: BodockColors.pink,
    ),
    (
      id: 'drive',
      label: '자료 · 교과서',
      shortLabel: '자료·TBP',
      icon: Icons.folder_special_rounded,
      accent: _orange,
    ),
    (
      id: 'school',
      label: '학교 관리',
      shortLabel: '학교관리',
      icon: Icons.account_balance_rounded,
      accent: _green,
    ),
    (
      id: 'timetable_adjust',
      label: '시간표 조정',
      shortLabel: '시간표조정',
      icon: Icons.edit_calendar_rounded,
      accent: _cyan,
    ),
    (
      id: 'textbook_lookup',
      label: '교과서 사진',
      shortLabel: '교과서',
      icon: Icons.menu_book_rounded,
      accent: _orange,
    ),
    (
      id: 'special_room',
      label: '특별실 관리',
      shortLabel: '특별실',
      icon: Icons.meeting_room_rounded,
      accent: _green,
    ),
  ];

  static const List<List<String>> _steganoShuffleMap = [
    ['Y1', 'X1', 'X2', 'Y2', 'X3', 'X4'],
    ['X1', 'Y1', 'X2', 'X3', 'Y2', 'X4'],
    ['X1', 'X2', 'Y1', 'X3', 'X4', 'Y2'],
    ['Y1', 'X1', 'X2', 'X3', 'Y2', 'X4'],
    ['X1', 'Y1', 'X2', 'X3', 'X4', 'Y2'],
  ];

  static const List<String> _dayLabels = ['월', '화', '수', '목', '금'];

  int _activeTab = 0;

  // Live 1-second clock & 60s OTP countdown
  Timer? _tickTimer;
  DateTime _now = DateTime.now();

  // Online classrooms
  bool _loadingRooms = false;
  List<Map<String, dynamic>> _onlineRooms = [];

  // Teacher & homeroom timetable
  bool _loadingTeacherTimetable = false;
  bool _loadingHomeroomTimetable = false;
  bool _showHomeroomTimetable = false;
  String _selectedTeacherShortName = '';
  Map<String, dynamic>? _homeroomTimetable;

  // Drive & TBP tab state
  String _driveFolder = 'bst-save';
  String? _openingFileId;

  // sys-school profile editor controllers
  late final TextEditingController _schoolIdCtrl;
  late final TextEditingController _schoolNameCtrl;
  late final TextEditingController _comciganCodeCtrl;
  late final TextEditingController _atptCodeCtrl;
  late final TextEditingController _sdSchulCodeCtrl;
  late final TextEditingController _teacherNameCtrl;
  late final TextEditingController _teacherShortNameCtrl;
  late final TextEditingController _firstStartCtrl;
  late final TextEditingController _lessonMinCtrl;
  late final TextEditingController _breakMinCtrl;
  late final TextEditingController _lunchMinCtrl;

  int _cfgGrade = 1;
  int _cfgClassNo = 1;
  int _cfgCafeteria = 1;
  int _lunchAfterPeriod = 4;
  bool _lookingUpSchool = false;
  bool _refreshingSchoolData = false;
  bool _savingSchoolConfig = false;
  String? _schoolStatusMessage;

  @override
  void initState() {
    super.initState();
    final m = widget.manager;
    final ts = m.timeSettings;

    _schoolIdCtrl = TextEditingController(text: m.schoolId);
    _schoolNameCtrl = TextEditingController(text: m.schoolName);
    _comciganCodeCtrl = TextEditingController(
      text: m.comciganCode > 0 ? '${m.comciganCode}' : '',
    );
    _atptCodeCtrl = TextEditingController(text: m.atptCode);
    _sdSchulCodeCtrl = TextEditingController(text: m.sdSchulCode);
    _teacherNameCtrl = TextEditingController(text: m.teacherName);
    _teacherShortNameCtrl = TextEditingController(
      text: _deriveShortName(m.teacherName),
    );
    _firstStartCtrl = TextEditingController(
      text: ts['firstPeriodStart']?.toString() ?? '08:50',
    );
    _lessonMinCtrl = TextEditingController(
      text: (ts['lessonDuration'] ?? 45).toString(),
    );
    _breakMinCtrl = TextEditingController(
      text: (ts['breakDuration'] ?? 10).toString(),
    );
    _lunchMinCtrl = TextEditingController(
      text: (ts['lunchDuration'] ?? 60).toString(),
    );

    _cfgGrade = m.grade;
    _cfgClassNo = m.classNo;
    _lunchAfterPeriod = (ts['lunchAfterPeriod'] as num?)?.toInt() ?? 4;
    _selectedTeacherShortName = _deriveShortName(m.teacherName);

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });

    unawaited(_hydrateExtendedSchoolProfile());
    unawaited(widget.manager.ensureCloudSessionStarted());
    unawaited(_loadTeacherTimetable());
    unawaited(_loadHomeroomTimetable());
    unawaited(_refreshOnlineClassrooms());
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _schoolIdCtrl.dispose();
    _schoolNameCtrl.dispose();
    _comciganCodeCtrl.dispose();
    _atptCodeCtrl.dispose();
    _sdSchulCodeCtrl.dispose();
    _teacherNameCtrl.dispose();
    _teacherShortNameCtrl.dispose();
    _firstStartCtrl.dispose();
    _lessonMinCtrl.dispose();
    _breakMinCtrl.dispose();
    _lunchMinCtrl.dispose();
    super.dispose();
  }

  String _str(Object? v) => v?.toString().trim() ?? '';

  String _deriveShortName(String fullName) {
    final trimmed = fullName.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.length <= 3 ? trimmed : trimmed.substring(0, 3);
  }

  Future<void> _hydrateExtendedSchoolProfile() async {
    try {
      final saved =
          await widget.manager.syscalls.kvGet('sys-school', 'teacher_meta_v1');
      if (saved is Map && mounted) {
        final shortName = _str(saved['teacherShortName']);
        final caf = (saved['cafeteriaNumber'] as num?)?.toInt();
        setState(() {
          if (shortName.isNotEmpty) {
            _teacherShortNameCtrl.text = shortName;
            _selectedTeacherShortName = shortName;
          }
          if (caf != null && caf >= 1 && caf <= 3) {
            _cfgCafeteria = caf;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _loadTeacherTimetable({String? teacherName}) async {
    if (mounted) setState(() => _loadingTeacherTimetable = true);
    try {
      if (teacherName != null && teacherName.trim().isNotEmpty) {
        _selectedTeacherShortName = teacherName.trim();
        await widget.manager.syscalls.kvSet('sys-school', 'teacher_meta_v1', {
          'teacherShortName': _selectedTeacherShortName,
          'cafeteriaNumber': _cfgCafeteria,
        });
      }
      await widget.manager.fetchTeacherTimetable();
    } catch (_) {
      // Gracefully fall back to cachedTeacherTimetable if available
    } finally {
      if (mounted) setState(() => _loadingTeacherTimetable = false);
    }
  }

  Future<void> _loadHomeroomTimetable() async {
    if (mounted) setState(() => _loadingHomeroomTimetable = true);
    try {
      final res = await widget.manager.fetchTimetable(
        grade: widget.manager.grade,
        classNo: widget.manager.classNo,
      );
      if (mounted) {
        setState(() => _homeroomTimetable = res);
      }
    } catch (_) {
      if (mounted && widget.manager.cachedTodayTimetable != null) {
        setState(() => _homeroomTimetable = widget.manager.cachedTodayTimetable);
      }
    } finally {
      if (mounted) setState(() => _loadingHomeroomTimetable = false);
    }
  }

  Future<void> _refreshOnlineClassrooms() async {
    if (mounted) setState(() => _loadingRooms = true);
    try {
      final res = await widget.manager.syscalls
          .ipcCall('sys-rtdb', 'listOnlineClassrooms', {});
      final list = <Map<String, dynamic>>[];
      if (res is Map && res['online'] is List) {
        for (final item in res['online'] as List) {
          if (item is Map) {
            list.add(item.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
      if (mounted) {
        setState(() {
          _onlineRooms = list;
          _loadingRooms = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingRooms = false);
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Stegano OTP & Current Period Helpers
  // ─────────────────────────────────────────────────────────────

  String _resolveLiveOtp(BodockModuleManager m) {
    final fromManager = _str(m.cloudOtp);
    if (fromManager.length == 6 && int.tryParse(fromManager) != null) {
      return fromManager;
    }
    // Deterministic 60-second fallback Stegano OTP aligned with minute bucket
    final cid = '${m.classNo}'.padLeft(2, '0');
    final c2 = cid.substring(cid.length - 2);
    final minuteEpoch = _now.millisecondsSinceEpoch ~/ 60000;
    final totpNum = ((minuteEpoch * 7919 + m.grade * 101 + m.classNo * 37) % 9000) + 1000;
    final t = totpNum.toString().padLeft(4, '0');
    final bucket = ((_now.minute % 5) + 5) % 5;
    final tokens = <String, String>{
      'Y1': c2[0],
      'Y2': c2[1],
      'X1': t[0],
      'X2': t[1],
      'X3': t[2],
      'X4': t[3],
    };
    return _steganoShuffleMap[bucket].map((k) => tokens[k] ?? '0').join();
  }

  String _formatOtpSpaced(String code) {
    final clean = code.replaceAll(RegExp(r'\s+'), '');
    if (clean.length == 6) {
      return '${clean.substring(0, 3)} ${clean.substring(3)}';
    }
    return clean.isEmpty ? '--- ---' : clean;
  }

  /// Computes 1-based current period (1..7) from `timeSettings`, or `0` if outside class.
  int _computeCurrentPeriod() {
    if (_now.weekday > 5) return 0;
    final ts = widget.manager.timeSettings;
    final startStr = ts['firstPeriodStart']?.toString() ?? '08:50';
    final parts = startStr.split(':');
    final startHour = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 8) : 8;
    final startMin = parts.length > 1 ? (int.tryParse(parts[1]) ?? 50) : 50;
    final lessonDur = (ts['lessonDuration'] as num?)?.toInt() ?? 45;
    final breakDur = (ts['breakDuration'] as num?)?.toInt() ?? 10;
    final lunchDur = (ts['lunchDuration'] as num?)?.toInt() ?? 60;
    final lunchAfter = (ts['lunchAfterPeriod'] as num?)?.toInt() ?? 4;

    final nowMin = _now.hour * 60 + _now.minute;
    var cursor = startHour * 60 + startMin;

    for (var p = 1; p <= 7; p++) {
      final end = cursor + lessonDur;
      if (nowMin >= cursor && nowMin < end) return p;
      cursor = end + (p == lunchAfter ? lunchDur : breakDur);
    }
    return 0;
  }

  // ─────────────────────────────────────────────────────────────
  // Teacher Timetable Parsing (Resilient to Map/List Shapes)
  // ─────────────────────────────────────────────────────────────

  /// Returns a 5×7 grid (`days[0..4][0..6]`) of `{grade, classNum, subject, teacher}`.
  List<List<Map<String, dynamic>?>> _extractWeeklyGrid(
    Object? raw, {
    required bool isHomeroom,
  }) {
    final grid = List<List<Map<String, dynamic>?>>.generate(
      5,
      (_) => List<Map<String, dynamic>?>.filled(7, null),
    );
    if (raw is! Map) return grid;

    // Shape A: `weekly` or `days` as List of 5 day entries
    final weeklyRaw = raw['weekly'] ?? raw['days'] ?? raw['grid'];
    if (weeklyRaw is List) {
      for (var d = 0; d < weeklyRaw.length && d < 5; d++) {
        final dayEntry = weeklyRaw[d];
        final periods = dayEntry is List
            ? dayEntry
            : (dayEntry is Map ? dayEntry['periods'] : null);
        if (periods is List) {
          for (var pIdx = 0; pIdx < periods.length; pIdx++) {
            final cell = periods[pIdx];
            if (cell is Map) {
              final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
              final periodNum =
                  (mapped['period'] as num?)?.toInt() ?? (pIdx + 1);
              if (periodNum >= 1 && periodNum <= 7) {
                grid[d][periodNum - 1] = mapped;
              }
            }
          }
        }
      }
      return grid;
    }

    // Shape B: `schedule` Map keyed by day index ('0'..'4' or '월'..'금')
    final sched = raw['schedule'];
    if (sched is Map) {
      for (var d = 0; d < 5; d++) {
        final dayList = sched['$d'] ?? sched[d] ?? sched[_dayLabels[d]];
        if (dayList is List) {
          for (var pIdx = 0; pIdx < dayList.length; pIdx++) {
            final cell = dayList[pIdx];
            if (cell is Map) {
              final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
              final periodNum =
                  (mapped['period'] as num?)?.toInt() ?? (pIdx + 1);
              if (periodNum >= 1 && periodNum <= 7) {
                grid[d][periodNum - 1] = mapped;
              }
            }
          }
        }
      }
      return grid;
    }

    // Shape C: flat `periods` list for today only
    final todayIdx = (_now.weekday - 1).clamp(0, 4);
    final periods = raw['periods'] ?? raw['today'];
    if (periods is List) {
      for (var i = 0; i < periods.length; i++) {
        final cell = periods[i];
        if (cell is Map) {
          final mapped = cell.map((k, v) => MapEntry(k.toString(), v));
          final periodNum = (mapped['period'] as num?)?.toInt() ?? (i + 1);
          if (periodNum >= 1 && periodNum <= 7) {
            grid[todayIdx][periodNum - 1] = mapped;
          }
        }
      }
    }

    return grid;
  }

  List<String> _extractAvailableTeachers(Object? raw) {
    final names = <String>{};
    if (_selectedTeacherShortName.isNotEmpty) {
      names.add(_selectedTeacherShortName);
    }
    if (widget.manager.teacherName.trim().isNotEmpty) {
      names.add(_deriveShortName(widget.manager.teacherName));
    }
    if (raw is Map) {
      final list = raw['teachers'] ?? raw['teacherList'];
      if (list is List) {
        for (final item in list) {
          final s = item?.toString().trim() ?? '';
          if (s.isNotEmpty) names.add(s);
        }
      }
    }
    return names.toList();
  }

  List<Map<String, dynamic>> _extractDriveFilesForFolder(
    Object? cloudDriveFiles,
    String folder,
  ) {
    if (cloudDriveFiles is Map) {
      final list = cloudDriveFiles[folder];
      if (list is List) {
        return list
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
      }
    }
    if (cloudDriveFiles is List) {
      return cloudDriveFiles
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    }
    return const [];
  }

  // ─────────────────────────────────────────────────────────────
  // Actions & Dialogs
  // ─────────────────────────────────────────────────────────────

  Future<void> _showTeacherSelectorDialog(List<String> candidates) async {
    final ctrl = TextEditingController(text: _selectedTeacherShortName);
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardDark,
        title: const Text(
          '컴시간 교사 이름 선택',
          style: TextStyle(
            color: BodockColors.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                style: const TextStyle(color: BodockColors.textPrimary),
                decoration: InputDecoration(
                  hintText: '컴시간 약칭 입력 (예: 김철, 박영)',
                  hintStyle:
                      const TextStyle(color: BodockColors.textSecondary),
                  filled: true,
                  fillColor: _bgDark,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
              ),
              if (candidates.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  '등록된 교사 목록',
                  style: TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: candidates.take(24).map((name) {
                    return ActionChip(
                      backgroundColor: _surfaceDark,
                      side: const BorderSide(color: BodockColors.border),
                      label: Text(
                        name,
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 12,
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(name),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소',
                style: TextStyle(color: BodockColors.textSecondary)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: _cyan,
              foregroundColor: Colors.black,
            ),
            child: const Text('적용', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      _selectedTeacherShortName = picked;
      _teacherShortNameCtrl.text = picked;
    });
    await _loadTeacherTimetable(teacherName: picked);
    if (mounted) _toast('교사 시간표 필터를 "$picked" 선생님으로 변경했습니다.', _cyan);
  }

  Future<void> _lookupSchoolId() async {
    final id = _schoolIdCtrl.text.trim();
    if (id.isEmpty) {
      setState(() => _schoolStatusMessage = '학교 ID를 입력해 주세요.');
      return;
    }
    setState(() {
      _lookingUpSchool = true;
      _schoolStatusMessage = 'Boardest Control & NEIS 학교 정보 조회 중...';
    });
    final result = await widget.manager.lookupSchoolById(id);
    if (!mounted) return;
    setState(() {
      _lookingUpSchool = false;
      if (result.found) {
        _schoolNameCtrl.text = result.schoolName;
        _atptCodeCtrl.text = result.atptCode;
        _sdSchulCodeCtrl.text = result.sdSchulCode;
        if (result.comciganCode > 0) {
          _comciganCodeCtrl.text = '${result.comciganCode}';
        }
        final ts = result.timeSettings;
        if (ts['firstPeriodStart'] != null) {
          _firstStartCtrl.text = ts['firstPeriodStart'].toString();
        }
        if (ts['lessonDuration'] != null) {
          _lessonMinCtrl.text = ts['lessonDuration'].toString();
        }
        if (ts['breakDuration'] != null) {
          _breakMinCtrl.text = ts['breakDuration'].toString();
        }
        if (ts['lunchDuration'] != null) {
          _lunchMinCtrl.text = ts['lunchDuration'].toString();
        }
        if (ts['lunchAfterPeriod'] is num) {
          _lunchAfterPeriod = (ts['lunchAfterPeriod'] as num).toInt();
        }
        _schoolStatusMessage =
            '검증 완료: ${result.schoolName} (NEIS ${result.atptCode}/${result.sdSchulCode}, 컴시간 ${result.comciganCode})';
      } else {
        _schoolStatusMessage = result.error ?? '학교 정보를 찾을 수 없습니다.';
      }
    });
    _toast(
      result.found
          ? '${result.schoolName} 학교 정보가 자동 연동되었습니다.'
          : (result.error ?? '학교 조회 실패'),
      result.found ? _green : _orange,
    );
  }

  Future<void> _saveSchoolProfile() async {
    setState(() => _savingSchoolConfig = true);
    try {
      final lessonDur = int.tryParse(_lessonMinCtrl.text.trim()) ?? 45;
      final breakDur = int.tryParse(_breakMinCtrl.text.trim()) ?? 10;
      final lunchDur = int.tryParse(_lunchMinCtrl.text.trim()) ?? 60;
      final firstStart = _firstStartCtrl.text.trim().isNotEmpty
          ? _firstStartCtrl.text.trim()
          : '08:50';
      final comciganCode = int.tryParse(_comciganCodeCtrl.text.trim()) ?? 0;
      final shortName = _teacherShortNameCtrl.text.trim().isNotEmpty
          ? _teacherShortNameCtrl.text.trim()
          : _deriveShortName(_teacherNameCtrl.text.trim());

      await widget.manager.syscalls.ipcCall('sys-school', 'setProfile', {
        'schoolId': _schoolIdCtrl.text.trim().toLowerCase(),
        'schoolName': _schoolNameCtrl.text.trim(),
        'comciganCode': comciganCode,
        'atptCode': _atptCodeCtrl.text.trim(),
        'sdSchulCode': _sdSchulCodeCtrl.text.trim(),
        'grade': _cfgGrade,
        'classNo': _cfgClassNo,
        'cafeteriaNumber': _cfgCafeteria,
        'teacherName': _teacherNameCtrl.text.trim(),
        'teacherShortName': shortName,
        'timeSettings': {
          'firstPeriodStart': firstStart,
          'lessonDuration': lessonDur.clamp(25, 70),
          'breakDuration': breakDur.clamp(5, 30),
          'lunchDuration': lunchDur.clamp(30, 90),
          'lunchAfterPeriod': _lunchAfterPeriod,
        },
      });
      await widget.manager.syscalls.kvSet('sys-school', 'teacher_meta_v1', {
        'teacherShortName': shortName,
        'cafeteriaNumber': _cfgCafeteria,
      });

      if (!mounted) return;
      setState(() {
        _selectedTeacherShortName = shortName;
        _schoolStatusMessage =
            '저장 및 검증 완료: ${_schoolNameCtrl.text.trim()} · $_cfgGrade-$_cfgClassNo반 · $_cfgCafeteria급식실 · 교사 ${_teacherNameCtrl.text.trim()}($shortName)';
      });
      await widget.manager.refreshSchoolWidgets();
      await _loadTeacherTimetable(teacherName: shortName);
      if (mounted) _toast('sys-school 프로필이 저장되고 검증되었습니다.', _green);
    } catch (e) {
      if (mounted) {
        setState(() => _schoolStatusMessage = '저장 오류: $e');
        _toast('학교 프로필 저장 실패: $e', BodockColors.danger);
      }
    } finally {
      if (mounted) setState(() => _savingSchoolConfig = false);
    }
  }

  Future<void> _refreshNeisAndComcigan() async {
    setState(() => _refreshingSchoolData = true);
    try {
      await widget.manager.refreshSchoolWidgets();
      await _loadTeacherTimetable();
      await _loadHomeroomTimetable();
      if (mounted) _toast('NEIS 급식 및 컴시간 시간표가 최신 데이터로 갱신되었습니다.', _cyan);
    } catch (e) {
      if (mounted) _toast('새로고침 오류: $e', _orange);
    } finally {
      if (mounted) setState(() => _refreshingSchoolData = false);
    }
  }

  Future<void> _openDriveFile(Map<String, dynamic> file) async {
    final id = _str(file['id']).isNotEmpty ? _str(file['id']) : _str(file['name']);
    setState(() => _openingFileId = id);
    try {
      await widget.manager.openCloudFile(file);
      if (mounted) _toast('${_str(file['name'])} 열기 완료', _cyan);
    } catch (e) {
      if (mounted) _toast('파일 열기 오류: $e', BodockColors.danger);
    } finally {
      if (mounted) setState(() => _openingFileId = null);
    }
  }

  void _toast(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          text,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w800,
          ),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Main Responsive Shell (`>= 840px` Sidebar / `< 840px` Top Bar)
  // ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final m = widget.manager;
        return Container(
          color: _bgDark,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final useSidebar = constraints.maxWidth >= 840;
              if (useSidebar) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSidebar(m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildWorkspaceTopBar(m),
                          Expanded(child: _buildActiveTabContent(m)),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildCompactMobileHeader(m),
                  _buildHorizontalTabBar(),
                  Expanded(child: _buildActiveTabContent(m)),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSidebar(BodockModuleManager m) {
    final school = m.schoolName.isNotEmpty ? m.schoolName : 'Bo-dock 스마트 스쿨';
    final teacher = m.teacherName.isNotEmpty ? m.teacherName : '교사 워크스페이스';

    return Container(
      width: 224,
      decoration: const BoxDecoration(
        color: _surfaceDark,
        border: Border(right: BorderSide(color: BodockColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
            child: Row(
              children: [
                const BodockPluginLogo(moduleId: 'mod-teacher', size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'TeacherDock',
                        style: TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        school,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: BodockColors.border),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              itemCount: _tabs.length,
              itemBuilder: (context, i) {
                final tab = _tabs[i];
                final active = _activeTab == i;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: active
                        ? tab.accent.withValues(alpha: 0.16)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () => setState(() => _activeTab = i),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: active
                                ? tab.accent.withValues(alpha: 0.5)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              tab.icon,
                              size: 18,
                              color: active
                                  ? tab.accent
                                  : BodockColors.textSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tab.label,
                                style: TextStyle(
                                  color: active
                                      ? BodockColors.textPrimary
                                      : BodockColors.textSecondary,
                                  fontSize: 13.5,
                                  fontWeight: active
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          // Sidebar footer status
          Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _cardDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BodockColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: m.isTeacherSignedIn ? _green : _orange,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        teacher,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '담임 ${m.grade}-${m.classNo}반 · 온라인 ${_onlineRooms.length}교실',
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceTopBar(BodockModuleManager m) {
    final tab = _tabs[_activeTab];
    final currentPeriod = _computeCurrentPeriod();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: const BoxDecoration(
        color: _surfaceDark,
        border: Border(bottom: BorderSide(color: BodockColors.border)),
      ),
      child: Row(
        children: [
          Icon(tab.icon, color: tab.accent, size: 20),
          const SizedBox(width: 10),
          Text(
            tab.label,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
          const Spacer(),
          if (currentPeriod > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _cyan.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _cyan.withValues(alpha: 0.45)),
              ),
              child: Text(
                '현재 $currentPeriod교시 진행 중',
                style: const TextStyle(
                  color: _cyan,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          const SizedBox(width: 10),
          Text(
            '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}',
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactMobileHeader(BodockModuleManager m) {
    final school = m.schoolName.isNotEmpty ? m.schoolName : 'Bo-dock 스마트 스쿨';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      color: _surfaceDark,
      child: Row(
        children: [
          const BodockPluginLogo(moduleId: 'mod-teacher', size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'TeacherDock',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  '$school · ${m.grade}-${m.classNo}반',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}',
            style: const TextStyle(
              color: _cyan,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontalTabBar() {
    return Container(
      decoration: const BoxDecoration(
        color: _surfaceDark,
        border: Border(bottom: BorderSide(color: BodockColors.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: List.generate(_tabs.length, (i) {
            final tab = _tabs[i];
            final active = _activeTab == i;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InkWell(
                onTap: () => setState(() => _activeTab = i),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: active
                        ? tab.accent.withValues(alpha: 0.2)
                        : _cardDark,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: active ? tab.accent : BodockColors.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        tab.icon,
                        size: 16,
                        color:
                            active ? tab.accent : BodockColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        tab.shortLabel,
                        style: TextStyle(
                          color: active
                              ? BodockColors.textPrimary
                              : BodockColors.textSecondary,
                          fontSize: 12.5,
                          fontWeight:
                              active ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _buildActiveTabContent(BodockModuleManager m) {
    switch (_activeTab) {
      case 0:
        return _buildDashboardTab(m);
      case 1:
        return _buildWeeklyTimetableTab(m);
      case 2:
        return BodockMealCallTeacherView(manager: m, embedded: true);
      case 3:
        return BodockMsgDockTeacherView(manager: m, embedded: true);
      case 4:
        return BodockAssessmentTeacherView(manager: m, embedded: true);
      case 5:
        return _buildDriveAndTextbookTab(m);
      case 6:
        return _buildSchoolManagementTab(m);
      case 7:
        return BodockTimetableAdjustmentPanel(manager: m, embedded: true);
      case 8:
        return BodockTextbookPhotoLookupPanel(manager: m, embedded: true);
      case 9:
        return BodockSpecialRoomPanel(manager: m, embedded: true);
      default:
        return _buildDashboardTab(m);
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Tab 0: 대시보드 (Dashboard)
  // ─────────────────────────────────────────────────────────────

  Widget _buildDashboardTab(BodockModuleManager m) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildQuickClassroomActionStrip(m),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 780;
              final timetableCard = _buildTodayTeacherTimetableCard(m);
              final otpCard = _buildLiveSteganoOtpCard(m);
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: timetableCard),
                    const SizedBox(width: 16),
                    Expanded(flex: 5, child: otpCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  timetableCard,
                  const SizedBox(height: 16),
                  otpCard,
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          _buildDriveAndOnlineStatusCard(m),
        ],
      ),
    );
  }

  Widget _buildQuickClassroomActionStrip(BodockModuleManager m) {
    final actions = [
      (
        label: '급식 호출',
        icon: Icons.campaign_rounded,
        color: BodockColors.orange,
        onTap: () => setState(() => _activeTab = 2),
      ),
      (
        label: '교실 쪽지',
        icon: Icons.mark_chat_unread_rounded,
        color: _primary,
        onTap: () => setState(() => _activeTab = 3),
      ),
      (
        label: '수행평가',
        icon: Icons.assignment_turned_in_rounded,
        color: BodockColors.pink,
        onTap: () => setState(() => _activeTab = 4),
      ),
      (
        label: '판서 (PenDock)',
        icon: Icons.draw_rounded,
        color: _green,
        onTap: () => m.syscalls.openModule('mod-pendock', {}),
      ),
      (
        label: '파일 (FilesDock)',
        icon: Icons.folder_open_rounded,
        color: _cyan,
        onTap: () => m.syscalls.openModule('mod-filesdock', {}),
      ),
      (
        label: '클라우드 (CloudDock)',
        icon: Icons.cloud_done_rounded,
        color: _indigo,
        onTap: () => m.syscalls.openModule('mod-cloud', {}),
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: actions.map((a) {
          return Material(
            color: _cardDark,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: a.onTap,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: a.color.withValues(alpha: 0.35)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(a.icon, color: a.color, size: 17),
                    const SizedBox(width: 8),
                    Text(
                      a.label,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTodayTeacherTimetableCard(BodockModuleManager m) {
    final raw = m.cachedTeacherTimetable;
    final grid = _extractWeeklyGrid(raw, isHomeroom: false);
    final todayIdx = (_now.weekday - 1).clamp(0, 4);
    final todayPeriods = grid[todayIdx];
    final currentPeriod = _computeCurrentPeriod();
    final teachers = _extractAvailableTeachers(raw);
    final activeTeacherLabel = _selectedTeacherShortName.isNotEmpty
        ? _selectedTeacherShortName
        : (m.teacherName.isNotEmpty ? m.teacherName : '교사 선택');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _indigo.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.today_rounded, color: _indigo, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '오늘의 교사 개인 시간표 (${_dayLabels[todayIdx]}요일)',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              ActionChip(
                backgroundColor: _cardDark,
                side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                avatar: const Icon(Icons.person_search_rounded,
                    color: _cyan, size: 15),
                label: Text(
                  activeTeacherLabel,
                  style: const TextStyle(
                    color: _cyan,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: () => _showTeacherSelectorDialog(teachers),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '교사 시간표 새로고침',
                onPressed: _loadingTeacherTimetable
                    ? null
                    : () => _loadTeacherTimetable(),
                icon: _loadingTeacherTimetable
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: _cyan),
                      )
                    : const Icon(Icons.refresh_rounded, color: _cyan, size: 19),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Column(
            children: List.generate(7, (idx) {
              final period = idx + 1;
              final cell = todayPeriods[idx];
              final isCurrent = currentPeriod == period;
              final grade = cell?['grade']?.toString() ?? '';
              final classNum =
                  (cell?['classNum'] ?? cell?['classNo'])?.toString() ?? '';
              final subject = _str(cell?['subject']);
              final hasClass = subject.isNotEmpty ||
                  (grade.isNotEmpty && classNum.isNotEmpty);

              return Container(
                margin: const EdgeInsets.only(bottom: 7),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? _cyan.withValues(alpha: 0.14)
                      : _cardDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isCurrent ? _cyan : BodockColors.border,
                    width: isCurrent ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 56,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? _cyan
                            : _elevatedDark,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$period교시',
                        style: TextStyle(
                          color: isCurrent
                              ? Colors.black
                              : BodockColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (hasClass) ...[
                      if (grade.isNotEmpty && classNum.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: _indigo.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '$grade-$classNum반',
                            style: const TextStyle(
                              color: _indigo,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          subject.isNotEmpty ? subject : '수업',
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ] else
                      const Expanded(
                        child: Text(
                          '공강 · 수업 없음',
                          style: TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    if (isCurrent)
                      const Text(
                        'NOW',
                        style: TextStyle(
                          color: _cyan,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveSteganoOtpCard(BodockModuleManager m) {
    final otp = _resolveLiveOtp(m);
    final remainingSec = 60 - _now.second;
    final progress = remainingSec / 60.0;
    final ringColor = remainingSec <= 10 ? BodockColors.danger : _cyan;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _cyan.withValues(alpha: 0.38)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.vpn_key_rounded, color: _cyan, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '실시간 60초 Stegano OTP',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              SizedBox(
                width: 34,
                height: 34,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 3.2,
                      backgroundColor: _cardDark,
                      valueColor: AlwaysStoppedAnimation<Color>(ringColor),
                    ),
                    Text(
                      '$remainingSec',
                      style: TextStyle(
                        color: ringColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 14),
            decoration: BoxDecoration(
              color: _bgDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _cyan.withValues(alpha: 0.28)),
            ),
            child: Column(
              children: [
                Text(
                  _formatOtpSpaced(otp),
                  style: const TextStyle(
                    color: _cyan,
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    fontFamily: 'monospace',
                    letterSpacing: 6,
                  ),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: _cardDark,
                    valueColor: AlwaysStoppedAnimation<Color>(ringColor),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '교실 CloudDock 위젯에 입력 시 즉시 Drive 연동 · $remainingSec초 후 자동 갱신',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: otp));
                    _toast('Stegano OTP ($otp)가 클립보드에 복사되었습니다.', _cyan);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _cyan,
                    side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text(
                    'OTP 복사',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    await m.ensureCloudSessionStarted();
                    await m.syscalls.openModule('mod-cloud', {});
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: _primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                  label: const Text(
                    'QR 패스키 연결',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDriveAndOnlineStatusCard(BodockModuleManager m) {
    final signedIn = m.isTeacherSignedIn;
    final email = m.teacherEmail.isNotEmpty ? m.teacherEmail : '미연결';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: BodockColors.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 680;
          final driveSection = Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: (signedIn ? _green : _orange).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  signedIn
                      ? Icons.cloud_done_rounded
                      : Icons.cloud_off_rounded,
                  color: signedIn ? _green : _orange,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      signedIn ? 'Google Drive OAuth 연결됨' : 'Google Drive 미연결',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      email,
                      style: const TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (!signedIn)
                OutlinedButton(
                  onPressed: () async {
                    final res = await m.startTeacherGoogleLogin();
                    if (mounted) {
                      _toast(
                        res.success
                            ? 'Google Drive 교사 계정이 연결되었습니다.'
                            : (res.error ?? 'Google 로그인 실패'),
                        res.success ? _green : _orange,
                      );
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _cyan,
                    side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                  ),
                  child: const Text('Google 로그인'),
                ),
            ],
          );

          final onlineSection = Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: _cyan.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.sensors_rounded, color: _cyan),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '온라인 교실 ${_onlineRooms.length}개 활성',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'RTDB 24h Zero-Waste 교실 모니터',
                      style: TextStyle(
                        color: BodockColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _loadingRooms ? null : _refreshOnlineClassrooms,
                tooltip: '온라인 교실 새로고침',
                icon: _loadingRooms
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: _cyan),
                      )
                    : const Icon(Icons.refresh_rounded, color: _cyan),
              ),
            ],
          );

          if (wide) {
            return Row(
              children: [
                Expanded(child: driveSection),
                Container(
                  width: 1,
                  height: 44,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  color: BodockColors.border,
                ),
                Expanded(child: onlineSection),
              ],
            );
          }
          return Column(
            children: [
              driveSection,
              const Divider(height: 24, color: BodockColors.border),
              onlineSection,
            ],
          );
        },
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Tab 1: 교사 시간표 (Weekly Timetable — Mon–Fri × 1–7교시)
  // ─────────────────────────────────────────────────────────────

  Widget _buildWeeklyTimetableTab(BodockModuleManager m) {
    final raw = _showHomeroomTimetable
        ? (_homeroomTimetable ?? m.cachedTodayTimetable)
        : m.cachedTeacherTimetable;
    final grid = _extractWeeklyGrid(raw, isHomeroom: _showHomeroomTimetable);
    final teachers = _extractAvailableTeachers(m.cachedTeacherTimetable);
    final todayIdx = _now.weekday <= 5 ? _now.weekday - 1 : -1;
    final currentPeriod = _computeCurrentPeriod();
    final isLoading = _showHomeroomTimetable
        ? _loadingHomeroomTimetable
        : _loadingTeacherTimetable;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: BodockColors.border),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      selected: !_showHomeroomTimetable,
                      onSelected: (_) =>
                          setState(() => _showHomeroomTimetable = false),
                      backgroundColor: _cardDark,
                      selectedColor: _indigo.withValues(alpha: 0.25),
                      side: BorderSide(
                        color: !_showHomeroomTimetable
                            ? _indigo
                            : BodockColors.border,
                      ),
                      label: Text(
                        '내 수업 시간표',
                        style: TextStyle(
                          color: !_showHomeroomTimetable
                              ? BodockColors.textPrimary
                              : BodockColors.textSecondary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    ChoiceChip(
                      selected: _showHomeroomTimetable,
                      onSelected: (_) {
                        setState(() => _showHomeroomTimetable = true);
                        _loadHomeroomTimetable();
                      },
                      backgroundColor: _cardDark,
                      selectedColor: _cyan.withValues(alpha: 0.22),
                      side: BorderSide(
                        color: _showHomeroomTimetable
                            ? _cyan
                            : BodockColors.border,
                      ),
                      label: Text(
                        '담임 학급 시간표 (${m.grade}-${m.classNo}반)',
                        style: TextStyle(
                          color: _showHomeroomTimetable
                              ? _cyan
                              : BodockColors.textSecondary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_showHomeroomTimetable)
                      ActionChip(
                        backgroundColor: _cardDark,
                        side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                        avatar: const Icon(Icons.filter_alt_rounded,
                            color: _cyan, size: 15),
                        label: Text(
                          _selectedTeacherShortName.isNotEmpty
                              ? '컴시간 교사: $_selectedTeacherShortName'
                              : '컴시간 교사 선택',
                          style: const TextStyle(
                            color: _cyan,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        onPressed: () => _showTeacherSelectorDialog(teachers),
                      ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: '시간표 새로고침',
                      onPressed: isLoading
                          ? null
                          : () => _showHomeroomTimetable
                              ? _loadHomeroomTimetable()
                              : _loadTeacherTimetable(),
                      icon: isLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: _cyan),
                            )
                          : const Icon(Icons.refresh_rounded, color: _cyan),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BodockColors.border),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 640),
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FixedColumnWidth(68),
                    1: FlexColumnWidth(),
                    2: FlexColumnWidth(),
                    3: FlexColumnWidth(),
                    4: FlexColumnWidth(),
                    5: FlexColumnWidth(),
                  },
                  border: TableBorder.all(
                    color: BodockColors.border.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  children: [
                    // Header row (교시 + 월~금)
                    TableRow(
                      decoration: const BoxDecoration(color: _cardDark),
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            '교시',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        for (var d = 0; d < 5; d++)
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            color: d == todayIdx
                                ? _cyan.withValues(alpha: 0.14)
                                : Colors.transparent,
                            child: Text(
                              d == todayIdx
                                  ? '${_dayLabels[d]} (오늘)'
                                  : _dayLabels[d],
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: d == todayIdx
                                    ? _cyan
                                    : BodockColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                      ],
                    ),
                    // 1..7교시 rows
                    for (var p = 0; p < 7; p++)
                      TableRow(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            color: (p + 1) == currentPeriod
                                ? _cyan.withValues(alpha: 0.12)
                                : _bgDark,
                            child: Text(
                              '${p + 1}교시',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: (p + 1) == currentPeriod
                                    ? _cyan
                                    : BodockColors.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          for (var d = 0; d < 5; d++)
                            _buildTimetableGridCell(
                              cell: grid[d][p],
                              isToday: d == todayIdx,
                              isNow:
                                  d == todayIdx && (p + 1) == currentPeriod,
                              isHomeroom: _showHomeroomTimetable,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimetableGridCell({
    required Map<String, dynamic>? cell,
    required bool isToday,
    required bool isNow,
    required bool isHomeroom,
  }) {
    final grade = cell?['grade']?.toString() ?? '';
    final classNum = (cell?['classNum'] ?? cell?['classNo'])?.toString() ?? '';
    final subject = _str(cell?['subject']);
    final teacher = _str(cell?['teacher']);
    final hasData =
        subject.isNotEmpty || (grade.isNotEmpty && classNum.isNotEmpty);

    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: isNow
          ? _cyan.withValues(alpha: 0.2)
          : (isToday ? _primary.withValues(alpha: 0.06) : Colors.transparent),
      alignment: Alignment.center,
      child: !hasData
          ? const Text(
              '-',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12),
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!isHomeroom && grade.isNotEmpty && classNum.isNotEmpty)
                  Text(
                    '$grade-$classNum',
                    style: TextStyle(
                      color: isNow ? _cyan : _indigo,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                Text(
                  subject.isNotEmpty ? subject : '수업',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (isHomeroom && teacher.isNotEmpty)
                  Text(
                    teacher,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 10.5,
                    ),
                  ),
              ],
            ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Tab 5: 자료 · 교과서 (Drive & TBP)
  // ─────────────────────────────────────────────────────────────

  Widget _buildDriveAndTextbookTab(BodockModuleManager m) {
    final folders = const [
      (id: 'bst-save', label: 'bst-save 수업 교안', icon: Icons.folder_special_rounded, color: _cyan),
      (id: 'bst-pen', label: 'bst-pen 학급 판서', icon: Icons.draw_rounded, color: _indigo),
      (id: 'bst-textbookpro', label: 'bst-textbookpro 교과서', icon: Icons.menu_book_rounded, color: _orange),
    ];
    final files = _extractDriveFilesForFolder(m.cloudDriveFiles, _driveFolder);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Quick Dock Launchers
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: () => m.syscalls.openModule('mod-filesdock', {}),
                style: FilledButton.styleFrom(
                  backgroundColor: _primary,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('FilesDock 열기',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              FilledButton.icon(
                onPressed: () => m.syscalls.openModule('mod-pendock', {}),
                style: FilledButton.styleFrom(
                  backgroundColor: _green,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(Icons.draw_rounded, size: 18),
                label: const Text('PenDock 열기',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              OutlinedButton.icon(
                onPressed: () => m.syscalls.openModule('mod-cloud', {}),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _cyan,
                  side: BorderSide(color: _cyan.withValues(alpha: 0.55)),
                ),
                icon: const Icon(Icons.cloud_done_rounded, size: 18),
                label: const Text('CloudDock 열기',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Folder selector + refresh
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BodockColors.border),
            ),
            child: Row(
              children: [
                ...folders.map((f) {
                  final active = _driveFolder == f.id;
                  return Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() => _driveFolder = f.id);
                        m.selectCloudFolder(f.id);
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: active
                              ? f.color.withValues(alpha: 0.18)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: active
                                ? f.color.withValues(alpha: 0.55)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(f.icon,
                                size: 16,
                                color: active
                                    ? f.color
                                    : BodockColors.textSecondary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                f.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: active
                                      ? BodockColors.textPrimary
                                      : BodockColors.textSecondary,
                                  fontSize: 12,
                                  fontWeight: active
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
                IconButton(
                  tooltip: '폴더 새로고침',
                  onPressed: m.cloudLoadingFiles
                      ? null
                      : () => m.refreshCloudDriveFiles(folder: _driveFolder),
                  icon: m.cloudLoadingFiles
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _cyan),
                        )
                      : const Icon(Icons.refresh_rounded, color: _cyan),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (files.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: _surfaceDark,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: BodockColors.border),
              ),
              child: Column(
                children: [
                  const Icon(Icons.folder_open_rounded,
                      color: BodockColors.textSecondary, size: 36),
                  const SizedBox(height: 8),
                  Text(
                    '$_driveFolder 폴더에 불러온 파일이 없습니다.',
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () =>
                        m.refreshCloudDriveFiles(folder: _driveFolder),
                    icon: const Icon(Icons.sync_rounded, size: 16),
                    label: const Text('Google Drive 동기화'),
                  ),
                ],
              ),
            )
          else
            ...files.map((file) {
              final name = _str(file['name']).isNotEmpty
                  ? _str(file['name'])
                  : '이름 없는 파일';
              final id = _str(file['id']).isNotEmpty ? _str(file['id']) : name;
              final opening = _openingFileId == id;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: _cardDark,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: BodockColors.border),
                ),
                child: ListTile(
                  leading: Icon(
                    name.toLowerCase().endsWith('.tbp')
                        ? Icons.menu_book_rounded
                        : Icons.description_rounded,
                    color: name.toLowerCase().endsWith('.tbp') ? _orange : _cyan,
                  ),
                  title: Text(
                    name,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    _str(file['mimeType']).isNotEmpty
                        ? _str(file['mimeType'])
                        : _driveFolder,
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                  trailing: opening
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _cyan),
                        )
                      : FilledButton.tonalIcon(
                          onPressed: () => _openDriveFile(file),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('열기'),
                        ),
                  onTap: opening ? null : () => _openDriveFile(file),
                ),
              );
            }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Tab 6: 학교 관리 (`sys-school`)
  // ─────────────────────────────────────────────────────────────

  Widget _buildSchoolManagementTab(BodockModuleManager m) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _primary.withValues(alpha: 0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const BodockPluginLogo(moduleId: 'sys-school', size: 36),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'sys-school 학교 · 교사 프로필 편집기',
                            style: TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '학교 ID, NEIS/컴시간 코드, 담임 학급, 급식실, 교사명·약칭 및 시정표를 통합 관리합니다.',
                            style: TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          _refreshingSchoolData ? null : _refreshNeisAndComcigan,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _cyan,
                        side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                      ),
                      icon: _refreshingSchoolData
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: _cyan),
                            )
                          : const Icon(Icons.sync_rounded, size: 16),
                      label: const Text('NEIS · 컴시간 갱신'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _labeledField(
                        '학교 ID (Boardest Control)',
                        _schoolIdCtrl,
                        hint: '예: seoul-high',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: FilledButton.icon(
                        onPressed: _lookingUpSchool ? null : _lookupSchoolId,
                        style: FilledButton.styleFrom(
                          backgroundColor: _primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 13),
                        ),
                        icon: _lookingUpSchool
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.search_rounded, size: 18),
                        label: const Text('학교 조회',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 240,
                      child: _labeledField('학교명 (schoolName)', _schoolNameCtrl),
                    ),
                    SizedBox(
                      width: 140,
                      child: _labeledField('컴시간 코드', _comciganCodeCtrl),
                    ),
                    SizedBox(
                      width: 140,
                      child: _labeledField('NEIS 교육청(ATPT)', _atptCodeCtrl),
                    ),
                    SizedBox(
                      width: 160,
                      child: _labeledField('NEIS 학교코드', _sdSchulCodeCtrl),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 200,
                      child: _labeledField(
                        '교사 표시 이름 (teacherName)',
                        _teacherNameCtrl,
                        hint: '예: 김지호 선생님',
                      ),
                    ),
                    SizedBox(
                      width: 180,
                      child: _labeledField(
                        '컴시간 교사 약칭',
                        _teacherShortNameCtrl,
                        hint: '예: 김지호 / 김지',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _stepperPill(
                      label: '담임 학년',
                      value: '$_cfgGrade학년',
                      onDec: _cfgGrade > 1
                          ? () => setState(() => _cfgGrade--)
                          : null,
                      onInc: _cfgGrade < 6
                          ? () => setState(() => _cfgGrade++)
                          : null,
                    ),
                    _stepperPill(
                      label: '담임 반',
                      value: '$_cfgClassNo반',
                      onDec: _cfgClassNo > 1
                          ? () => setState(() => _cfgClassNo--)
                          : null,
                      onInc: _cfgClassNo < 20
                          ? () => setState(() => _cfgClassNo++)
                          : null,
                    ),
                    _stepperPill(
                      label: '소속 급식실',
                      value: '$_cfgCafeteria급식실',
                      onDec: _cfgCafeteria > 1
                          ? () => setState(() => _cfgCafeteria--)
                          : null,
                      onInc: _cfgCafeteria < 3
                          ? () => setState(() => _cfgCafeteria++)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  '시정표(종소리) 설정',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 140,
                      child: _labeledField('1교시 시작', _firstStartCtrl),
                    ),
                    SizedBox(
                      width: 110,
                      child: _labeledField('수업(분)', _lessonMinCtrl),
                    ),
                    SizedBox(
                      width: 110,
                      child: _labeledField('쉬는시간(분)', _breakMinCtrl),
                    ),
                    SizedBox(
                      width: 110,
                      child: _labeledField('점심(분)', _lunchMinCtrl),
                    ),
                    _stepperPill(
                      label: '점심 시작',
                      value: '$_lunchAfterPeriod교시 후',
                      onDec: _lunchAfterPeriod > 3
                          ? () => setState(() => _lunchAfterPeriod--)
                          : null,
                      onInc: _lunchAfterPeriod < 5
                          ? () => setState(() => _lunchAfterPeriod++)
                          : null,
                    ),
                  ],
                ),
                if (_schoolStatusMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _cardDark,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _green.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      _schoolStatusMessage!,
                      style: const TextStyle(
                        color: _green,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _savingSchoolConfig ? null : _saveSchoolProfile,
                  style: FilledButton.styleFrom(
                    backgroundColor: _cyan,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 22, vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _savingSchoolConfig
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.black),
                        )
                      : const Icon(Icons.verified_rounded, size: 18),
                  label: const Text(
                    'sys-school 프로필 저장 및 검증',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _labeledField(
    String label,
    TextEditingController ctrl, {
    String? hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: ctrl,
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: BodockColors.textSecondary),
            filled: true,
            fillColor: _bgDark,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: BodockColors.border),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stepperPill({
    required String label,
    required String value,
    VoidCallback? onDec,
    VoidCallback? onInc,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: onDec,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: _cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            value,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: onInc,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: _cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// StudentDock (`mod-student`) — Cleanly disabled (`준비 중 · 비활성화`).
class BoardestStudentView extends StatelessWidget {
  const BoardestStudentView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bgDark,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BodockPluginLogo(moduleId: 'mod-student', size: 54),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: _orange.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _orange.withValues(alpha: 0.5)),
                ),
                child: const Text(
                  '준비 중 · 비활성화',
                  style: TextStyle(
                    color: _orange,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'StudentDock 학생 포털은 현재 비활성화되어 있습니다.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Bo-dock v0.7.0.0 교실 전자칠판 모드 및 TeacherDock 교사 워크스페이스를 이용해 주세요.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
