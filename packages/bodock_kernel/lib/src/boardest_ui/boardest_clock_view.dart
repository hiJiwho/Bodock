import 'dart:async';
import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// Boardest Dark Slate / Emerald Glassmorphism Palette
const Color _kBgDark = BodockColors.background;
const Color _kPanelEmerald = BodockColors.surface;
const Color _kClockCardBg = BodockColors.card;
const Color _kLessonCardBg = BodockColors.elevated;
const Color _kTileEmerald = BodockColors.elevated;
const Color _kActiveEmerald = Color(0xFF1D3566);
const Color _kAccentCyan = BodockColors.cyan;
const Color _kAccentTeal = BodockColors.primary;
const Color _kAccentCoral = BodockColors.danger;
const Color _kAccentAmber = BodockColors.warning;

class _SchoolPeriodSlot {
  const _SchoolPeriodSlot({
    required this.period,
    required this.label,
    required this.startMinutes,
    required this.endMinutes,
    required this.isBreak,
  });

  final int? period;
  final String label;
  final int startMinutes;
  final int endMinutes;
  final bool isBreak;
}



/// Ported Boardest Giant Clock (`BstGiantClock`) + Lesson Info Card (`BstLessonInfoCard`)
/// + Interactive Countdown Timer & Stopwatch screen.
class BoardestClockView extends StatefulWidget {
  const BoardestClockView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestClockView> createState() => _BoardestClockViewState();
}

