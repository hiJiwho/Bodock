import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bell_schedule_calculator.dart';

/// Sleep action mode executed after school dismissal.
enum BodockSleepAction {
  displayOff,
  suspend,
}

/// Callback for executing the OS-level sleep/display-off action (injectable for tests).
typedef BodockSleepExecutor = Future<bool> Function(BodockSleepAction action);

/// After-school automatic sleep scheduler (`sleep_scheduler` parity with Boardest).
/// Uses [BodockTimeSettings] dismissal time + configurable delay minutes to automatically
/// turn off the classroom display or suspend the PC after school ends on weekdays.
class BodockSleepScheduler extends ChangeNotifier {
  BodockSleepScheduler({
    BodockSleepExecutor? executor,
    DateTime Function()? clock,
  })  : _executor = executor ?? _defaultPlatformSleepExecutor,
        _clock = clock ?? DateTime.now;

  static const String _prefEnabled = 'bodock_sleep_scheduler_enabled_v1';
  static const String _prefDelayMinutes = 'bodock_sleep_scheduler_delay_min_v1';
  static const String _prefAction = 'bodock_sleep_scheduler_action_v1';
  static const String _prefLastPeriod = 'bodock_sleep_scheduler_last_period_v1';

  final BodockSleepExecutor _executor;
  final DateTime Function() _clock;

  bool _enabled = false;
  int _delayMinutesAfterDismissal = 20;
  int _lastPeriod = 7;
  BodockSleepAction _action = BodockSleepAction.displayOff;
  DateTime? _lastTriggeredDate;
  Timer? _timer;
  bool _triggerInFlight = false;
  bool _disposed = false;
  BodockTimeSettings _timeSettings = const BodockTimeSettings();

  @visibleForTesting
  static Duration processCommandTimeout = const Duration(seconds: 15);

