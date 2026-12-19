import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ClockDock chime toggle, persistence & visual highlight', () {
    final List<MethodCall> platformCalls = <MethodCall>[];

    setUp(() {
      platformCalls.clear();
      SharedPreferences.setMockInitialValues(<String, Object>{});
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
      'plays chime + highlights visually when sound is ON, suppresses chime when OFF, and persists sound setting',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var chimeCount = 0;
        var finishCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockClockTimerPanel(
                initialTimerSeconds: 1,
                onTimerFinished: () => finishCount++,
                onChimePlayed: () => chimeCount++,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Default sound is ON
        expect(find.text('종소리 켜짐'), findsOneWidget);

        // Start 1s timer and let it finish
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(finishCount, 1);
        expect(chimeCount, 1);
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );
        final highlightContainer = tester.widget<AnimatedContainer>(
          find.byKey(const Key('bodock_clock_finished_highlight')),
        );
        final highlightDecoration =
            highlightContainer.decoration! as BoxDecoration;
        expect(highlightDecoration.border, isNotNull);

        // Toggle sound OFF -> persists in SharedPreferences
        await tester.tap(find.byKey(const Key('bodock_clock_sound_toggle')));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('종소리 꺼짐'), findsOneWidget);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(kBodockClockSoundEnabledKey), isFalse);

        // Restart 1s timer with sound OFF -> visual finish triggers, chime does NOT
        platformCalls.clear();
        await tester.tap(find.byKey(const Key('bodock_clock_toggle_button')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(finishCount, 2);
        expect(chimeCount, 1);
        expect(
          platformCalls.where(
            (c) =>
                c.method == 'SystemSound.play' &&
                c.arguments == 'SystemSoundType.alert',
          ),
          isEmpty,
        );
        expect(
          find.byKey(const Key('bodock_clock_finished_banner')),
          findsOneWidget,
        );

        // Remount widget and verify sound OFF setting was restored
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: BodockClockTimerPanel(
                key: ValueKey('remounted'),
                initialTimerSeconds: 5,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('종소리 꺼짐'), findsOneWidget);
      },
    );
  });
}
