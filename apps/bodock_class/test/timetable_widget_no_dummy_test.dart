import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('W4: Dashboard TimetableDock widget never shows fake dummy timetable', () {
    const timetableItem = LauncherItem(
      id: 401,
      title: 'TimetableDock · 오늘 시간표',
      itemType: AospFavorites.itemTypeCustomAppWidget,
      spanX: 4,
      spanY: 4,
      url: 'widget://bodock_timetable_today',
    );

    testWidgets('shows honest empty state and retry button when online with no live timetable', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var refreshCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 280,
              child: WebWidgetCard(
                item: timetableItem,
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                onRefresh: () => refreshCount++,
                manager: manager,
                now: DateTime(2026, 12, 28, 9, 20),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Must NOT show any hardcoded dummy subjects
      expect(find.text('국어'), findsNothing);
      expect(find.text('수학'), findsNothing);
      expect(find.text('영어'), findsNothing);
      expect(find.text('창체'), findsNothing);

      // Must show honest empty state and retry button
      expect(find.byKey(const Key('bodock_timetable_empty_widget_state')), findsOneWidget);
      expect(find.text('시간표 미연결'), findsOneWidget);
      expect(find.text('학교 설정이 필요합니다'), findsOneWidget);

      final retryBtn = find.byKey(const Key('bodock_timetable_empty_retry_button'));
      expect(retryBtn, findsOneWidget);
      await tester.tap(retryBtn);
      await tester.pump();
      expect(refreshCount, 1);
    });

    testWidgets('ClockDock bell calculation still works cleanly when timetable is empty', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const clockItem = LauncherItem(
        id: 402,
        title: 'ClockDock · 수업 시계',
        itemType: AospFavorites.itemTypeCustomAppWidget,
        spanX: 4,
        spanY: 3,
        url: 'widget://bodock_clock_period',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 240,
              child: WebWidgetCard(
                item: clockItem,
                settings: const LauncherVisualSettings(),
                isResizing: false,
                onOpen: () {},
                onSecondaryTap: null,
                onResizeDelta: (_, _) {},
                onExitResize: () {},
                manager: manager,
                now: DateTime(2026, 12, 28, 9, 20),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('국어'), findsNothing);
    });
  });
}