class _BoardestClockViewState extends State<BoardestClockView>
    with SingleTickerProviderStateMixin {
  late DateTime _now;
  Timer? _clockTimer;
  late final TabController _toolTabController;

  // Countdown timer state
  static const List<int> _presetMinutes = [1, 3, 5, 10, 15, 25];
  int _selectedPresetMinutes = 5;
  int _totalCountdownSeconds = 5 * 60;
  int _remainingCountdownSeconds = 5 * 60;
  bool _countdownRunning = false;
  bool _countdownFinished = false;
  Timer? _countdownTimer;

  // Stopwatch state
  int _stopwatchTenths = 0;
  bool _stopwatchRunning = false;
  Timer? _stopwatchTimer;
  final List<String> _laps = [];

  // Quick D-Day state
  static const String _dDayKvNamespace = 'boardest_clock';
  static const String _dDayKvKey = 'quick_dday';
  String _dDayTitle = '';
  DateTime? _dDayTargetDate;

  bool _useKst = true;

  DateTime _currentClockTime() =>
      _useKst ? DateTime.now().toUtc().add(const Duration(hours: 9)) : DateTime.now();

  @override
  void initState() {
    super.initState();
    _now = _currentClockTime();
    _toolTabController = TabController(length: 2, vsync: this);
    widget.manager.addListener(_onManagerChanged);
    if (widget.manager.cachedTodayTimetable == null) {
      unawaited(widget.manager.fetchTimetable());
    }
    unawaited(_loadDDay());
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _now = _currentClockTime();
        });
      }
    });
  }

  void _onManagerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    _stopwatchTimer?.cancel();
    _toolTabController.dispose();
    super.dispose();
  }

  Future<void> _loadDDay() async {
    try {
      final raw = await widget.manager.syscalls
          .kvGet(_dDayKvNamespace, _dDayKvKey);
      if (raw is Map) {
        final title = raw['title']?.toString().trim() ?? '';
        final dateStr = raw['date']?.toString().trim() ?? '';
        final parsed = dateStr.isNotEmpty ? DateTime.tryParse(dateStr) : null;
        if (mounted) {
          setState(() {
            _dDayTitle = title;
            _dDayTargetDate = parsed;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _saveDDay(String title, DateTime? targetDate) async {
    setState(() {
      _dDayTitle = title.trim();
      _dDayTargetDate = targetDate;
    });
    try {
      await widget.manager.syscalls.kvSet(_dDayKvNamespace, _dDayKvKey, {
        'title': _dDayTitle,
        'date': targetDate != null ? _formatYmd(targetDate) : '',
      });
    } catch (_) {}
  }

  String _formatYmd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String _dDayBadgeLabel() {
    final target = _dDayTargetDate;
    if (target == null) return 'D-Day 설정';
    final today = DateTime(_now.year, _now.month, _now.day);
    final goal = DateTime(target.year, target.month, target.day);
    final diff = goal.difference(today).inDays;
    final tag = diff == 0
        ? 'D-Day'
        : (diff > 0 ? 'D-$diff' : 'D+${diff.abs()}');
    return _dDayTitle.isNotEmpty ? '$_dDayTitle $tag' : tag;
  }

  Future<void> _showDDayEditDialog() async {
    final titleCtrl = TextEditingController(text: _dDayTitle);
    DateTime pickedDate =
        _dDayTargetDate ?? DateTime.now().add(const Duration(days: 14));

    final result = await showDialog<({String title, DateTime? date, bool cleared})>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: _kPanelEmerald,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.35)),
              ),
              title: const Row(
                children: [
                  Icon(Icons.edit_calendar_rounded, color: _kAccentAmber, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'D-Day 빠른 설정',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: '일정 이름 (예: 중간고사, 기말고사, 수능)',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                      filled: true,
                      fillColor: _kClockCardBg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: pickedDate,
                        firstDate: DateTime.now().subtract(const Duration(days: 365)),
                        lastDate: DateTime.now().add(const Duration(days: 1825)),
                      );
                      if (picked != null) {
                        setDialogState(() => pickedDate = picked);
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kAccentCyan,
                      side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                      '목표 날짜: ${_formatYmd(pickedDate)}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              actions: [
                if (_dDayTargetDate != null)
                  TextButton(
                    onPressed: () => Navigator.of(dialogCtx).pop(
                      (title: '', date: null, cleared: true),
                    ),
                    child: const Text(
                      '초기화',
                      style: TextStyle(color: _kAccentCoral),
                    ),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text(
                    '취소',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(
                    (title: titleCtrl.text.trim(), date: pickedDate, cleared: false),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kAccentCyan,
                    foregroundColor: _kBgDark,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    '저장',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    titleCtrl.dispose();

    if (result != null && mounted) {
      if (result.cleared) {
        await _saveDDay('', null);
      } else {
        await _saveDDay(result.title, result.date);
      }
    }
  }

  String _formatDate(DateTime d) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final wd = weekdays[d.weekday - 1];
    return '${d.month}월 ${d.day}일 ($wd)';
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
        if (p != null && p >= 1 && p <= 10 && mins != null) {
          result[p] = mins;
        }
      });
    } else if (raw is List) {
      for (var i = 0; i < raw.length && i < 10; i++) {
        final mins = _parseTimeToMinutes(raw[i]);
        if (mins != null) {
          result[i + 1] = mins;
        }
      }
    }
    return result;
  }

  List<_SchoolPeriodSlot> _buildDailySchedule(
    Map<int, ({String subject, String teacher})> livePeriods,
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
        (_parseInt(ts['lunchAfterPeriod']) ?? 4).clamp(1, 10);
    final customStarts = _parsePeriodStartTimes(ts['periodStartTimes']);
    final firstStart = customStarts[1] ??
        _parseTimeToMinutes(ts['firstPeriodStart']) ??
        (8 * 60 + 50);

    final morningStart = _parseTimeToMinutes(ts['morningAssemblyStart']);
    final morningEnd = _parseTimeToMinutes(ts['morningAssemblyEnd']);
    final afternoonStart = _parseTimeToMinutes(ts['afternoonAssemblyStart']);
    final afternoonEnd = _parseTimeToMinutes(ts['afternoonAssemblyEnd']);

    var periodCount = _parseInt(
          ts['maxPeriods'] ?? ts['periodCount'] ?? ts['totalPeriods'],
        ) ??
        7;
    for (final p in customStarts.keys) {
      if (p > periodCount) periodCount = p;
    }
    for (final p in livePeriods.keys) {
      if (p > periodCount) periodCount = p;
    }
    periodCount = periodCount.clamp(1, 10);

    // Compute exact start/end minutes for each period 1..periodCount
    final periodSlots = <_SchoolPeriodSlot>[];
    var cursor = firstStart;
    for (var p = 1; p <= periodCount; p++) {
      final pStart = customStarts[p] ?? cursor;
      final pEnd = pStart + lessonDur;
      periodSlots.add(
        _SchoolPeriodSlot(
          period: p,
          label: '$p교시',
          startMinutes: pStart,
          endMinutes: pEnd,
          isBreak: false,
        ),
      );
      cursor = pEnd + (p == lunchAfter ? lunchDur : breakDur);
    }

    final schedule = <_SchoolPeriodSlot>[];

    // Morning assembly (조회)
    if (morningStart != null &&
        morningEnd != null &&
        morningEnd > morningStart) {
      schedule.add(
        _SchoolPeriodSlot(
          period: null,
          label: '조회',
          startMinutes: morningStart,
          endMinutes: morningEnd,
          isBreak: true,
        ),
      );
      if (periodSlots.isNotEmpty && morningEnd < periodSlots.first.startMinutes) {
        schedule.add(
          _SchoolPeriodSlot(
            period: null,
            label: '수업 준비',
            startMinutes: morningEnd,
            endMinutes: periodSlots.first.startMinutes,
            isBreak: true,
          ),
        );
      }
    }

    // Interleave periods with breaks & lunch (with 10-minute lunch prep-break split)
    for (var i = 0; i < periodSlots.length; i++) {
      final current = periodSlots[i];
      schedule.add(current);
      if (i < periodSlots.length - 1) {
        final next = periodSlots[i + 1];
        final gap = next.startMinutes - current.endMinutes;
        if (gap > 0) {
          if (current.period == lunchAfter) {
            if (gap > 10) {
              final prepStart = next.startMinutes - 10;
              schedule.add(
                _SchoolPeriodSlot(
                  period: null,
                  label: '점심 시간',
                  startMinutes: current.endMinutes,
                  endMinutes: prepStart,
                  isBreak: true,
                ),
              );
              schedule.add(
                _SchoolPeriodSlot(
                  period: null,
                  label: '쉬는 시간',
                  startMinutes: prepStart,
                  endMinutes: next.startMinutes,
                  isBreak: true,
                ),
              );
            } else {
              schedule.add(
                _SchoolPeriodSlot(
                  period: null,
                  label: '점심 시간',
                  startMinutes: current.endMinutes,
                  endMinutes: next.startMinutes,
                  isBreak: true,
                ),
              );
            }
          } else {
            schedule.add(
              _SchoolPeriodSlot(
                period: null,
                label: '쉬는 시간',
                startMinutes: current.endMinutes,
                endMinutes: next.startMinutes,
                isBreak: true,
              ),
            );
          }
        }
      }
    }

    // Afternoon assembly (종례)
    if (afternoonStart != null &&
        afternoonEnd != null &&
        afternoonEnd > afternoonStart) {
      final lastEnd = periodSlots.isNotEmpty ? periodSlots.last.endMinutes : 0;
      if (lastEnd > 0 && afternoonStart > lastEnd) {
        schedule.add(
          _SchoolPeriodSlot(
            period: null,
            label: '종례 준비',
            startMinutes: lastEnd,
            endMinutes: afternoonStart,
            isBreak: true,
          ),
        );
      }
      schedule.add(
        _SchoolPeriodSlot(
          period: null,
          label: '종례',
          startMinutes: afternoonStart,
          endMinutes: afternoonEnd,
          isBreak: true,
        ),
      );
    }

    return schedule;
  }

  ({
    int? currentPeriod,
    int? nextPeriod,
    String badge,
    String statusText,
    String remainingText,
    String? shortRemaining,
    double progress,
    Color accent,
  }) _computePeriodStatus(
    DateTime now, {
    Map<int, ({String subject, String teacher})>? livePeriods,
  }) {
    if (now.weekday == DateTime.saturday || now.weekday == DateTime.sunday) {
      final secOfDay = now.hour * 3600 + now.minute * 60 + now.second;
      return (
        currentPeriod: null,
        nextPeriod: 1,
        badge: '주말 · 자유학습',
        statusText: '주말 · 월요일 1교시 준비',
        remainingText: '오늘 하루 진행률',
        shortRemaining: null,
        progress: (secOfDay / 86400).clamp(0.0, 1.0),
        accent: _kAccentTeal,
      );
    }

    final schedule = _buildDailySchedule(livePeriods ?? _extractLivePeriods());
    if (schedule.isEmpty) {
      return (
        currentPeriod: null,
        nextPeriod: null,
        badge: '일과 중',
        statusText: '일과 시간표 준비 중',
        remainingText: '현재 시간 기준',
        shortRemaining: null,
        progress: 0.0,
        accent: _kAccentCyan,
      );
    }

    final nowSeconds = now.hour * 3600 + now.minute * 60 + now.second;
    final firstSlot = schedule.first;
    final lastSlot = schedule.last;
    final firstStart = firstSlot.startMinutes * 60;
    final lastEnd = lastSlot.endMinutes * 60;

    if (nowSeconds < firstStart) {
      final diff = firstStart - nowSeconds;
      final mins = diff ~/ 60;
      final secs = diff % 60;
      final firstStartStr = _formatMinutes(firstSlot.startMinutes);
      return (
        currentPeriod: null,
        nextPeriod: 1,
        badge: '등교 · 조회',
        statusText: '${firstSlot.label} 시작 대기 중 ($firstStartStr)',
        remainingText:
            '${firstSlot.label}까지 $mins분 ${secs.toString().padLeft(2, '0')}초 남음',
        shortRemaining: '$mins분 남음',
        progress: 0.0,
        accent: _kAccentCyan,
      );
    }

    if (nowSeconds >= lastEnd) {
      final lastEndStr = _formatMinutes(lastSlot.endMinutes);
      return (
        currentPeriod: null,
        nextPeriod: null,
        badge: '방과 후',
        statusText: '오늘 정규 수업이 모두 종료되었습니다',
        remainingText: '일과 완료 · ${lastSlot.label} 종료 ($lastEndStr)',
        shortRemaining: null,
        progress: 1.0,
        accent: _kAccentTeal,
      );
    }

    for (var i = 0; i < schedule.length; i++) {
      final slot = schedule[i];
      final startSec = slot.startMinutes * 60;
      final endSec = slot.endMinutes * 60;
      if (nowSeconds >= startSec && nowSeconds < endSec) {
        final total = endSec - startSec;
        final elapsed = nowSeconds - startSec;
        final rem = endSec - nowSeconds;
        final remMin = rem ~/ 60;
        final remSec = rem % 60;
        int? nextP;
        for (var j = i + 1; j < schedule.length; j++) {
          if (schedule[j].period != null) {
            nextP = schedule[j].period;
            break;
          }
        }
        final startStr = _formatMinutes(slot.startMinutes);
        final endStr = _formatMinutes(slot.endMinutes);
        return (
          currentPeriod: slot.period,
          nextPeriod: nextP,
          badge: slot.label,
          statusText: '${slot.label} 진행 중 ($startStr ~ $endStr)',
          remainingText:
              '${slot.label} 종료까지 $remMin분 ${remSec.toString().padLeft(2, '0')}초 남음',
          shortRemaining: '$remMin분 남음',
          progress: (elapsed / total).clamp(0.0, 1.0),
          accent: slot.isBreak ? _kAccentAmber : _kAccentCyan,
        );
      }
    }

    return (
      currentPeriod: null,
      nextPeriod: null,
      badge: '일과 중',
      statusText: '일과 시간표 진행 중',
      remainingText: '현재 시간 기준',
      shortRemaining: null,
      progress: 0.0,
      accent: _kAccentCyan,
    );
  }

  Map<int, ({String subject, String teacher})> _extractLivePeriods() {
    final cached = widget.manager.cachedTodayTimetable;
    final map = <int, ({String subject, String teacher})>{};
    if (cached == null) return map;
    final raw = cached['periods'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final p = (item['period'] as num?)?.toInt();
          final subj = (item['subject'] ?? '').toString().trim();
          final teacher = (item['teacher'] ?? item['classroom'] ?? '')
              .toString()
              .trim();
          if (p != null && subj.isNotEmpty) {
            map[p] = (subject: subj, teacher: teacher);
          }
        }
      }
    }
    return map;
  }

  // --- Countdown Timer controls ---

  void _selectPreset(int minutes) {
    _countdownTimer?.cancel();
    setState(() {
      _selectedPresetMinutes = minutes;
      _totalCountdownSeconds = minutes * 60;
      _remainingCountdownSeconds = minutes * 60;
      _countdownRunning = false;
      _countdownFinished = false;
    });
  }

  void _toggleCountdown() {
    if (_countdownRunning) {
      _countdownTimer?.cancel();
      setState(() {
        _countdownRunning = false;
      });
      return;
    }

    if (_remainingCountdownSeconds <= 0) {
      _remainingCountdownSeconds = _totalCountdownSeconds;
    }

    setState(() {
      _countdownRunning = true;
      _countdownFinished = false;
    });

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_remainingCountdownSeconds <= 1) {
        _countdownTimer?.cancel();
        setState(() {
          _remainingCountdownSeconds = 0;
          _countdownRunning = false;
          _countdownFinished = true;
        });
      } else {
        setState(() {
          _remainingCountdownSeconds -= 1;
        });
      }
    });
  }

  void _resetCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _remainingCountdownSeconds = _totalCountdownSeconds;
      _countdownRunning = false;
      _countdownFinished = false;
    });
  }

  String _formatCountdown(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  // --- Stopwatch controls ---

  void _toggleStopwatch() {
    if (_stopwatchRunning) {
      _stopwatchTimer?.cancel();
      setState(() {
        _stopwatchRunning = false;
      });
      return;
    }

    setState(() {
      _stopwatchRunning = true;
    });

    _stopwatchTimer?.cancel();
    _stopwatchTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() {
        _stopwatchTenths += 1;
      });
    });
  }

  void _recordLap() {
    if (_stopwatchTenths == 0) return;
    setState(() {
      _laps.insert(0, _formatStopwatch(_stopwatchTenths));
    });
  }

  void _resetStopwatch() {
    _stopwatchTimer?.cancel();
    setState(() {
      _stopwatchTenths = 0;
      _stopwatchRunning = false;
      _laps.clear();
    });
  }

  String _formatStopwatch(int tenths) {
    final totalSeconds = tenths ~/ 10;
    final t = tenths % 10;
    final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs.$t';
  }

  @override
  Widget build(BuildContext context) {
    final schoolLabel = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : (widget.manager.schoolId.isNotEmpty
            ? widget.manager.schoolId
            : 'Bo-dock 교실');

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
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BodockPluginLogo(moduleId: 'mod-clock', size: 32, showBadge: false),
            SizedBox(width: 10),
            Flexible(
              child: Text(
                'ClockDock · 실시간 시계',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: BodockColors.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: _kActiveEmerald.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _kAccentCyan.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  '$schoolLabel · ${widget.manager.grade}-${widget.manager.classNo}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: _kAccentCyan,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Subtle Boardest emerald radial ambient glows
          Positioned(
            top: -120,
            right: -100,
            child: IgnorePointer(
              child: Container(
                width: 340,
                height: 340,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _kAccentCyan.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -100,
            left: -80,
            child: IgnorePointer(
              child: Container(
                width: 300,
                height: 300,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _kAccentTeal.withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 880;
                if (isWide) {
                  return Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 6,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                flex: 5,
                                child: _buildBstGiantClockCard(),
                              ),
                              const SizedBox(height: 16),
                              Expanded(
                                flex: 4,
                                child: _buildBstLessonInfoCard(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 5,
                          child: _buildTimerStopwatchPanel(fillHeight: true),
                        ),
                      ],
                    ),
                  );
                }

                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 230,
                        child: _buildBstGiantClockCard(),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 200,
                        child: _buildBstLessonInfoCard(),
                      ),
                      const SizedBox(height: 16),
                      _buildTimerStopwatchPanel(fillHeight: false),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Verbatim Boardest `BstGiantClock` card (`#0D1322` / `#081714` glass card).
  Widget _buildBstGiantClockCard() {
    final h = _now.hour.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    final s = _now.second.toString().padLeft(2, '0');
    final period = _computePeriodStatus(_now);
    final progress = period.progress.clamp(0.0, 1.0);

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_kClockCardBg, _kPanelEmerald],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _kAccentCyan.withValues(alpha: 0.18),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Top bar: Calendar date & Period/D-Day pill
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.calendar_today_rounded, size: 16, color: period.accent),
                  const SizedBox(width: 8),
                  Text(
                    _formatDate(_now),
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.2,
                    ),
                  ),
                ],
              ),
              Flexible(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Tooltip(
                      message: 'D-Day 편집',
                      child: InkWell(
                        onTap: _showDDayEditDialog,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _kAccentAmber.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: _kAccentAmber.withValues(alpha: 0.48),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.edit_calendar_rounded,
                                size: 13,
                                color: _kAccentAmber,
                              ),
                              const SizedBox(width: 5),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 150),
                                child: Text(
                                  _dDayBadgeLabel(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: _kAccentAmber,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                      decoration: BoxDecoration(
                        color: period.accent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: period.accent.withValues(alpha: 0.45),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.flag_rounded, size: 13, color: period.accent),
                          const SizedBox(width: 5),
                          Text(
                            period.badge,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: period.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // 2. Center: Giant HH:MM:SS tabular display
          Expanded(
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '$h:$m:$s',
                  style: const TextStyle(
                    fontSize: 82,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    letterSpacing: -1.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),

          // 3. Bottom: Remaining time text + live gradient progress line
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.hourglass_bottom_rounded,
                          size: 14,
                          color: period.accent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            period.remainingText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white.withValues(alpha: 0.92),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${(progress * 100).toInt()}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: period.accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  height: 6,
                  color: Colors.white.withValues(alpha: 0.08),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress > 0 ? progress : 0.015,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            period.accent.withValues(alpha: 0.55),
                            period.accent,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Verbatim Boardest `BstLessonInfoCard` wired to live NEIS/Comcigan timetable.
  Widget _buildBstLessonInfoCard() {
    final livePeriods = _extractLivePeriods();
    final period = _computePeriodStatus(_now, livePeriods: livePeriods);
    final isWeekend =
        _now.weekday == DateTime.saturday || _now.weekday == DateTime.sunday;

    String currentSubject = '수업 준비';
    String description = period.statusText;
    String iconEmoji = '📘';

    if (period.currentPeriod != null &&
        livePeriods.containsKey(period.currentPeriod)) {
      final entry = livePeriods[period.currentPeriod]!;
      currentSubject = entry.subject;
      description =
          '${period.currentPeriod}교시 진행 중${entry.teacher.isNotEmpty ? ' · ${entry.teacher}' : ''}';
    } else if (period.nextPeriod != null &&
        livePeriods.containsKey(period.nextPeriod)) {
      final entry = livePeriods[period.nextPeriod]!;
      currentSubject = entry.subject;
      description = isWeekend
          ? '월요일 ${period.nextPeriod}교시 예정${entry.teacher.isNotEmpty ? ' · ${entry.teacher}' : ''}'
          : '다음 수업 · ${period.nextPeriod}교시${entry.teacher.isNotEmpty ? ' (${entry.teacher})' : ''}';
    } else if (livePeriods.isNotEmpty) {
      final first = livePeriods.entries.first;
      currentSubject = first.value.subject;
      description = isWeekend
          ? '다음 등교일 ${first.key}교시 예정'
          : '${first.key}교시 · ${period.statusText}';
    }

    if (currentSubject.contains('수학')) {
      iconEmoji = '📐';
    } else if (currentSubject.contains('과학') || currentSubject.contains('물리') || currentSubject.contains('화학')) {
      iconEmoji = '🧪';
    } else if (currentSubject.contains('영어')) {
      iconEmoji = '🔤';
    } else if (currentSubject.contains('체육')) {
      iconEmoji = '⚽';
    } else if (currentSubject.contains('음악')) {
      iconEmoji = '🎵';
    } else if (currentSubject.contains('미술')) {
      iconEmoji = '🎨';
    } else if (currentSubject.contains('정보')) {
      iconEmoji = '💻';
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_kLessonCardBg, _kPanelEmerald],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: _kAccentCyan.withValues(alpha: 0.16),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top bar: Title + remaining badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: _kAccentCyan.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Icon(
                      Icons.school_rounded,
                      color: _kAccentCyan,
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '수업 정보',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              if (period.shortRemaining != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _kAccentCoral.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _kAccentCoral.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.timer_outlined, size: 13, color: _kAccentCoral),
                      const SizedBox(width: 5),
                      Text(
                        period.shortRemaining!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: _kAccentCoral,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kAccentCyan.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _kAccentCyan.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    widget.manager.cachedTodayTimetable?['origin'] == 'neis'
                        ? 'NEIS LIVE'
                        : (widget.manager.cachedTodayTimetable?['origin'] == 'comcigan'
                            ? '컴시간 LIVE'
                            : '시간표 연동'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: _kAccentCyan,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Center: Textbook cover visual + oversized subject display
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AspectRatio(
                  aspectRatio: 1 / 1.45,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [_kActiveEmerald, _kTileEmerald],
                      ),
                      border: Border.all(
                        color: _kAccentCyan.withValues(alpha: 0.35),
                        width: 1.4,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 14,
                          offset: const Offset(3, 5),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(iconEmoji, style: const TextStyle(fontSize: 32)),
                          const SizedBox(height: 4),
                          Text(
                            '교과서',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white.withValues(alpha: 0.7),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.contain,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              currentSubject,
                              style: const TextStyle(
                                fontSize: 84,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: -1.8,
                                height: 1.0,
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        description,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF94A3B8),
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimerStopwatchPanel({required bool fillHeight}) {
    final tabContent = SizedBox(
      height: fillHeight ? null : 420,
      child: TabBarView(
        controller: _toolTabController,
        children: [
          _buildCountdownTab(),
          _buildStopwatchTab(),
        ],
      ),
    );

    return Container(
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
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: _kTileEmerald,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _kAccentTeal.withValues(alpha: 0.25)),
            ),
            child: TabBar(
              controller: _toolTabController,
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              indicator: BoxDecoration(
                color: _kActiveEmerald,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _kAccentCyan.withValues(alpha: 0.6)),
              ),
              labelColor: _kAccentCyan,
              unselectedLabelColor: Colors.white60,
              labelStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
              tabs: const [
                Tab(
                  icon: Icon(Icons.timer_rounded, size: 18),
                  text: '카운트다운 타이머',
                ),
                Tab(
                  icon: Icon(Icons.av_timer_rounded, size: 18),
                  text: '스톱워치',
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (fillHeight) Expanded(child: tabContent) else tabContent,
        ],
      ),
    );
  }

  Widget _buildCountdownTab() {
    final progress = _totalCountdownSeconds > 0
        ? (_remainingCountdownSeconds / _totalCountdownSeconds).clamp(0.0, 1.0)
        : 0.0;
    final activeColor = _countdownFinished
        ? _kAccentAmber
        : (_countdownRunning ? _kAccentCyan : _kAccentTeal);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: _presetMinutes.map((mins) {
              final isSelected = _selectedPresetMinutes == mins;
              return ChoiceChip(
                label: Text(
                  '$mins분',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: isSelected ? _kBgDark : Colors.white,
                  ),
                ),
                selected: isSelected,
                selectedColor: _kAccentCyan,
                backgroundColor: _kTileEmerald,
                side: BorderSide(
                  color: isSelected
                      ? _kAccentCyan
                      : _kAccentTeal.withValues(alpha: 0.3),
                ),
                onSelected: (_) => _selectPreset(mins),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: BoxDecoration(
              color: _kClockCardBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _countdownFinished
                    ? _kAccentAmber
                    : activeColor.withValues(alpha: 0.4),
                width: 1.4,
              ),
            ),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _formatCountdown(_remainingCountdownSeconds),
                    style: TextStyle(
                      fontSize: 66,
                      fontWeight: FontWeight.w900,
                      color: _countdownFinished ? _kAccentAmber : Colors.white,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      height: 1.0,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    valueColor: AlwaysStoppedAnimation<Color>(activeColor),
                  ),
                ),
                if (_countdownFinished) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: _kAccentAmber.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      '⏰ 타이머가 완료되었습니다!',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kAccentAmber,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: _toggleCountdown,
                  icon: Icon(
                    _countdownRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    _countdownRunning ? '일시정지' : '시작',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _countdownRunning ? _kAccentAmber : _kAccentCyan,
                    foregroundColor: _kBgDark,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _resetCountdown,
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: const Text(
                    '초기화',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: _kAccentTeal.withValues(alpha: 0.35)),
                    backgroundColor: _kTileEmerald,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStopwatchTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          decoration: BoxDecoration(
            color: _kClockCardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _stopwatchRunning
                  ? _kAccentCyan.withValues(alpha: 0.65)
                  : _kAccentTeal.withValues(alpha: 0.25),
              width: 1.4,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _formatStopwatch(_stopwatchTenths),
              style: const TextStyle(
                fontSize: 62,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
                height: 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                onPressed: _toggleStopwatch,
                icon: Icon(
                  _stopwatchRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
                label: Text(
                  _stopwatchRunning ? '정지' : '시작',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _stopwatchRunning ? _kAccentAmber : _kAccentCyan,
                  foregroundColor: _kBgDark,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _stopwatchTenths > 0 ? _recordLap : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kAccentCyan,
                  side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.45)),
                  backgroundColor: _kTileEmerald,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  '랩 기록',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _resetStopwatch,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: _kAccentTeal.withValues(alpha: 0.35)),
                  backgroundColor: _kTileEmerald,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  '초기화',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: _kTileEmerald.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _kAccentTeal.withValues(alpha: 0.2)),
            ),
            child: _laps.isEmpty
                ? Center(
                    child: Text(
                      '랩 기록 버튼을 눌러 구간 시간을 기록하세요',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.48),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _laps.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 10, color: Colors.white.withValues(alpha: 0.08)),
                    itemBuilder: (context, index) {
                      final lapNo = _laps.length - index;
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'LAP ${lapNo.toString().padLeft(2, '0')}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: _kAccentCyan,
                            ),
                          ),
                          Text(
                            _laps[index],
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
