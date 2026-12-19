import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ClockDock native routing & finish alert regression', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    final List<MethodCall> platformCalls = <MethodCall>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_clock_route_');
      abStore = BodockAbSlotStore(tmpDir);
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      platformCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'mod-clock routes natively to BodockClockTimerPanel even with EVC runtime and fires finish alert',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const clockManifest = BodockModuleManifest(
          id: 'mod-clock',
          name: 'ClockDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:clock/main.dart',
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
        await tester.pump(const Duration(milliseconds: 100));

        // Renders native BodockClockTimerPanel (not EVC scaffold).
        expect(find.byType(BodockClockTimerPanel), findsOneWidget);
        expect(find.text('1분'), findsOneWidget);
        expect(find.text('5분'), findsOneWidget);
        expect(find.text('10분'), findsOneWidget);

        // Select 1분 preset and start countdown.
        await tester.tap(find.text('1분'));
        await tester.pump();
        await tester.tap(find.text('시작'));
        await tester.pump();

        // Advance 60 seconds so the 1분 preset reaches 00:00.
        await tester.pump(const Duration(seconds: 60));
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );
        expect(find.text('타이머가 종료되었습니다!'), findsOneWidget);

        final alertSounds = platformCalls.where(
          (c) =>
              c.method == 'SystemSound.play' &&
              c.arguments == 'SystemSoundType.alert',
        );
        final haptics = platformCalls.where(
          (c) => c.method == 'HapticFeedback.vibrate',
        );
        expect(alertSounds.length, 1);
        expect(haptics.length, 1);
      },
    );

    testWidgets(
      'canonical clock id routes natively to BodockClockTimerPanel',
      (tester) async {
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const canonicalClock = BodockModuleManifest(
          id: 'clock',
          name: 'ClockDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:clock/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: canonicalClock,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(BodockClockTimerPanel), findsOneWidget);
      },
    );
  });

  group('BodockTaskQuickParser unit tests', () {
    // 2026-04-15 is a Wednesday.
    final anchor = DateTime(2026, 4, 15, 9, 0);

    test('parses relative day + subject + title', () {
      final p = BodockTaskQuickParser.parse('내일 수학 시험 준비', now: anchor);
      expect(p.subject, '수학');
      expect(p.dday, 'D-1');
      expect(p.title, '시험 준비');
      expect(p.priority, isNull);
    });

    test('parses 오늘 + subject + title', () {
      final p = BodockTaskQuickParser.parse('오늘 과학 숙제', now: anchor);
      expect(p.subject, '과학');
      expect(p.dday, 'D-Day');
      expect(p.title, '숙제');
    });

    test('parses 모레 and 글피', () {
      final p1 = BodockTaskQuickParser.parse('모레 국어 보고서', now: anchor);
      expect(p1.subject, '국어');
      expect(p1.dday, 'D-2');
      expect(p1.title, '보고서');

      final p2 = BodockTaskQuickParser.parse('글피 영어 단어 암기', now: anchor);
      expect(p2.subject, '영어');
      expect(p2.dday, 'D-3');
      expect(p2.title, '단어 암기');
    });

    test('parses weekday + period + subject', () {
      // Anchor is Wednesday -> Friday is +2 days.
      final p = BodockTaskQuickParser.parse('금요일 3교시 영어 발표', now: anchor);
      expect(p.subject, '영어');
      expect(p.dday, 'D-2');
      expect(p.title, '3교시 발표');
    });

    test('parses 다음주 weekday', () {
      // Anchor is Wed Apr 15 -> next Monday Apr 20 is +5 days.
      final p = BodockTaskQuickParser.parse('다음주 월요일 역사 수행평가', now: anchor);
      expect(p.subject, '역사');
      expect(p.dday, 'D-5');
      expect(p.title, '수행평가');
    });

    test('parses M월 D일 and explicit D-N', () {
      final p1 = BodockTaskQuickParser.parse('4월 20일 미술 작품 제출', now: anchor);
      expect(p1.subject, '미술');
      expect(p1.dday, 'D-5');
      expect(p1.title, '작품 제출');

      final p2 = BodockTaskQuickParser.parse('d-2 정보 코딩 과제', now: anchor);
      expect(p2.subject, '정보');
      expect(p2.dday, 'D-2');
      expect(p2.title, '코딩 과제');
    });

    test('parses 긴급/중요 priority keyword', () {
      final p = BodockTaskQuickParser.parse('긴급 내일 수학 쪽지시험', now: anchor);
      expect(p.priority, '높음');
      expect(p.subject, '수학');
      expect(p.dday, 'D-1');
      expect(p.title, '쪽지시험');
    });

    test('preserves original text when no tokens match or only tokens exist', () {
      final plain = BodockTaskQuickParser.parse('교실 청소 당번 확인', now: anchor);
      expect(plain.subject, isNull);
      expect(plain.dday, isNull);
      expect(plain.title, '교실 청소 당번 확인');
      expect(plain.hasDetectedFields, isFalse);

      final onlyTokens = BodockTaskQuickParser.parse('내일 수학', now: anchor);
      expect(onlyTokens.subject, '수학');
      expect(onlyTokens.dday, 'D-1');
      expect(onlyTokens.title, '내일 수학');
    });
  });

  group('TaskDock quick input & clear completed widget tests', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_taskdock_test_');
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
      'quick natural-language input shows live preview, auto-fills subject/D-Day, and clears completed tasks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const taskManifest = BodockModuleManifest(
          id: 'mod-taskdock',
          name: 'TaskDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:assessment/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: taskManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter natural-language input in title field.
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_title_input')),
          '내일 수학 시험 준비',
        );
        await tester.pump();

        expect(
          find.byKey(const Key('bodock_assessment_quick_parse_preview')),
          findsOneWidget,
        );
        expect(find.text('자동 인식: 과목 수학 · 기한 D-1'), findsOneWidget);

        // Add the parsed task.
        await tester.tap(find.text('추가'));
        await tester.pumpAndSettle();

        expect(find.text('시험 준비'), findsOneWidget);
        expect(find.text('수학'), findsWidgets);
        expect(find.text('D-1'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_assessment_clear_done_button')),
          findsNothing,
        );

        // Add a second task so we can verify partial clear.
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_title_input')),
          '오늘 과학 숙제',
        );
        await tester.pump();
        await tester.tap(find.text('추가'));
        await tester.pumpAndSettle();

        expect(find.text('숙제'), findsOneWidget);
        expect(find.text('D-Day'), findsOneWidget);

        // Mark first checkbox (top item: '숙제') as done.
        await tester.tap(find.byType(Checkbox).first);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_assessment_clear_done_button')),
          findsOneWidget,
        );
        expect(find.text('완료 삭제 (1)'), findsOneWidget);

        // Tap clear completed -> completed task removed, active task remains.
        await tester.tap(
          find.byKey(const Key('bodock_assessment_clear_done_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('숙제'), findsNothing);
        expect(find.text('시험 준비'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_assessment_clear_done_button')),
          findsNothing,
        );
      },
    );
  });
}