  @visibleForTesting
  static Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
  )? processRunnerOverride;

  @visibleForTesting
  static bool? isWindowsOverride;

  @visibleForTesting
  static void resetForTest() {
    processCommandTimeout = const Duration(seconds: 15);
    processRunnerOverride = null;
    isWindowsOverride = null;
  }

  bool get enabled => _enabled;
  int get delayMinutesAfterDismissal => _delayMinutesAfterDismissal;
  int get lastPeriod => _lastPeriod;
  BodockSleepAction get action => _action;
  DateTime? get lastTriggeredDate => _lastTriggeredDate;

  Future<void> loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed) return;
      _enabled = prefs.getBool(_prefEnabled) ?? false;
      _delayMinutesAfterDismissal =
          (prefs.getInt(_prefDelayMinutes) ?? 20).clamp(0, 240);
      _lastPeriod = (prefs.getInt(_prefLastPeriod) ?? 7).clamp(1, 10);
      final rawAction = prefs.getString(_prefAction);
      _action = rawAction == 'suspend'
          ? BodockSleepAction.suspend
          : BodockSleepAction.displayOff;
      notifyListeners();
    } catch (e) {
      debugPrint('[BodockSleepScheduler] Failed to load preferences: $e');
    }
  }

  Future<void> configure({
    bool? enabled,
    int? delayMinutesAfterDismissal,
    int? lastPeriod,
    BodockSleepAction? action,
    BodockTimeSettings? timeSettings,
  }) async {
    if (enabled != null) _enabled = enabled;
    if (delayMinutesAfterDismissal != null) {
      _delayMinutesAfterDismissal = delayMinutesAfterDismissal.clamp(0, 240);
    }
    if (lastPeriod != null) _lastPeriod = lastPeriod.clamp(1, 10);
    if (action != null) _action = action;
    if (timeSettings != null) _timeSettings = timeSettings;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEnabled, _enabled);
      await prefs.setInt(_prefDelayMinutes, _delayMinutesAfterDismissal);
      await prefs.setInt(_prefLastPeriod, _lastPeriod);
      await prefs.setString(
        _prefAction,
        _action == BodockSleepAction.suspend ? 'suspend' : 'displayOff',
      );
    } catch (e) {
      debugPrint('[BodockSleepScheduler] Failed to save preferences: $e');
    }

    if (_disposed) return;
    if (_enabled) {
      start();
    } else {
      stop();
    }
    notifyListeners();
  }

  /// Computes today's scheduled sleep [DateTime] based on [BodockTimeSettings],
  /// returning `null` on weekends (Saturday/Sunday).
  DateTime? computeSleepTimeForDate(
    DateTime date, {
    BodockTimeSettings? settings,
  }) {
    if (date.weekday == DateTime.saturday || date.weekday == DateTime.sunday) {
      return null;
    }
    final activeSettings = settings ?? _timeSettings;
    final slots = BodockBellScheduleCalculator.generatePeriodRanges(
      activeSettings,
      periodCount: _lastPeriod,
    );
    if (slots.isEmpty) return null;
    final dismissalMin = slots.last.endMinutes + _delayMinutesAfterDismissal;
    final safeMinutes = dismissalMin < 0 ? 0 : dismissalMin;
    return DateTime(date.year, date.month, date.day)
        .add(Duration(minutes: safeMinutes));
  }

  DateTime? get nextScheduledSleepAt {
    if (!_enabled) return null;
    final now = _clock();
    final todayTarget = computeSleepTimeForDate(now);
    if (todayTarget != null && todayTarget.isAfter(now)) {
      return todayTarget;
    }
    for (var offset = 1; offset <= 7; offset++) {
      final candidate = now.add(Duration(days: offset));
      final target = computeSleepTimeForDate(candidate);
      if (target != null) return target;
    }
    return null;
  }

  void start() {
    _timer?.cancel();
    if (!_enabled || _disposed) return;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(checkAndTriggerIfDue());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Checks whether the current time has passed today's after-school sleep threshold
  /// and triggers the sleep action once per day.
  Future<bool> checkAndTriggerIfDue() async {
    if (!_enabled || _disposed || _triggerInFlight) return false;
    final now = _clock();
    if (_lastTriggeredDate != null &&
        _lastTriggeredDate!.year == now.year &&
        _lastTriggeredDate!.month == now.month &&
        _lastTriggeredDate!.day == now.day) {
      return false;
    }
    final scheduled = computeSleepTimeForDate(now);
    if (scheduled == null) return false;
    if (now.isBefore(scheduled)) return false;

    _triggerInFlight = true;
    try {
      final ok = await _executor(_action);
      if (ok && !_disposed) {
        _lastTriggeredDate = now;
        notifyListeners();
      }
      return ok;
    } finally {
      _triggerInFlight = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }

  static Future<bool> _defaultPlatformSleepExecutor(
    BodockSleepAction action,
  ) async {
    if (kIsWeb) return false;
    final runner = processRunnerOverride ?? Process.run;
    try {
      if (isWindowsOverride ?? Platform.isWindows) {
        if (action == BodockSleepAction.suspend) {
          final res = await runner(
            'rundll32.exe',
            ['powrprof.dll,SetSuspendState', '0,1,0'],
          ).timeout(processCommandTimeout);
          return res.exitCode == 0;
        }
        final res = await runner(
          'powershell',
          [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            r'(Add-Type -MemberDefinition "[DllImport(""user32.dll"")]public static extern int SendMessage(int hWnd, int hMsg, int wParam, int lParam);" -Name a -PassThru)::SendMessage(-1, 0x0112, 0xF170, 2)',
          ],
        ).timeout(processCommandTimeout);
        return res.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final cmd = action == BodockSleepAction.suspend
            ? ['sleepnow']
            : ['displaysleepnow'];
        final res = await runner('pmset', cmd).timeout(processCommandTimeout);
        return res.exitCode == 0;
      }
      if (Platform.isLinux) {
        final res = await runner(
          action == BodockSleepAction.suspend ? 'systemctl' : 'xset',
          action == BodockSleepAction.suspend
              ? ['suspend']
              : ['dpms', 'force', 'off'],
        ).timeout(processCommandTimeout);
        return res.exitCode == 0;
      }
    } catch (e) {
      debugPrint('[BodockSleepScheduler] OS sleep command failed: $e');
    }
    return false;
  }
}
