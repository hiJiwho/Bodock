@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('ClockDock timer custom duration reset (T-3)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'resets to custom 02:00 instead of 03:00 after +1분 is pressed while idle',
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

        // Enter custom 2 minutes and apply -> 02:00.
        await tester.enterText(
          find.byKey(const Key('bodock_clock_custom_min_input')),
          '2',
        );
        await tester.tap(find.byKey(const Key('bodock_clock_custom_min_apply')));
        await _pumpBounded(tester);
        expect(find.text('02:00'), findsOneWidget);

        // Add +1분 -> 03:00 (must NOT mark 3분 preset as selected).
        await tester.tap(find.byKey(const Key('bodock_clock_add_min_button')));
        await _pumpBounded(tester);
        expect(find.text('03:00'), findsOneWidget);
        final preset3Chip = tester.widget<ChoiceChip>(
          find.byKey(const Key('bodock_clock_preset_3')),
        );
        expect(preset3Chip.selected, isFalse);

        // Reset -> restores custom base 02:00 instead of 03:00.
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        expect(find.text('02:00'), findsOneWidget);
      },
    );

    testWidgets(
      'resets to custom 02:00 after starting, ticking, adding +1분, and confirming reset',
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

        // Select 3분 preset first, then override with direct custom input 2분.
        await tester.tap(find.byKey(const Key('bodock_clock_preset_3')));
        await _pumpBounded(tester);
        expect(find.text('03:00'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('bodock_clock_custom_min_input')),
          '2',
        );
        await tester.tap(find.byKey(const Key('bodock_clock_custom_min_apply')));
        await _pumpBounded(tester);
        expect(find.text('02:00'), findsOneWidget);

        // Start, tick 5 seconds (01:55), then add +1분 (02:55).
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
        expect(find.text('01:55'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_clock_add_min_button')));
        await tester.pump();
        expect(find.text('02:55'), findsOneWidget);

        // Click reset -> confirm dialog -> restores custom 02:00.
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        expect(find.byKey(const Key('bodock_timer_reset_confirm')), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_timer_reset_confirm')));
        await _pumpBounded(tester);
        expect(find.text('02:00'), findsOneWidget);
      },
    );

    testWidgets(
      'persists custom base duration across remount and resets back to 02:00',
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

        await tester.enterText(
          find.byKey(const Key('bodock_clock_custom_min_input')),
          '2',
        );
        await tester.tap(find.byKey(const Key('bodock_clock_custom_min_apply')));
        await _pumpBounded(tester);
        await tester.tap(find.byKey(const Key('bodock_clock_add_min_button')));
        await _pumpBounded(tester);
        expect(find.text('03:00'), findsOneWidget);

        // Unmount and remount panel.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await _pumpBounded(tester);
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: BodockClockTimerPanel()),
          ),
        );
        await _pumpBounded(tester);
        expect(find.text('03:00'), findsOneWidget);

        // Reset still returns to persisted custom base 02:00.
        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        expect(find.text('02:00'), findsOneWidget);
      },
    );

    testWidgets(
      'preset selection still resets back to the selected preset (03:00)',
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

        await tester.tap(find.byKey(const Key('bodock_clock_preset_3')));
        await _pumpBounded(tester);
        expect(find.text('03:00'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('02:58'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_clock_reset_button')));
        await _pumpBounded(tester);
        await tester.tap(find.byKey(const Key('bodock_timer_reset_confirm')));
        await _pumpBounded(tester);

        expect(find.text('03:00'), findsOneWidget);
      },
    );
  });
}
