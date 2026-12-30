import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/bell_schedule_calculator.dart';
import '../services/bodock_error_sanitizer.dart';
import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_clock_chime_stub.dart'
    if (dart.library.js_interop) 'bodock_clock_chime_web.dart';

/// SharedPreferences key used to persist ClockDock timer & stopwatch state.
const String kBodockClockTimerStateKey = 'bodock_clock_timer_state_v1';

/// SharedPreferences key used to persist ClockDock timer chime sound on/off setting.
const String kBodockClockSoundEnabledKey = 'bodock_clock_sound_enabled_v1';

/// Boardest-parity giant digital clock, live bell-schedule progress indicator,
/// preset & custom-minute countdown timer, and 1/100s classroom stopwatch panel
/// for ClockDock.
class BodockClockTimerPanel extends StatefulWidget {
  const BodockClockTimerPanel({
    super.key,
    this.timeSettings = const BodockTimeSettings(),
    this.schoolName = '',
    this.initialTimerSeconds = 5 * 60,
    this.onTimerFinished,
    this.persistState = true,
    @visibleForTesting this.onChimePlayed,
  });

  final BodockTimeSettings timeSettings;
  final String schoolName;
  final int initialTimerSeconds;
  final VoidCallback? onTimerFinished;
  final bool persistState;
  @visibleForTesting
  final VoidCallback? onChimePlayed;

  @override
  State<BodockClockTimerPanel> createState() => _BodockClockTimerPanelState();
}

enum _ClockToolMode { timer, stopwatch }

class _BodockClockTimerPanelState extends State<BodockClockTimerPanel> {
  static const List<int> _presetMinutes = <int>[1, 3, 5, 10, 15, 30];
  static const List<String> _weekdays = <String>['월', '화', '수', '목', '금', '토', '일'];
  static const int _stopwatchTickMs = 20;

  late final ValueNotifier<DateTime> _nowNotifier;
  late final ValueNotifier<int> _timerRemainingNotifier;
  Timer? _clockTickTimer;
  Timer? _stopwatchTickTimer;
  Timer? _finishPulseTimer;
  final TextEditingController _customMinutesController = TextEditingController();
  bool _userInteracted = false;
  bool _soundEnabled = true;
  bool _finishPulseHigh = false;
  bool _resetDialogOpen = false;

  _ClockToolMode _mode = _ClockToolMode.timer;

  // Countdown timer state
  late int _timerBaseSeconds;
  late int _timerTotalSeconds;
  late int _timerRemainingSeconds;
  bool _timerRunning = false;
  bool _timerFinished = false;
  bool _finishAlertTriggered = false;
  int? _timerEndEpochMs;

  // Stopwatch state (millisecond precision for 1/100s display)
  int _stopwatchElapsedMs = 0;
  bool _stopwatchRunning = false;
  int? _stopwatchStartEpochMs;
  final List<String> _laps = <String>[];

