@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('W5: ClockDock timer pause, resume & reset confirmation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'start -> pause stops countdown and restores 시작 -> resume -> reset confirm restores 05:00',
      (tester) async {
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

        expect(find.text('05:00'), findsOneWidget);
        expect(find.text('시작'), findsOneWidget);

        // 1. Start timer
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        expect(find.text('일시정지'), findsOneWidget);
        expect(find.text('진행 중'), findsOneWidget);

        // Tick 3 seconds -> 04:57
        await tester.pump(const Duration(seconds: 3));
        expect(find.text('04:57'), findsOneWidget);

        // 2. Pause timer -> label returns to '시작' and countdown stops
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        expect(find.text('시작'), findsOneWidget);
        expect(find.text('대기 중'), findsOneWidget);

        // Advance 4 more seconds while paused -> must stay at 04:57
        await tester.pump(const Duration(seconds: 4));
        expect(find.text('04:57'), findsOneWidget);

        // 3. Resume timer -> ticks down 2 seconds to 04:55
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        expect(find.text('일시정지'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('04:55'), findsOneWidget);

        // 4. Tap reset -> confirmation dialog opens; cancel keeps running
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        expect(find.text('타이머 초기화'), findsOneWidget);
        expect(find.byKey(const Key('bodock_timer_reset_confirm')), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_timer_reset_cancel')));
        await _pumpBounded(tester);
        expect(find.text('타이머 초기화'), findsNothing);
        expect(find.text('일시정지'), findsOneWidget);

        // 5. Tap reset again -> confirm restores 05:00 & idle state
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        await tester.tap(find.byKey(const Key('bodock_timer_reset_confirm')));
        await _pumpBounded(tester);

        expect(find.text('05:00'), findsOneWidget);
        expect(find.text('시작'), findsOneWidget);
        expect(find.text('대기 중'), findsOneWidget);
      },
    );
  });
}
