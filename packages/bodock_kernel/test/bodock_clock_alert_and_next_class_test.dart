import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ClockDock timer completion alert', () {
    final List<MethodCall> platformCalls = <MethodCall>[];

    setUp(() {
      platformCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets(
      'triggers SystemSound, HapticFeedback, banner, and SnackBar once on finish and resets cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var finishCallbackCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockClockTimerPanel(
                initialTimerSeconds: 2,
                onTimerFinished: () => finishCallbackCount++,
              ),
            ),
          ),
        );

        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsNothing,
        );

        // Start 2-second countdown.
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();

        // Advance 1s -> 00:01, still running, no alert yet.
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('00:01'), findsOneWidget);
        expect(finishCallbackCount, 0);

        // Advance 1s -> 00:00, finishes and triggers alert once.
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(find.text('00:00'), findsOneWidget);
        expect(find.text('시간 종료!'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );
        expect(find.text('타이머가 종료되었습니다!'), findsOneWidget);
        expect(finishCallbackCount, 1);

        final alertSoundCalls = platformCalls
            .where(
              (c) =>
                  c.method == 'SystemSound.play' &&
                  c.arguments == 'SystemSoundType.alert',
            )
            .toList();
        final hapticCalls = platformCalls
            .where((c) => c.method == 'HapticFeedback.vibrate')
            .toList();
        expect(alertSoundCalls.length, 1);
        expect(hapticCalls.length, 1);

        // Additional ticks must NOT re-trigger alerts.
        await tester.pump(const Duration(seconds: 3));
        expect(finishCallbackCount, 1);
        expect(
          platformCalls
              .where(
                (c) =>
                    c.method == 'SystemSound.play' &&
                    c.arguments == 'SystemSoundType.alert',
              )
              .length,
          1,
        );

        // Dismiss banner via 확인 button.
        await tester.tap(
          find.byKey(const Key('bodock_clock_dismiss_alert_button')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsNothing,
        );

        // Restart timer (resets from 0 to 2s) and verify alert fires again once.
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();

        expect(finishCallbackCount, 2);
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );

        // Reset button clears finished banner and restores initial time.
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await tester.pump();
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsNothing,
        );
        expect(find.text('00:02'), findsOneWidget);
      },
    );
  });

  group('BodockBellScheduleCalculator.computeNextClass', () {
    const settings = BodockTimeSettings(); // 1교시 08:40~09:25, 2교시 09:35~10:20, ...
    const samplePeriods = <dynamic>[
      <String, dynamic>{'subject': '국어', 'teacher': '이선생'},
      <String, dynamic>{'subject': '수학', 'teacher': '김선생'},
      <String, dynamic>{'ITRT_CNTNT': '영어'},
      '과학',
      <String, dynamic>{'subject': '사회', 'teacher': '박선생'},
    ];

    test('returns 1st period before school starts on a weekday', () {
      // Friday 08:20
      final next = BodockBellScheduleCalculator.computeNextClass(
        now: DateTime(2026, 12, 18, 8, 20),
        todayPeriods: samplePeriods,
        settings: settings,
      );
      expect(next, isNotNull);
      expect(next!.period, 1);
      expect(next.subject, '국어');
      expect(next.teacher, '이선생');
      expect(next.startText, '08:40');
      expect(next.endText, '09:25');
      expect(next.minutesUntilStart, 20);
    });

    test('returns 2nd period during 1st period', () {
      // Friday 09:00 (1교시 08:40~09:25 진행 중, 2교시 09:35 시작 -> 35분 후)
      final next = BodockBellScheduleCalculator.computeNextClass(
        now: DateTime(2026, 12, 18, 9, 0),
        todayPeriods: samplePeriods,
        settings: settings,
      );
      expect(next, isNotNull);
      expect(next!.period, 2);
      expect(next.subject, '수학');
      expect(next.teacher, '김선생');
      expect(next.startText, '09:35');
      expect(next.endText, '10:20');
      expect(next.minutesUntilStart, 35);
    });

    test('skips blank or raw-JSON period entries and picks next valid class', () {
      final sparsePeriods = <dynamic>[
        '국어',
        '-',
        '{"ok":true}',
        <String, dynamic>{'subject': '체육', 'teacher': '최선생'},
      ];
      final next = BodockBellScheduleCalculator.computeNextClass(
        now: DateTime(2026, 12, 18, 9, 0),
        todayPeriods: sparsePeriods,
        settings: settings,
      );
      expect(next, isNotNull);
      expect(next!.period, 4);
      expect(next.subject, '체육');
      expect(next.teacher, '최선생');
    });

    test('returns null after all classes, on weekends, or with empty data', () {
      expect(
        BodockBellScheduleCalculator.computeNextClass(
          now: DateTime(2026, 12, 18, 16, 0),
          todayPeriods: samplePeriods,
          settings: settings,
        ),
        isNull,
      );
      expect(
        BodockBellScheduleCalculator.computeNextClass(
          now: DateTime(2026, 12, 19, 9, 0), // Saturday
          todayPeriods: samplePeriods,
          settings: settings,
        ),
        isNull,
      );
      expect(
        BodockBellScheduleCalculator.computeNextClass(
          now: DateTime(2026, 12, 18, 9, 0),
          todayPeriods: const <dynamic>[],
          settings: settings,
        ),
        isNull,
      );
    });
  });

  group('TimetableDock next class summary card widget', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    const timetableManifest = BodockModuleManifest(
      id: 'mod-timetable',
      name: 'TimetableDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_next_class_test_');
      abStore = BodockAbSlotStore(tmpDir);
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'displays compact next-class card with subject, period, time range, and minutes remaining',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'periods': [
              <String, dynamic>{'subject': '국어', 'teacher': '이선생'},
              <String, dynamic>{'subject': '수학', 'teacher': '김선생'},
              <String, dynamic>{'subject': '영어', 'teacher': '박선생'},
            ],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: timetableManifest,
                evcRuntime: evcRuntime,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-18T09:00:00',
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_timetable_next_class_card')),
          findsOneWidget,
        );
        expect(find.text('다음 수업'), findsOneWidget);
        expect(find.text('2교시 수학 · 김선생'), findsOneWidget);
        expect(find.text('09:35~10:20'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_timetable_next_class_countdown')),
          findsOneWidget,
        );
        expect(find.text('35분 후'), findsOneWidget);
      },
    );

    testWidgets(
      'hides next-class card when all classes have ended or timetable is empty',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'periods': [
              <String, dynamic>{'subject': '국어'},
              <String, dynamic>{'subject': '수학'},
            ],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: timetableManifest,
                evcRuntime: evcRuntime,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-18T16:30:00',
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_timetable_next_class_card')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'BodockModuleView routes clock natively to BodockClockTimerPanel and shows finish banner after 1m preset',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        const clockManifest = BodockModuleManifest(
          id: 'clock',
          name: 'ClockDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'clock.flutter.BDM',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: clockManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byType(BodockClockTimerPanel), findsOneWidget);
        expect(find.byKey(const Key('bodock_clock_root')), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_clock_preset_1')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 60));
        await tester.pump();

        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );
        expect(find.text('타이머가 종료되었습니다!'), findsOneWidget);
      },
    );
  });
}
