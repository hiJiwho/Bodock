import 'dart:async';
import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';

/// Boardest Dark Palette
const Color _kBgDark = Color(0xFF0F0E17);
const Color _kSurfaceDark = Color(0xFF16161A);
const Color _kElevatedDark = Color(0xFF1E2030);
const Color _kAccentCyan = Color(0xFF00F5D4);
const Color _kAccentPurple = Color(0xFF7F5AF0);
const Color _kAccentAmber = Color(0xFFFF8906);
const Color _kAccentGreen = Color(0xFF2CB67D);

class _SchoolPeriodSlot {
  const _SchoolPeriodSlot({
    required this.label,
    required this.startMinutes,
    required this.endMinutes,
    required this.isBreak,
  });

  final String label;
  final int startMinutes;
  final int endMinutes;
  final bool isBreak;
}

const List<_SchoolPeriodSlot> _kDailySchedule = [
  _SchoolPeriodSlot(label: '1교시', startMinutes: 8 * 60 + 50, endMinutes: 9 * 60 + 35, isBreak: false),
  _SchoolPeriodSlot(label: '쉬는 시간', startMinutes: 9 * 60 + 35, endMinutes: 9 * 60 + 45, isBreak: true),
  _SchoolPeriodSlot(label: '2교시', startMinutes: 9 * 60 + 45, endMinutes: 10 * 60 + 30, isBreak: false),
  _SchoolPeriodSlot(label: '쉬는 시간', startMinutes: 10 * 60 + 30, endMinutes: 10 * 60 + 40, isBreak: true),
  _SchoolPeriodSlot(label: '3교시', startMinutes: 10 * 60 + 40, endMinutes: 11 * 60 + 25, isBreak: false),
  _SchoolPeriodSlot(label: '쉬는 시간', startMinutes: 11 * 60 + 25, endMinutes: 11 * 60 + 35, isBreak: true),
  _SchoolPeriodSlot(label: '4교시', startMinutes: 11 * 60 + 35, endMinutes: 12 * 60 + 20, isBreak: false),
  _SchoolPeriodSlot(label: '점심 시간', startMinutes: 12 * 60 + 20, endMinutes: 13 * 60 + 20, isBreak: true),
  _SchoolPeriodSlot(label: '5교시', startMinutes: 13 * 60 + 20, endMinutes: 14 * 60 + 5, isBreak: false),
  _SchoolPeriodSlot(label: '쉬는 시간', startMinutes: 14 * 60 + 5, endMinutes: 14 * 60 + 15, isBreak: true),
  _SchoolPeriodSlot(label: '6교시', startMinutes: 14 * 60 + 15, endMinutes: 15 * 60, isBreak: false),
  _SchoolPeriodSlot(label: '쉬는 시간', startMinutes: 15 * 60, endMinutes: 15 * 60 + 10, isBreak: true),
  _SchoolPeriodSlot(label: '7교시', startMinutes: 15 * 60 + 10, endMinutes: 15 * 60 + 55, isBreak: false),
];

