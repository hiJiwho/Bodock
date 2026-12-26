@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('1) ClockDock: persistence, custom minutes, 1/100s stopwatch', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets('persists custom minutes and restores after reopening panel', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BodockClockTimerPanel()),
        ),
      );
      await _pumpBounded(tester);

      // Enter custom minutes (7) and apply
      await tester.enterText(
        find.byKey(const Key('bodock_clock_custom_min_input')),
        '7',
      );
      await tester.tap(find.byKey(const Key('bodock_clock_custom_min_apply')));
      await _pumpBounded(tester);

      expect(find.text('07:00'), findsOneWidget);

      // Start timer and tick 2 seconds -> 06:58
      await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('06:58'), findsOneWidget);

      // Pause so remaining is deterministic, then unmount & remount
      await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
      await _pumpBounded(tester);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpBounded(tester);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BodockClockTimerPanel()),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text('06:58'), findsOneWidget);
    });

    testWidgets('stopwatch displays 1/100s precision and persists laps', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BodockClockTimerPanel()),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.byKey(const Key('bodock_clock_mode_stopwatch')));
      await _pumpBounded(tester);

      expect(find.text('00:00.00'), findsOneWidget);

      // Start stopwatch, advance 240ms -> 00:00.24
      await tester.tap(find.byKey(const Key('bodock_stopwatch_toggle_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      final swText = tester
          .widget<Text>(find.byKey(const Key('bodock_clock_stopwatch_display')))
          .data!;
      expect(RegExp(r'^\d{2}:\d{2}\.\d{2}$').hasMatch(swText), isTrue);
      expect(swText, isNot('00:00.00'));

      // Pause and record lap
      await tester.tap(find.byKey(const Key('bodock_stopwatch_toggle_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('bodock_stopwatch_lap_button')));
      await _pumpBounded(tester);

      expect(find.textContaining('#1 · '), findsOneWidget);

      // Unmount & remount: stopwatch mode and elapsed value are restored
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await _pumpBounded(tester);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BodockClockTimerPanel()),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text(swText), findsOneWidget);
      expect(find.textContaining('#1 · '), findsOneWidget);
    });
  });

  group('2) EatDock: weekend next-school-day alignment & full allergens', () {
    testWidgets(
      'aligns weekend label to next school day and shows all >8 allergen chips with names',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 12 distinct allergen codes (1..12) to verify take(8) restriction is removed
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'ymd': '20261221',
            'requestedYmd': '20261219',
            'isExactDate': false,
            'dateLabel': '12월 21일 (월) 급식 · 오늘은 주말',
            'origin': 'neis',
            'calories': '820 Kcal',
            'dishes': <String>[
              '모둠비빔밥 (1.2.3.4.5.6)',
              '해물된장국 (7.8.9.10.11.12)',
            ],
          }),
        });
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.initialize());

        const mealManifest = BodockModuleManifest(
          id: 'mod-meal',
          name: 'EatDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: mealManifest,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-19T12:00:00', // Saturday
                },
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        // Weekend substituted title reflects next school day instead of "오늘의 급식"
        expect(find.textContaining('다음 등원일 급식'), findsOneWidget);
        expect(find.textContaining('12월 21일 (월)'), findsWidgets);
        expect(find.text('오늘의 급식 (NEIS)'), findsNothing);

        // All 12 allergen filter chips are shown (no take(8) truncation)
        for (var code = 1; code <= 12; code++) {
          expect(
            find.byKey(Key('bodock_meal_allergen_chip_$code')),
            findsOneWidget,
          );
        }
        // Per-dish allergen badges show Korean names (including 5th & 6th allergens, no take(4))
        expect(find.text('밀'), findsOneWidget);
        expect(find.text('토마토'), findsOneWidget);
      },
    );
  });

  group('3) TimetableDock: weekend label & BodockTimeSettings edit/save', () {
    testWidgets(
      'shows weekend label on Saturday and persists edited BodockTimeSettings',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(<String, dynamic>{
            'origin': 'neis',
            'periods': <String>['국어', '수학'],
          }),
        });
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.initialize());

        const timetableManifest = BodockModuleManifest(
          id: 'mod-timetable',
          name: 'TimetableDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: timetableManifest,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-19T10:00:00', // Saturday
                },
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        // Switch to daily tab -> shows weekend label
        await tester.tap(find.byKey(const Key('bodock_timetable_daily_tab')));
        await _pumpBounded(tester);
        expect(find.textContaining('오늘 시간표 (주말)'), findsOneWidget);

        // Open bell schedule settings dialog and edit 1st period start & lesson duration
        await tester.tap(
          find.byKey(const Key('bodock_timetable_settings_button')),
        );
        await _pumpBounded(tester);
        expect(
          find.byKey(const Key('bodock_time_settings_dialog')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('bodock_ts_first_period_start')),
          '09:00',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_ts_lesson_duration')),
          '50',
        );
        await _pumpBounded(tester);

        // Live preview updates to 09:00~09:50
        expect(find.textContaining('1교시 09:00~09:50'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('bodock_time_settings_save_button')),
        );
        await _pumpBounded(tester);

        expect(manager.timeSettings['firstPeriodStart'], '09:00');
        expect(manager.timeSettings['lessonDuration'], 50);
        expect(find.text('교시 시정표를 저장했습니다.'), findsOneWidget);
      },
    );
  });

  group('4) RandomDock: native routing, roster, groups (2~5), history save', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_random_test_');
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

    test('mod-randomdock / random / randomdock are native integrated modules', () {
      expect(bodockIsNativeIntegratedModule('mod-randomdock'), isTrue);
      expect(bodockIsNativeIntegratedModule('randomdock'), isTrue);
      expect(bodockIsNativeIntegratedModule('random'), isTrue);
    });

    testWidgets(
      'routes mod-randomdock directly to BodockRandomDicePanel, saves roster/history, and shuffles 2~5 groups',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.initialize());

        const randomManifest = BodockModuleManifest(
          id: 'mod-randomdock',
          name: 'RandomDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: randomManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        expect(find.byType(BodockRandomDicePanel), findsOneWidget);

        // Open roster editor and save 6 students
        await tester.tap(find.byKey(const Key('bodock_random_roster_toggle')));
        await _pumpBounded(tester);
        await tester.enterText(
          find.byKey(const Key('bodock_random_roster_input')),
          '김민준, 이서연, 박도윤, 최지우, 정하준, 한소율',
        );
        await tester.tap(find.byKey(const Key('bodock_random_roster_save')));
        await _pumpBounded(tester);

        expect(find.textContaining('학생 명단 (6명 저장됨)'), findsOneWidget);

        // Pick a student and verify history is recorded
        await tester.tap(find.byKey(const Key('bodock_random_pick_button')));
        await _pumpBounded(tester);
        expect(
          find.byKey(const Key('bodock_random_history_header')),
          findsOneWidget,
        );

        // Switch to Group Assignment mode and shuffle into 3 groups
        await tester.tap(find.byKey(const Key('bodock_random_mode_groups')));
        await _pumpBounded(tester);
        await tester.tap(find.byKey(const Key('bodock_random_group_count_3')));
        await _pumpBounded(tester);
        await tester.tap(
          find.byKey(const Key('bodock_random_group_shuffle_button')),
        );
        await _pumpBounded(tester);

        expect(find.byKey(const Key('bodock_random_group_card_1')), findsOneWidget);
        expect(find.byKey(const Key('bodock_random_group_card_2')), findsOneWidget);
        expect(find.byKey(const Key('bodock_random_group_card_3')), findsOneWidget);

        // Remount fresh panel -> roster & pick history are restored from SharedPreferences
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await _pumpBounded(tester);
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: BodockRandomDicePanel()),
          ),
        );
        await _pumpBounded(tester);

        expect(find.textContaining('학생 명단 (6명 저장됨)'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_random_history_header')),
          findsOneWidget,
        );
      },
    );
  });

  group('5) PenDock: description alignment', () {
    test('PenDock brand tagline & built-in description match implemented features', () {
      final brand = BodockPluginBrand.registry['mod-pendock'];
      expect(brand, isNotNull);
      expect(brand!.tagline, contains('1·2·4분할'));
      expect(brand.tagline, contains('도형'));
      expect(brand.tagline, contains('레이저'));
    });
  });
}
