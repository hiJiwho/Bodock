import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Defect 2-A: Board ClockDock before-school & period determination', () {
    LauncherItem buildClockWidgetItem() => const LauncherItem(
          id: 4301,
          title: 'ClockDock',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          url: 'widget://bodock_big_clock',
          packageName: 'bodock.module.mod-clock',
          spanX: 4,
          spanY: 2,
          colorValue: 0xFF38BDF8,
        );

    testWidgets(
        'Monday 00:07:16 (UTC-flagged KST) shows 등교 전 and 0%, never 1교시 종료까지',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      // Mirrors `DateTime.now().toUtc().add(const Duration(hours: 9))` at 00:07:16 KST
      final mondayAfterMidnightUtcFlag = DateTime.utc(2026, 12, 21, 0, 7, 16);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 180,
              child: WebWidgetCard(
                item: buildClockWidgetItem(),
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                manager: manager,
                now: mondayAfterMidnightUtcFlag,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('등교 전'), findsWidgets);
      expect(find.textContaining('1교시 종료까지'), findsNothing);
      expect(find.textContaining('38%'), findsNothing);
    });

    testWidgets('Monday 00:09 local DateTime also shows 등교 전', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final mondayLocal = DateTime(2026, 12, 21, 0, 9, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 180,
              child: WebWidgetCard(
                item: buildClockWidgetItem(),
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                manager: manager,
                now: mondayLocal,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('등교 전'), findsWidgets);
      expect(find.textContaining('1교시 종료까지'), findsNothing);
    });

    testWidgets('Sunday 23:58 shows weekend state', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final sundayNight = DateTime.utc(2026, 12, 20, 23, 58, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 180,
              child: WebWidgetCard(
                item: buildClockWidgetItem(),
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                manager: manager,
                now: sundayNight,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('주말'), findsWidgets);
    });

    testWidgets('Monday 09:00 during period 1 shows 1교시 종료까지', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final mondayPeriod1 = DateTime.utc(2026, 12, 21, 9, 0, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 180,
              child: WebWidgetCard(
                item: buildClockWidgetItem(),
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                manager: manager,
                now: mondayPeriod1,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('1교시 종료까지'), findsOneWidget);
    });

    test('BodockTimeSettings.fromJson parses Map-form periodStartTimes', () {
      final settings = BodockTimeSettings.fromJson(const <String, dynamic>{
        'firstPeriodStart': '08:40',
        'periodStartTimes': <String, String>{
          '1': '08:40',
          '2': '09:35',
          '3': '10:30',
        },
      });
      expect(settings.periodStartTimes, const <String>['08:40', '09:35', '10:30']);
    });
  });
}