/// Ported Boardest Giant Clock + Interactive Countdown Timer & Stopwatch screen.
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

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _toolTabController = TabController(length: 2, vsync: this);
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _now = DateTime.now();
        });
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    _stopwatchTimer?.cancel();
    _toolTabController.dispose();
    super.dispose();
  }

  // --- Clock & Period helpers ---

  String _formatDate(DateTime d) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final wd = weekdays[d.weekday - 1];
    return '${d.year}년 ${d.month}월 ${d.day}일 ($wd)';
  }

  ({
    String badge,
    String statusText,
    String remainingText,
    double progress,
    Color accent,
  }) _computePeriodStatus(DateTime now) {
    if (now.weekday == DateTime.saturday || now.weekday == DateTime.sunday) {
      final secOfDay = now.hour * 3600 + now.minute * 60 + now.second;
      return (
        badge: '주말',
        statusText: '정규 일과 없음 · 자유 학습 시간',
        remainingText: '오늘 하루 진행률',
        progress: (secOfDay / 86400).clamp(0.0, 1.0),
        accent: _kAccentPurple,
      );
    }

    final nowSeconds = now.hour * 3600 + now.minute * 60 + now.second;
    final firstStart = _kDailySchedule.first.startMinutes * 60;
    final lastEnd = _kDailySchedule.last.endMinutes * 60;

    if (nowSeconds < firstStart) {
      final diff = firstStart - nowSeconds;
      final mins = diff ~/ 60;
      final secs = diff % 60;
      return (
        badge: '등교 · 조회',
        statusText: '1교시 시작 대기 중 (08:50)',
        remainingText: '1교시까지 $mins분 ${secs.toString().padLeft(2, '0')}초 남음',
        progress: 0.0,
        accent: _kAccentCyan,
      );
    }

    if (nowSeconds >= lastEnd) {
      return (
        badge: '방과 후',
        statusText: '오늘 정규 수업이 모두 종료되었습니다',
        remainingText: '일과 완료 · 7교시 종료 (15:55)',
        progress: 1.0,
        accent: _kAccentGreen,
      );
    }

    for (final slot in _kDailySchedule) {
      final startSec = slot.startMinutes * 60;
      final endSec = slot.endMinutes * 60;
      if (nowSeconds >= startSec && nowSeconds < endSec) {
        final total = endSec - startSec;
        final elapsed = nowSeconds - startSec;
        final rem = endSec - nowSeconds;
        final remMin = rem ~/ 60;
        final remSec = rem % 60;
        final sH = (slot.startMinutes ~/ 60).toString().padLeft(2, '0');
        final sM = (slot.startMinutes % 60).toString().padLeft(2, '0');
        final eH = (slot.endMinutes ~/ 60).toString().padLeft(2, '0');
        final eM = (slot.endMinutes % 60).toString().padLeft(2, '0');
        return (
          badge: slot.label,
          statusText: '${slot.label} 진행 중 ($sH:$sM ~ $eH:$eM)',
          remainingText: '남은 시간 $remMin분 ${remSec.toString().padLeft(2, '0')}초',
          progress: (elapsed / total).clamp(0.0, 1.0),
          accent: slot.isBreak ? _kAccentAmber : _kAccentCyan,
        );
      }
    }

    return (
      badge: '일과 중',
      statusText: '일과 시간표 진행 중',
      remainingText: '현재 시간 기준',
      progress: 0.0,
      accent: _kAccentCyan,
    );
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
            : 'Boardest 교실');

    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kSurfaceDark,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.access_time_filled_rounded, color: _kAccentCyan, size: 22),
            SizedBox(width: 10),
            Flexible(
              child: Text(
                '시계 · 교시 타이머',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: _kElevatedDark,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _kAccentCyan.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  '$schoolLabel · ${widget.manager.grade}-${widget.manager.classNo}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kAccentCyan,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 860;
            if (isWide) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 6,
                      child: SingleChildScrollView(
                        child: _buildGiantClockCard(),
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
                  _buildGiantClockCard(),
                  const SizedBox(height: 16),
                  _buildTimerStopwatchPanel(fillHeight: false),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildGiantClockCard() {
    final h = _now.hour.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    final s = _now.second.toString().padLeft(2, '0');
    final period = _computePeriodStatus(_now);

    return Container(
      decoration: BoxDecoration(
        color: _kSurfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top row: Date & Current Period Pill
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.calendar_today_rounded, size: 17, color: period.accent),
                  const SizedBox(width: 8),
                  Text(
                    _formatDate(_now),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.2,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: period.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: period.accent.withValues(alpha: 0.5),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded, size: 14, color: period.accent),
                    const SizedBox(width: 6),
                    Text(
                      period.badge,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: period.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Giant HH:MM:SS display
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            decoration: BoxDecoration(
              color: _kBgDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$h:$m:$s',
                style: const TextStyle(
                  fontSize: 84,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: -1.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                  height: 1.0,
                ),
              ),
            ),
          ),

          const SizedBox(height: 20),

          // Period indicator & live progress bar
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kElevatedDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.hourglass_bottom_rounded, size: 15, color: period.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        period.statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${(period.progress * 100).round()}%',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: period.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  period.remainingText,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.72),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    height: 8,
                    color: Colors.white.withValues(alpha: 0.08),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: period.progress > 0 ? period.progress : 0.015,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              period.accent.withValues(alpha: 0.6),
                              period.accent,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Compact daily bell timetable strip
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _kDailySchedule
                .where((slot) => !slot.isBreak || slot.label == '점심 시간')
                .map((slot) {
              final isActive = period.badge == slot.label;
              final sH = (slot.startMinutes ~/ 60).toString().padLeft(2, '0');
              final sM = (slot.startMinutes % 60).toString().padLeft(2, '0');
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isActive
                      ? _kAccentCyan.withValues(alpha: 0.18)
                      : _kElevatedDark.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isActive
                        ? _kAccentCyan
                        : Colors.white.withValues(alpha: 0.06),
                  ),
                ),
                child: Text(
                  '${slot.label} $sH:$sM',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                    color: isActive
                        ? _kAccentCyan
                        : Colors.white.withValues(alpha: 0.7),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              );
            }).toList(),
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
        color: _kSurfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              color: _kElevatedDark,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TabBar(
              controller: _toolTabController,
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              indicator: BoxDecoration(
                color: _kAccentPurple,
                borderRadius: BorderRadius.circular(10),
              ),
              labelColor: Colors.white,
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
          const SizedBox(height: 16),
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
        : (_countdownRunning ? _kAccentCyan : _kAccentPurple);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Preset chips: 1분 / 3분 / 5분 / 10분 / 15분 / 25분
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
                backgroundColor: _kElevatedDark,
                side: BorderSide(
                  color: isSelected
                      ? _kAccentCyan
                      : Colors.white.withValues(alpha: 0.12),
                ),
                onSelected: (_) => _selectPreset(mins),
              );
            }).toList(),
          ),

          const SizedBox(height: 22),

          // Countdown readout
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: BoxDecoration(
              color: _kBgDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _countdownFinished
                    ? _kAccentAmber
                    : activeColor.withValues(alpha: 0.35),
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
                      fontSize: 64,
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

          // Start / Pause & Reset controls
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
                      borderRadius: BorderRadius.circular(12),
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
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                    backgroundColor: _kElevatedDark,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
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
            color: _kBgDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _stopwatchRunning
                  ? _kAccentGreen.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.08),
              width: 1.4,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              _formatStopwatch(_stopwatchTenths),
              style: const TextStyle(
                fontSize: 60,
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
                  backgroundColor: _stopwatchRunning ? _kAccentAmber : _kAccentGreen,
                  foregroundColor: _kBgDark,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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
                  side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.4)),
                  backgroundColor: _kElevatedDark,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                  backgroundColor: _kElevatedDark,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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
              color: _kElevatedDark.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: _laps.isEmpty
                ? Center(
                    child: Text(
                      '랩 기록 버튼을 눌러 구간 시간을 기록하세요',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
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