  /// BDK-R51-03 [X23]: tolerant integer reader for persisted timer state.
  /// Accepts int, finite double, or numeric string so one legacy/wrong-typed
  /// field can never abort the whole restore with a TypeError.
  static int? _asIntValue(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.isFinite ? raw.toInt() : null;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTimerSeconds > 0
        ? widget.initialTimerSeconds
        : 5 * 60;
    _timerBaseSeconds = initial;
    _timerTotalSeconds = initial;
    _timerRemainingSeconds = initial;
    _nowNotifier = ValueNotifier<DateTime>(DateTime.now());
    _timerRemainingNotifier = ValueNotifier<int>(initial);
    _clockTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final tickNow = DateTime.now();
      _nowNotifier.value = tickNow;
      if (!_timerRunning) return;
      if (_timerRemainingSeconds > 1) {
        _timerRemainingSeconds--;
        _timerEndEpochMs =
            tickNow.millisecondsSinceEpoch + _timerRemainingSeconds * 1000;
        _timerRemainingNotifier.value = _timerRemainingSeconds;
      } else {
        setState(() {
          _timerRemainingSeconds = 0;
          _timerRunning = false;
          _timerEndEpochMs = null;
          _timerFinished = true;
        });
        _timerRemainingNotifier.value = 0;
        unawaited(_saveState());
        _triggerTimerFinishedAlert();
      }
    });
    if (widget.persistState) {
      unawaited(_restoreState());
    }
  }

  void _startStopwatchTicker() {
    _stopwatchTickTimer?.cancel();
    _stopwatchTickTimer = Timer.periodic(
      const Duration(milliseconds: _stopwatchTickMs),
      (_) {
        if (!mounted || !_stopwatchRunning) {
          _stopwatchTickTimer?.cancel();
          return;
        }
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final wallElapsed = _stopwatchStartEpochMs != null
            ? math.max(0, nowMs - _stopwatchStartEpochMs!)
            : 0;
        setState(() {
          _stopwatchElapsedMs =
              math.max(_stopwatchElapsedMs + _stopwatchTickMs, wallElapsed);
        });
      },
    );
  }

  void _stopStopwatchTicker() {
    _stopwatchTickTimer?.cancel();
    _stopwatchTickTimer = null;
  }

  Future<void> _restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSound = prefs.getBool(kBodockClockSoundEnabledKey);
      if (savedSound != null && mounted) {
        setState(() => _soundEnabled = savedSound);
      }
      final raw = prefs.getString(kBodockClockTimerStateKey);
      if (raw == null || raw.trim().isEmpty || !mounted || _userInteracted) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (savedSound == null && decoded['soundEnabled'] is bool) {
        _soundEnabled = decoded['soundEnabled'] == true;
      }

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final savedMode = decoded['mode']?.toString() == 'stopwatch'
          ? _ClockToolMode.stopwatch
          : _ClockToolMode.timer;

      final savedBase = _asIntValue(decoded['timerBaseSeconds']);
      final savedTotal = _asIntValue(decoded['timerTotalSeconds']);
      var savedRemaining = _asIntValue(decoded['timerRemainingSeconds']);
      var savedTimerRunning = decoded['timerRunning'] == true;
      var savedTimerFinished = decoded['timerFinished'] == true;
      final savedTimerEndEpochMs = _asIntValue(decoded['timerEndEpochMs']);
      var finishedWhileClosed = false;

      if (savedTimerRunning && savedTimerEndEpochMs != null) {
        final diffMs = savedTimerEndEpochMs - nowMs;
        if (diffMs <= 0) {
          savedRemaining = 0;
          savedTimerRunning = false;
          savedTimerFinished = true;
          finishedWhileClosed = true;
        } else {
          savedRemaining = (diffMs / 1000).ceil();
        }
      }

      var savedSwElapsedMs =
          (_asIntValue(decoded['stopwatchElapsedMs']) ?? 0).clamp(0, 864000000);
      final savedSwRunning = decoded['stopwatchRunning'] == true;
      final savedSwStartEpochMs = _asIntValue(decoded['stopwatchStartEpochMs']);
      if (savedSwRunning && savedSwStartEpochMs != null) {
        savedSwElapsedMs = math.max(savedSwElapsedMs, nowMs - savedSwStartEpochMs).clamp(0, 864000000);
      }

      final rawLaps = decoded['laps'];
      final restoredLaps = rawLaps is List
          ? rawLaps.map((e) => e.toString()).take(8).toList()
          : const <String>[];

      if (!mounted || _userInteracted) return;
      setState(() {
        _mode = savedMode;
        if (savedTotal != null && savedTotal > 0) {
          _timerTotalSeconds = savedTotal;
        }
        if (savedBase != null && savedBase > 0) {
          _timerBaseSeconds = savedBase;
        } else if (savedTotal != null && savedTotal > 0) {
          _timerBaseSeconds = savedTotal;
        }
        if (savedRemaining != null && savedRemaining >= 0) {
          _timerRemainingSeconds = savedRemaining;
          _timerRemainingNotifier.value = savedRemaining;
        }
        _timerRunning = savedTimerRunning;
        _timerFinished = savedTimerFinished;
        _timerEndEpochMs = savedTimerRunning
            ? (savedTimerEndEpochMs ?? nowMs + _timerRemainingSeconds * 1000)
            : null;
        _finishAlertTriggered = savedTimerFinished && !finishedWhileClosed;

        _stopwatchElapsedMs = savedSwElapsedMs;
        _stopwatchRunning = savedSwRunning;
        _stopwatchStartEpochMs =
            savedSwRunning ? (savedSwStartEpochMs ?? nowMs - savedSwElapsedMs) : null;
        _laps
          ..clear()
          ..addAll(restoredLaps);
      });

      if (_stopwatchRunning) {
        _startStopwatchTicker();
      }
      if (finishedWhileClosed) {
        unawaited(_saveState());
        _triggerTimerFinishedAlert();
      }
    } catch (e) {
      debugPrint(
        '[BodockClockTimerPanel] restore state failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  Future<void> _saveState() async {
    if (!widget.persistState) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final payload = <String, dynamic>{
        'mode': _mode == _ClockToolMode.stopwatch ? 'stopwatch' : 'timer',
        'timerBaseSeconds': _timerBaseSeconds,
        'timerTotalSeconds': _timerTotalSeconds,
        'timerRemainingSeconds': _timerRemainingSeconds,
        'timerRunning': _timerRunning,
        'timerEndEpochMs': _timerRunning
            ? (_timerEndEpochMs ?? nowMs + _timerRemainingSeconds * 1000)
            : null,
        'timerFinished': _timerFinished,
        'soundEnabled': _soundEnabled,
        'stopwatchElapsedMs': _stopwatchElapsedMs,
        'stopwatchRunning': _stopwatchRunning,
        'stopwatchStartEpochMs': _stopwatchRunning
            ? (_stopwatchStartEpochMs ?? nowMs - _stopwatchElapsedMs)
            : null,
        'laps': List<String>.from(_laps),
      };
      await prefs.setBool(kBodockClockSoundEnabledKey, _soundEnabled);
      await prefs.setString(kBodockClockTimerStateKey, jsonEncode(payload));
    } catch (e) {
      debugPrint(
        '[BodockClockTimerPanel] save state failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  void _startFinishPulse() {
    if (mounted && bodockDisableAnimationsOf(context)) {
      setState(() => _finishPulseHigh = true);
      return;
    }
    _finishPulseTimer?.cancel();
    _finishPulseHigh = true;
    _finishPulseTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || !_timerFinished) {
        _finishPulseTimer?.cancel();
        _finishPulseTimer = null;
        return;
      }
      setState(() => _finishPulseHigh = !_finishPulseHigh);
    });
  }

  void _stopFinishPulse() {
    _finishPulseTimer?.cancel();
    _finishPulseTimer = null;
    _finishPulseHigh = false;
  }

  void _toggleSoundEnabled() {
    bodockUnlockClockAudio();
    setState(() => _soundEnabled = !_soundEnabled);
    unawaited(_saveSoundSettingOnly());
  }

  Future<void> _saveSoundSettingOnly() async {
    if (!widget.persistState) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kBodockClockSoundEnabledKey, _soundEnabled);
    } catch (err) {
      debugPrint('[BodockClockTimerPanel] suppressed error: $err');
    }
  }

  void _triggerTimerFinishedAlert() {
    if (_finishAlertTriggered) return;
    _finishAlertTriggered = true;
    _startFinishPulse();
    if (_soundEnabled) {
      try {
        unawaited(SystemSound.play(SystemSoundType.alert).catchError((_) {}));
      } catch (err) {
        debugPrint('[BodockClockTimerPanel] suppressed error: $err');
      }
      try {
        unawaited(bodockPlayClockChime().catchError((_) => false));
      } catch (err) {
        debugPrint('[BodockClockTimerPanel] suppressed error: $err');
      }
      widget.onChimePlayed?.call();
    }
    try {
      unawaited(HapticFeedback.heavyImpact().catchError((_) {}));
    } catch (err) {
      debugPrint('[BodockClockTimerPanel] suppressed error: $err');
    }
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
          persist: false,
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
    _userInteracted = true;
    _stopFinishPulse();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
    unawaited(_saveState());
  }

  @override
  void dispose() {
    _clockTickTimer?.cancel();
    _stopwatchTickTimer?.cancel();
    _finishPulseTimer?.cancel();
    _nowNotifier.dispose();
    _timerRemainingNotifier.dispose();
    _customMinutesController.dispose();
    if (_userInteracted || _timerRunning || _stopwatchRunning) {
      unawaited(_saveState());
    }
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

  String _formatStopwatchMs(int totalMs) {
    final safeMs = totalMs < 0 ? 0 : totalMs;
    final totalSeconds = safeMs ~/ 1000;
    final centis = (safeMs % 1000) ~/ 10;
    final hours = totalSeconds ~/ 3600;
    final mins = (totalSeconds % 3600) ~/ 60;
    final secs = totalSeconds % 60;
    if (hours > 0) {
      return '${_formatTwo(hours)}:${_formatTwo(mins)}:${_formatTwo(secs)}.${_formatTwo(centis)}';
    }
    return '${_formatTwo(mins)}:${_formatTwo(secs)}.${_formatTwo(centis)}';
  }

  void _selectPresetMinutes(int minutes) {
    _userInteracted = true;
    bodockUnlockClockAudio();
    _stopFinishPulse();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _mode = _ClockToolMode.timer;
      _timerBaseSeconds = minutes * 60;
      _timerTotalSeconds = minutes * 60;
      _timerRemainingSeconds = minutes * 60;
      _timerRemainingNotifier.value = _timerRemainingSeconds;
      _timerRunning = false;
      _timerEndEpochMs = null;
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
    unawaited(_saveState());
  }

  void _applyCustomMinutes() {
    final raw = _customMinutesController.text.trim();
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed <= 0) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('1~999 사이의 분(숫자)을 입력해 주세요.'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final clamped = parsed.clamp(1, 999);
    _customMinutesController.text = '$clamped';
    _selectPresetMinutes(clamped);
  }

  void _toggleTimer() {
    _userInteracted = true;
    bodockUnlockClockAudio();
    _stopFinishPulse();
    if (!_timerRunning) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    setState(() {
      if (_timerRunning) {
        _timerRunning = false;
        _timerEndEpochMs = null;
      } else {
        if (_timerRemainingSeconds <= 0) {
          _timerTotalSeconds = _timerBaseSeconds;
          _timerRemainingSeconds = _timerBaseSeconds;
          _timerRemainingNotifier.value = _timerRemainingSeconds;
        }
        _timerFinished = false;
        _finishAlertTriggered = false;
        _timerRunning = true;
        _timerEndEpochMs =
            DateTime.now().millisecondsSinceEpoch + _timerRemainingSeconds * 1000;
      }
    });
    unawaited(_saveState());
  }

  Future<void> _confirmResetTimer() async {
    if (_resetDialogOpen) return;
    final hasProgress =
        !_timerFinished &&
        (_timerRunning || _timerRemainingSeconds != _timerTotalSeconds);
    if (hasProgress) {
      _resetDialogOpen = true;
      bool? confirmed;
      try {
        confirmed = await showDialog<bool>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: true,
          builder: (ctx) => AlertDialog(
            title: const Text('타이머 초기화'),
            content: const Text('진행 중인 타이머 시간을 초기 설정값으로 되돌릴까요?'),
            actions: [
              TextButton(
                key: const Key('bodock_timer_reset_cancel'),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                key: const Key('bodock_timer_reset_confirm'),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('초기화'),
              ),
            ],
          ),
        );
      } finally {
        _resetDialogOpen = false;
      }
      if (confirmed != true || !mounted) return;
    }
    _resetTimer();
  }

  void _resetTimer() {
    _userInteracted = true;
    _stopFinishPulse();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerRunning = false;
      _timerEndEpochMs = null;
      _timerFinished = false;
      _finishAlertTriggered = false;
      _timerTotalSeconds = _timerBaseSeconds;
      _timerRemainingSeconds = _timerBaseSeconds;
      _timerRemainingNotifier.value = _timerRemainingSeconds;
    });
    unawaited(_saveState());
  }

  void _addOneMinute() {
    _userInteracted = true;
    _stopFinishPulse();
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() {
      _timerTotalSeconds += 60;
      _timerRemainingSeconds += 60;
      _timerRemainingNotifier.value = _timerRemainingSeconds;
      if (_timerRunning) {
        _timerEndEpochMs =
            DateTime.now().millisecondsSinceEpoch + _timerRemainingSeconds * 1000;
      }
      _timerFinished = false;
      _finishAlertTriggered = false;
    });
    unawaited(_saveState());
  }

  void _toggleStopwatch() {
    _userInteracted = true;
    setState(() {
      if (_stopwatchRunning) {
        _stopwatchRunning = false;
        _stopwatchStartEpochMs = null;
        _stopStopwatchTicker();
      } else {
        _stopwatchRunning = true;
        _stopwatchStartEpochMs =
            DateTime.now().millisecondsSinceEpoch - _stopwatchElapsedMs;
        _startStopwatchTicker();
      }
    });
    unawaited(_saveState());
  }

  Future<void> _confirmResetStopwatch() async {
    if (_stopwatchRunning || _stopwatchElapsedMs > 0 || _laps.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('스톱워치 초기화'),
          content: const Text('기록된 스톱워치 시간과 랩 기록을 모두 초기화할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_stopwatch_reset_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('초기화'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _resetStopwatch();
  }

  void _resetStopwatch() {
    _userInteracted = true;
    _stopStopwatchTicker();
    setState(() {
      _stopwatchRunning = false;
      _stopwatchStartEpochMs = null;
      _stopwatchElapsedMs = 0;
      _laps.clear();
    });
    unawaited(_saveState());
  }

  void _recordLap() {
    if (_stopwatchElapsedMs <= 0) return;
    _userInteracted = true;
    setState(() {
      _laps.insert(
        0,
        '#${_laps.length + 1} · ${_formatStopwatchMs(_stopwatchElapsedMs)}',
      );
      if (_laps.length > 8) {
        _laps.removeLast();
      }
    });
    unawaited(_saveState());
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('bodock_clock_root'),
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        // 1. Boardest Giant Digital Clock Card (isolated ValueListenableBuilder so
        // 1-second clock ticks do not rebuild the timer action buttons below).
        ValueListenableBuilder<DateTime>(
          valueListenable: _nowNotifier,
          builder: (context, now, _) {
            final livePeriod = BodockBellScheduleCalculator.evaluateNow(
              now,
              widget.timeSettings,
            );
            final hh = _formatTwo(now.hour);
            final mm = _formatTwo(now.minute);
            final ss = _formatTwo(now.second);
            return Container(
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
                        _formatDate(now),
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
        );
          },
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
                        onSelected: (_) {
                          _userInteracted = true;
                          setState(() => _mode = _ClockToolMode.timer);
                          unawaited(_saveState());
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        key: const Key('bodock_clock_mode_stopwatch'),
                        label: const Text('스톱워치'),
                        selected: _mode == _ClockToolMode.stopwatch,
                        onSelected: (_) {
                          _userInteracted = true;
                          setState(() => _mode = _ClockToolMode.stopwatch);
                          unawaited(_saveState());
                        },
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
                          selected: _timerBaseSeconds == mins * 60 &&
                              _timerTotalSeconds == mins * 60 &&
                              !_timerRunning &&
                              _timerRemainingSeconds == mins * 60,
                          onSelected: (_) => _selectPresetMinutes(mins),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // Direct minutes input row
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 120,
                      height: 44,
                      child: TextField(
                        key: const Key('bodock_clock_custom_min_input'),
                        controller: _customMinutesController,
                        keyboardType: TextInputType.number,
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: const InputDecoration(
                          hintText: '직접 분 입력',
                          suffixText: '분',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          isDense: true,
                        ),
                        onSubmitted: (_) => _applyCustomMinutes(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        key: const Key('bodock_clock_custom_min_apply'),
                        onPressed: _applyCustomMinutes,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.accent,
                          side: BorderSide(
                            color: BodockSurfaceTokens.accent
                                .withValues(alpha: 0.55),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        child: const Text(
                          '설정',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: FilterChip(
                        key: const Key('bodock_clock_sound_toggle'),
                        avatar: Icon(
                          _soundEnabled
                              ? Icons.volume_up_rounded
                              : Icons.volume_off_rounded,
                          size: 16,
                          color: _soundEnabled
                              ? BodockSurfaceTokens.accent
                              : BodockSurfaceTokens.textSecondary,
                        ),
                        label: Text(
                          _soundEnabled ? '종소리 켜짐' : '종소리 꺼짐',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: _soundEnabled,
                        onSelected: (_) => _toggleSoundEnabled(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Center(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _timerRemainingNotifier,
                    builder: (context, remainingSeconds, _) {
                      final timerProgress = _timerTotalSeconds > 0
                          ? (remainingSeconds / _timerTotalSeconds).clamp(0.0, 1.0)
                          : 0.0;
                      return AnimatedContainer(
                        key: const Key('bodock_clock_finished_highlight'),
                        duration: bodockMotionDuration(
                          context,
                          const Duration(milliseconds: 280),
                        ),
                        width: 226,
                        height: 226,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _timerFinished
                              ? BodockSurfaceTokens.danger.withValues(
                                  alpha: _finishPulseHigh ? 0.18 : 0.06,
                                )
                              : Colors.transparent,
                          border: _timerFinished
                              ? Border.all(
                                  color: BodockSurfaceTokens.danger.withValues(
                                    alpha: _finishPulseHigh ? 0.95 : 0.4,
                                  ),
                                  width: _finishPulseHigh ? 4 : 2,
                                )
                              : null,
                          boxShadow: _timerFinished
                              ? [
                                  BoxShadow(
                                    color: BodockSurfaceTokens.danger.withValues(
                                      alpha: _finishPulseHigh ? 0.35 : 0.12,
                                    ),
                                    blurRadius: _finishPulseHigh ? 24 : 8,
                                    spreadRadius: _finishPulseHigh ? 4 : 1,
                                  ),
                                ]
                              : null,
                        ),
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
                                      : (remainingSeconds <= 30 && _timerRunning
                                          ? BodockSurfaceTokens.warning
                                          : BodockSurfaceTokens.accent),
                                ),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _formatMinSec(remainingSeconds),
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
                      );
                    },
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
                        onPressed: () => unawaited(_confirmResetTimer()),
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
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _formatStopwatchMs(_stopwatchElapsedMs),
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
                        onPressed: _stopwatchElapsedMs > 0 ? _recordLap : null,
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
                        onPressed: () => unawaited(_confirmResetStopwatch()),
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
