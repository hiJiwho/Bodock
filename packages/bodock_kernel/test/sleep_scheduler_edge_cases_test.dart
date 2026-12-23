import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('BodockSleepScheduler dispose, clamping & midnight overflow guards', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      BodockSleepScheduler.resetForTest();
    });

    tearDown(() {
      BodockSleepScheduler.resetForTest();
    });

    test('rolls over past midnight cleanly instead of wrapping into 23:xx', () async {
      final scheduler = BodockSleepScheduler(
        executor: (_) async => true,
        clock: () => DateTime(2026, 12, 21, 10, 0),
      );
      addTearDown(scheduler.dispose);

      // 5th period starting at 18:00 with 45m lessons and 10m breaks ends at 22:25 (1345 min);
      // +120m delay = 1465 min = next day 00:25 (not clamped to 23:25).
      const lateSettings = BodockTimeSettings(
        firstPeriodStart: '18:00',
        lessonDuration: 45,
        breakDuration: 10,
        lunchAfterPeriod: 10,
        lunchDuration: 0,
      );
      await scheduler.configure(
        enabled: true,
        lastPeriod: 5,
        delayMinutesAfterDismissal: 120,
        timeSettings: lateSettings,
      );

      final sleepAt = scheduler.computeSleepTimeForDate(DateTime(2026, 12, 21));
      expect(sleepAt, equals(DateTime(2026, 12, 22, 0, 25)));
    });

    test('loadPreferences clamps out-of-range persisted delay and lastPeriod', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_sleep_scheduler_enabled_v1': true,
        'bodock_sleep_scheduler_delay_min_v1': 999,
        'bodock_sleep_scheduler_last_period_v1': -5,
      });

      final scheduler = BodockSleepScheduler(executor: (_) async => true);
      addTearDown(scheduler.dispose);

      await scheduler.loadPreferences();
      expect(scheduler.delayMinutesAfterDismissal, 240);
      expect(scheduler.lastPeriod, 1);
    });

    test('disposing during async loadPreferences/configure does not throw or start timer', () async {
      final scheduler = BodockSleepScheduler(executor: (_) async => true);
      var notifications = 0;
      scheduler.addListener(() => notifications++);

      final loadFuture = scheduler.loadPreferences();
      final cfgFuture = scheduler.configure(enabled: true, delayMinutesAfterDismissal: 10);
      scheduler.dispose();

      await expectLater(loadFuture, completes);
      await expectLater(cfgFuture, completes);
      scheduler.start();
      expect(notifications, 0);
    });
  });
}
