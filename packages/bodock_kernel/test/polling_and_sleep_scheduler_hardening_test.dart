import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/src/runtime/bodock_native_window_launcher_io.dart';
import 'package:bodock_kernel/src/services/sleep_scheduler_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubDetachedProcess implements Process {
  _StubDetachedProcess(this.pid);

  @override
  final int pid;

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Risk A: BodockNativeWindowLauncher polling & timeout hardening', () {
    setUp(BodockNativeWindowLauncher.resetForTest);
    tearDown(BodockNativeWindowLauncher.resetForTest);

    test('default isProcessAliveTimeout is 2s and resetForTest restores defaults', () {
      expect(
        BodockNativeWindowLauncher.isProcessAliveTimeout,
        const Duration(seconds: 2),
      );
      BodockNativeWindowLauncher.isProcessAliveTimeout =
          const Duration(milliseconds: 50);
      BodockNativeWindowLauncher.resetForTest();
      expect(
        BodockNativeWindowLauncher.isProcessAliveTimeout,
        const Duration(seconds: 2),
      );
    });

    test('pollActiveProcesses skips re-entrant calls while previous poll is in flight', () async {
      BodockNativeWindowLauncher.executablePathOverride = '/fake/bodock.exe';
      BodockNativeWindowLauncher.processStarterOverride =
          (exe, args, {mode = ProcessStartMode.normal}) async =>
              _StubDetachedProcess(4242);

      var aliveChecks = 0;
      final gate = Completer<bool>();
      BodockNativeWindowLauncher.isProcessAliveOverride = (pid) {
        aliveChecks++;
        return gate.future;
      };

      final launched = await BodockNativeWindowLauncher.launch(
        moduleId: 'mod-timer',
      );
      expect(launched.launched, isTrue);
      expect(BodockNativeWindowLauncher.openModuleIds.value, contains('mod-timer'));

      final firstPoll = BodockNativeWindowLauncher.pollActiveProcesses();
      final secondPoll = BodockNativeWindowLauncher.pollActiveProcesses();
      await secondPoll;
      expect(aliveChecks, 1);

      gate.complete(false);
      await firstPoll;
      expect(BodockNativeWindowLauncher.openModuleIds.value, isEmpty);
    });

    test('isProcessAlive timeout keeps PID tracked instead of hanging poll loop', () async {
      BodockNativeWindowLauncher.executablePathOverride = '/fake/bodock.exe';
      BodockNativeWindowLauncher.processStarterOverride =
          (exe, args, {mode = ProcessStartMode.normal}) async =>
              _StubDetachedProcess(5151);
      BodockNativeWindowLauncher.isProcessAliveTimeout =
          const Duration(milliseconds: 30);
      BodockNativeWindowLauncher.isProcessAliveOverride =
          (_) => Completer<bool>().future;

      final launched = await BodockNativeWindowLauncher.launch(
        moduleId: 'mod-clock',
      );
      expect(launched.launched, isTrue);

      await BodockNativeWindowLauncher.pollActiveProcesses();
      // Timeout falls back to alive=true and releases _pollingInFlight.
      expect(BodockNativeWindowLauncher.openModuleIds.value, contains('clock'));

      // Subsequent poll runs cleanly once _pollingInFlight is released.
      BodockNativeWindowLauncher.isProcessAliveOverride = (_) async => false;
      await BodockNativeWindowLauncher.pollActiveProcesses();
      expect(BodockNativeWindowLauncher.openModuleIds.value, isEmpty);
    });
  });

  group('Risk B: BodockSleepScheduler concurrency, dispose, and timeout hardening', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      BodockSleepScheduler.resetForTest();
    });
    tearDown(BodockSleepScheduler.resetForTest);

    test('prevents duplicate concurrent triggers while executor is in flight', () async {
      var executorCalls = 0;
      final gate = Completer<bool>();
      final scheduler = BodockSleepScheduler(
        clock: () => DateTime(2026, 12, 23, 18, 0), // Wednesday after dismissal
        executor: (_) {
          executorCalls++;
          return gate.future;
        },
      );
      await scheduler.configure(
        enabled: true,
        delayMinutesAfterDismissal: 0,
        lastPeriod: 1,
        action: BodockSleepAction.displayOff,
      );

      final first = scheduler.checkAndTriggerIfDue();
      final second = await scheduler.checkAndTriggerIfDue();
      expect(second, isFalse);
      expect(executorCalls, 1);

      gate.complete(true);
      expect(await first, isTrue);
      expect(executorCalls, 1);
      scheduler.dispose();
    });

    test('does not throw if disposed while executor is awaiting completion', () async {
      final gate = Completer<bool>();
      var notifications = 0;
      final scheduler = BodockSleepScheduler(
        clock: () => DateTime(2026, 12, 23, 18, 0),
        executor: (_) => gate.future,
      );
      scheduler.addListener(() => notifications++);
      await scheduler.configure(
        enabled: true,
        delayMinutesAfterDismissal: 0,
        lastPeriod: 1,
        action: BodockSleepAction.displayOff,
      );
      final beforeNotifications = notifications;

      final pending = scheduler.checkAndTriggerIfDue();
      scheduler.dispose();
      gate.complete(true);

      expect(await pending, isTrue);
      expect(notifications, beforeNotifications);
    });

    test('default Windows displayOff passes -NonInteractive and honors 15s process timeout', () async {
      expect(
        BodockSleepScheduler.processCommandTimeout,
        const Duration(seconds: 15),
      );

      List<String>? capturedArgs;
      BodockSleepScheduler.isWindowsOverride = true;
      BodockSleepScheduler.processRunnerOverride = (exe, args) async {
        expect(exe, 'powershell');
        capturedArgs = args;
        return ProcessResult(7001, 0, '', '');
      };

      final scheduler = BodockSleepScheduler(
        clock: () => DateTime(2026, 12, 23, 18, 0),
      );
      await scheduler.configure(
        enabled: true,
        delayMinutesAfterDismissal: 0,
        lastPeriod: 1,
        action: BodockSleepAction.displayOff,
      );

      expect(await scheduler.checkAndTriggerIfDue(), isTrue);
      expect(capturedArgs, contains('-NoProfile'));
      expect(capturedArgs, contains('-NonInteractive'));
      scheduler.dispose();

      // Verify timeout returns false cleanly without hanging.
      BodockSleepScheduler.processCommandTimeout =
          const Duration(milliseconds: 30);
      BodockSleepScheduler.processRunnerOverride =
          (_, _) => Completer<ProcessResult>().future;

      final timeoutScheduler = BodockSleepScheduler(
        clock: () => DateTime(2026, 12, 23, 18, 0),
      );
      await timeoutScheduler.configure(
        enabled: true,
        delayMinutesAfterDismissal: 0,
        lastPeriod: 1,
        action: BodockSleepAction.displayOff,
      );
      expect(await timeoutScheduler.checkAndTriggerIfDue(), isFalse);
      timeoutScheduler.dispose();
    });
  });
}
