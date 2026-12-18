import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/bell_schedule_calculator.dart';
import '../theme/bodock_design_system.dart';

/// Boardest-parity giant digital clock, live bell-schedule progress indicator,
/// preset countdown timer (1/3/5/10/15/30 min), and classroom stopwatch panel
/// for ClockDock.
class BodockClockTimerPanel extends StatefulWidget {
  const BodockClockTimerPanel({
    super.key,
    this.timeSettings = const BodockTimeSettings(),
    this.schoolName = '',
    this.initialTimerSeconds = 5 * 60,
    this.onTimerFinished,
  });

  final BodockTimeSettings timeSettings;
  final String schoolName;
  final int initialTimerSeconds;
  final VoidCallback? onTimerFinished;

  @override
  State<BodockClockTimerPanel> createState() => _BodockClockTimerPanelState();
}

enum _ClockToolMode { timer, stopwatch }

class _BodockClockTimerPanelState extends State<BodockClockTimerPanel> {
  static const List<int> _presetMinutes = <int>[1, 3, 5, 10, 15, 30];
  static const List<String> _weekdays = <String>['월', '화', '수', '목', '금', '토', '일'];

  late DateTime _now;
  Timer? _clockTickTimer;

  _ClockToolMode _mode = _ClockToolMode.timer;

  // Countdown timer state
  late int _timerTotalSeconds;
  late int _timerRemainingSeconds;
  bool _timerRunning = false;
  bool _timerFinished = false;
  bool _finishAlertTriggered = false;

