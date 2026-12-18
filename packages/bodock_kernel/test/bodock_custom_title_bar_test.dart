import 'dart:ui' show PointerDeviceKind;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockCustomTitleBar', () {
    testWidgets('renders title, keys, default height 40, tooltips, and no minimize button',
        (tester) async {
      var maximizeTapped = false;
      var closeTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: 'ClockDock',
              subtitle: '실시간 시계',
              leading: const Icon(Icons.schedule_rounded, size: 18),
              badge: const Text('BETA'),
              isMaximized: false,
              onToggleMaximize: () => maximizeTapped = true,
              onClose: () => closeTapped = true,
            ),
          ),
        ),
      );

      final barFinder = find.byKey(const Key('bodock_titlebar'));
      final maxFinder = find.byKey(const Key('bodock_titlebar_maximize'));
      final closeFinder = find.byKey(const Key('bodock_titlebar_close'));

      expect(barFinder, findsOneWidget);
      expect(maxFinder, findsOneWidget);
      expect(closeFinder, findsOneWidget);
      expect(tester.getSize(barFinder).height, 40);

      expect(find.text('ClockDock'), findsOneWidget);
      expect(find.text('실시간 시계'), findsOneWidget);
      expect(find.text('BETA'), findsOneWidget);

      // Verify tooltips
      expect(find.byTooltip('최대화'), findsOneWidget);
      expect(find.byTooltip('복원'), findsNothing);
      expect(find.byTooltip('닫기 (Esc)'), findsOneWidget);

      // Strictly NO minimize button
      expect(find.byTooltip('최소화'), findsNothing);
      expect(find.byIcon(Icons.minimize), findsNothing);
      expect(find.byIcon(Icons.minimize_rounded), findsNothing);

      // Verify callbacks
      await tester.tap(maxFinder);
      await tester.pump();
      expect(maximizeTapped, isTrue);

      await tester.tap(closeFinder);
      await tester.pump();
      expect(closeTapped, isTrue);
    });

    testWidgets('shows 복원 tooltip when isMaximized is true and supports double-tap on drag region',
        (tester) async {
      var toggleCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: 'TimetableDock',
              isMaximized: true,
              onToggleMaximize: () => toggleCount++,
              onClose: () {},
            ),
          ),
        ),
      );

      expect(find.byTooltip('복원'), findsOneWidget);
      expect(find.byTooltip('최대화'), findsNothing);

      final dragRegion = find.byKey(const Key('bodock_titlebar_drag_region'));
      expect(dragRegion, findsOneWidget);
      await tester.tap(dragRegion);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(dragRegion);
      await tester.pumpAndSettle();
      expect(toggleCount, 1);
    });

    testWidgets('respects showMaximize: false, showClose: false, and actions slot',
        (tester) async {
      var actionPressed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: 'EatDock',
              showMaximize: false,
              showClose: false,
              actions: [
                IconButton(
                  key: const Key('custom_action_btn'),
                  onPressed: () => actionPressed = true,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('bodock_titlebar')), findsOneWidget);
      expect(find.byKey(const Key('bodock_titlebar_maximize')), findsNothing);
      expect(find.byKey(const Key('bodock_titlebar_close')), findsNothing);
      expect(find.byKey(const Key('custom_action_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('custom_action_btn')));
      await tester.pump();
      expect(actionPressed, isTrue);
    });

    testWidgets('close button turns red with white icon on hover', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: 'HoverTest',
              onClose: () {},
            ),
          ),
        ),
      );

      final closeFinder = find.byKey(const Key('bodock_titlebar_close'));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await tester.pump();
      await gesture.moveTo(tester.getCenter(closeFinder));
      await tester.pumpAndSettle();

      final container = tester.widget<AnimatedContainer>(
        find.descendant(
          of: closeFinder,
          matching: find.byType(AnimatedContainer),
        ),
      );
      final decoration = container.decoration as BoxDecoration?;
      expect(decoration?.color, const Color(0xFFE81123));

      final icon = tester.widget<Icon>(
        find.descendant(
          of: closeFinder,
          matching: find.byType(Icon),
        ),
      );
      expect(icon.color, Colors.white);
    });
  });
}