  // Stopwatch state
  int _stopwatchSeconds = 0;
  bool _stopwatchRunning = false;
  final List<String> _laps = <String>[];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTimerSeconds > 0
        ? widget.initialTimerSeconds
        : 5 * 60;
    _timerTotalSeconds = initial;
    _timerRemainingSeconds = initial;
    _now = DateTime.now();
    _clockTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      var justFinished = false;
      setState(() {
        _now = DateTime.now();
        if (_timerRunning) {
          if (_timerRemainingSeconds > 1) {
            _timerRemainingSeconds--;
          } else {
            _timerRemainingSeconds = 0;
            _timerRunning = false;
            _timerFinished = true;
            justFinished = true;
          }
        }
        if (_stopwatchRunning) {
          _stopwatchSeconds++;
        }
      });
      if (justFinished) {
        _triggerTimerFinishedAlert();
      }
    });
  }

  void _triggerTimerFinishedAlert() {
    if (_finishAlertTriggered) return;
    _finishAlertTriggered = true;
    try {
      unawaited(SystemSound.play(SystemSoundType.alert).catchError((_) {}));
    } catch (_) {}
    try {
      unawaited(HapticFeedback.heavyImpact().catchError((_) {}));
    } catch (_) {}
    widget.onTimerFinished?.call();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: const Text('타이머가 종료되었습니다!'),
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '확인',
            onPressed: _dismissFinishedAlert,
          ),
        ),
      );
    }
  }

  void _dismissFinishedAlert() {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
  }

  @override
  void dispose() {
    _clockTickTimer?.cancel();
    super.dispose();
  }

  String _formatTwo(int n) => n.toString().padLeft(2, '0');

  String _formatDate(DateTime dt) {
    final wd = _weekdays[(dt.weekday - 1).clamp(0, 6)];
    return '${dt.year}년 ${dt.month}월 ${dt.day}일 ($wd)';
  }

  String _formatMinSec(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = safe ~/ 3600;
    final mins = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    if (hours > 0) {
      return '${_formatTwo(hours)}:${_formatTwo(mins)}:${_formatTwo(secs)}';
    }
    return '${_formatTwo(mins)}:${_formatTwo(secs)}';
  }

  void _selectPresetMinutes(int minutes) {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _mode = _ClockToolMode.timer;
      _timerTotalSeconds = minutes * 60;
      _timerRemainingSeconds = minutes * 60;
      _timerRunning = false;
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
  }

  void _toggleTimer() {
    if (!_timerRunning) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    setState(() {
      if (_timerRunning) {
        _timerRunning = false;
      } else {
        if (_timerRemainingSeconds <= 0) {
          _timerRemainingSeconds = _timerTotalSeconds;
        }
        _timerFinished = false;
        _finishAlertTriggered = false;
        _timerRunning = true;
      }
    });
  }

  void _resetTimer() {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerRunning = false;
      _timerFinished = false;
      _finishAlertTriggered = false;
      _timerRemainingSeconds = _timerTotalSeconds;
    });
  }

  void _addOneMinute() {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerTotalSeconds += 60;
      _timerRemainingSeconds += 60;
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
  }

  void _toggleStopwatch() {
    setState(() {
      _stopwatchRunning = !_stopwatchRunning;
    });
  }

  void _resetStopwatch() {
    setState(() {
      _stopwatchRunning = false;
      _stopwatchSeconds = 0;
      _laps.clear();
    });
  }

  void _recordLap() {
    if (_stopwatchSeconds <= 0) return;
    setState(() {
      _laps.insert(0, '#${_laps.length + 1} · ${_formatMinSec(_stopwatchSeconds)}');
      if (_laps.length > 8) {
        _laps.removeLast();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final livePeriod = BodockBellScheduleCalculator.evaluateNow(
      _now,
      widget.timeSettings,
    );
    final hh = _formatTwo(_now.hour);
    final mm = _formatTwo(_now.minute);
    final ss = _formatTwo(_now.second);

    final timerProgress = _timerTotalSeconds > 0
        ? (_timerRemainingSeconds / _timerTotalSeconds).clamp(0.0, 1.0)
        : 0.0;

    return ListView(
      key: const Key('bodock_clock_root'),
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        // 1. Boardest Giant Digital Clock Card
        Container(
          key: const Key('bodock_clock_giant_card'),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockSurfaceTokens.outline),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.calendar_today_rounded,
                        size: 16,
                        color: BodockSurfaceTokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatDate(_now),
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (widget.schoolName.trim().isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          '· ${widget.schoolName.trim()}',
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                  Container(
                    key: const Key('bodock_clock_period_badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: livePeriod.isClassActive
                          ? BodockSurfaceTokens.accent.withValues(alpha: 0.16)
                          : BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: livePeriod.isClassActive
                            ? BodockSurfaceTokens.accent.withValues(alpha: 0.55)
                            : BodockSurfaceTokens.outline,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          livePeriod.isClassActive
                              ? Icons.school_rounded
                              : Icons.schedule_rounded,
                          size: 14,
                          color: livePeriod.isClassActive
                              ? BodockSurfaceTokens.accent
                              : BodockSurfaceTokens.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          livePeriod.currentSlot != null
                              ? '${livePeriod.label} (${livePeriod.currentSlot!.startText}~${livePeriod.currentSlot!.endText})'
                              : livePeriod.label,
                          style: TextStyle(
                            color: livePeriod.isClassActive
                                ? BodockSurfaceTokens.accent
                                : BodockSurfaceTokens.textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$hh:$mm:$ss',
                    key: const Key('bodock_clock_time_text'),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 74,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                      height: 1.05,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(
                    Icons.hourglass_bottom_rounded,
                    size: 14,
                    color: BodockSurfaceTokens.accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      livePeriod.remainingSeconds > 0
                          ? '${livePeriod.label} 남은 시간 ${livePeriod.remainingLabel}'
                          : '${livePeriod.label} · 정규 일과 대기 중',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '${(livePeriod.progress * 100).round()}%',
                    style: const TextStyle(
                      color: BodockSurfaceTokens.accent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: livePeriod.progress.clamp(0.0, 1.0),
                  minHeight: 7,
                  backgroundColor: BodockSurfaceTokens.surfaceAlt,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    BodockSurfaceTokens.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. Classroom Timer / Stopwatch Card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.timer_rounded,
                        size: 20,
                        color: BodockSurfaceTokens.accent,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '수업 타이머 · 스톱워치',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChoiceChip(
                        key: const Key('bodock_clock_mode_timer'),
                        label: const Text('타이머'),
                        selected: _mode == _ClockToolMode.timer,
                        onSelected: (_) =>
                            setState(() => _mode = _ClockToolMode.timer),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        key: const Key('bodock_clock_mode_stopwatch'),
                        label: const Text('스톱워치'),
                        selected: _mode == _ClockToolMode.stopwatch,
                        onSelected: (_) =>
                            setState(() => _mode = _ClockToolMode.stopwatch),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_mode == _ClockToolMode.timer) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final mins in _presetMinutes)
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: Key('bodock_clock_preset_$mins'),
                          label: Text('$mins분'),
                          selected: _timerTotalSeconds == mins * 60 &&
                              !_timerRunning &&
                              _timerRemainingSeconds == mins * 60,
                          onSelected: (_) => _selectPresetMinutes(mins),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Center(
                  child: SizedBox(
                    width: 210,
                    height: 210,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 200,
                          height: 200,
                          child: CircularProgressIndicator(
                            value: timerProgress,
                            strokeWidth: 10,
                            backgroundColor: BodockSurfaceTokens.surfaceAlt,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              _timerFinished
                                  ? BodockSurfaceTokens.danger
                                  : (_timerRemainingSeconds <= 30 &&
                                          _timerRunning
                                      ? BodockSurfaceTokens.warning
                                      : BodockSurfaceTokens.accent),
                            ),
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _formatMinSec(_timerRemainingSeconds),
                              key: const Key('bodock_clock_timer_display'),
                              style: TextStyle(
                                color: _timerFinished
                                    ? BodockSurfaceTokens.danger
                                    : BodockSurfaceTokens.textPrimary,
                                fontSize: 42,
                                fontWeight: FontWeight.w900,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _timerFinished
                                  ? '시간 종료!'
                                  : (_timerRunning ? '진행 중' : '대기 중'),
                              style: TextStyle(
                                color: _timerFinished
                                    ? BodockSurfaceTokens.danger
                                    : BodockSurfaceTokens.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (_timerFinished) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('bodock_clock_finished_banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.danger.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: BodockSurfaceTokens.danger.withValues(alpha: 0.6),
                        width: 1.4,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.notifications_active_rounded,
                          color: BodockSurfaceTokens.danger,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '타이머가 완료되었습니다!',
                            style: TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const Key('bodock_clock_dismiss_alert_button'),
                          onPressed: _dismissFinishedAlert,
                          style: TextButton.styleFrom(
                            foregroundColor: BodockSurfaceTokens.danger,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('확인'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    SizedBox(
                      height: 48,
                      child: FilledButton.icon(
                        key: const Key('bodock_clock_toggle_button'),
                        onPressed: _toggleTimer,
                        style: FilledButton.styleFrom(
                          backgroundColor: _timerRunning
                              ? BodockSurfaceTokens.warning
                              : BodockSurfaceTokens.accent,
                          foregroundColor: BodockSurfaceTokens.onAccent,
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                        ),
                        icon: Icon(
                          _timerRunning
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(
                          _timerRunning ? '일시정지' : '시작',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const Key('bodock_clock_add_min_button'),
                        onPressed: _addOneMinute,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.textPrimary,
                          side: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('+1분'),
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const Key('bodock_clock_reset_button'),
                        onPressed: _resetTimer,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.danger,
                          side: BorderSide(
                            color: BodockSurfaceTokens.danger
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('초기화'),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                // Stopwatch mode
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      _formatMinSec(_stopwatchSeconds),
                      key: const Key('bodock_clock_stopwatch_display'),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.accent,
                        fontSize: 60,
                        fontWeight: FontWeight.w900,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    SizedBox(
                      height: 48,
                      child: FilledButton.icon(
                        key: const Key('bodock_stopwatch_toggle_button'),
                        onPressed: _toggleStopwatch,
                        style: FilledButton.styleFrom(
                          backgroundColor: _stopwatchRunning
                              ? BodockSurfaceTokens.warning
                              : BodockSurfaceTokens.accent,
                          foregroundColor: BodockSurfaceTokens.onAccent,
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                        ),
                        icon: Icon(
                          _stopwatchRunning
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(
                          _stopwatchRunning ? '일시정지' : '시작',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const Key('bodock_stopwatch_lap_button'),
                        onPressed: _stopwatchSeconds > 0 ? _recordLap : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.textPrimary,
                          side: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        icon: const Icon(Icons.flag_outlined, size: 18),
                        label: const Text('랩 기록'),
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const Key('bodock_stopwatch_reset_button'),
                        onPressed: _resetStopwatch,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.danger,
                          side: BorderSide(
                            color: BodockSurfaceTokens.danger
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('초기화'),
                      ),
                    ),
                  ],
                ),
                if (_laps.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final lap in _laps)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: BodockSurfaceTokens.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: BodockSurfaceTokens.outline,
                            ),
                          ),
                          child: Text(
                            lap,
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}
