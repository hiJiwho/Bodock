import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/services/workspace_persistence_service.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_class/widgets/widgets_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const bodockWidgets = <(String kind, String title, String expectedModule)>[
    ('bodock_daily_timetable', '일간 시간표', 'mod-timetable'),
    ('bodock_current_class', '지금 수업', 'mod-timetable'),
    ('bodock_big_clock', '큰 시계', 'mod-clock'),
    ('bodock_remaining_time', '남은 시간', 'mod-clock'),
    ('bodock_meal_today', '오늘 급식', 'mod-meal'),
    ('bodock_meal_tomorrow', '내일 급식', 'mod-meal'),
    ('bodock_cloud_storage', 'Cloud 저장소', 'mod-cloud'),
  ];

  const testSizes = <(String label, Size size, int spanX, int spanY)>[
    ('1x1_tiny', Size(60, 60), 1, 1),
    ('1x1_std', Size(84, 96), 1, 1),
    ('2x1_compact', Size(160, 68), 2, 1),
    ('2x1_std', Size(168, 96), 2, 1),
    ('2x2_picker', Size(156, 136), 2, 2),
    ('2x2_std', Size(180, 192), 2, 2),
    ('4x2_picker', Size(320, 148), 4, 2),
    ('4x2_std', Size(360, 200), 4, 2),
  ];

  testWidgets('All 7 Bo-dock widgets render without overflow at all sizes',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    addTearDown(() => FlutterError.onError = prevHandler);

    for (final (kind, title, _) in bodockWidgets) {
      for (final (sizeLabel, size, spanX, spanY) in testSizes) {
        final item = LauncherItem(
          id: 100,
          title: title,
          itemType: AospFavorites.itemTypeCustomAppWidget,
          spanX: spanX,
          spanY: spanY,
          url: 'widget://$kind',
          colorValue: 0xFF00C2A8,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: WebWidgetCard(
                    item: item,
                    settings: const LauncherVisualSettings(),
                    isResizing: false,
                    onOpen: () {},
                    onSecondaryTap: null,
                    onResizeDelta: (_, _) {},
                    onExitResize: () {},
                    now: DateTime(2026, 12, 5, 10, 25, 30),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          errors,
          isEmpty,
          reason: 'Overflow/error for $kind at $sizeLabel ($size): '
              '${errors.map((e) => e.exceptionAsString()).join("; ")}',
        );
      }
    }
  });

  testWidgets('WidgetsPickerSheet renders all Bo-dock widget previews cleanly',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WidgetsPickerSheet(
            settings: const LauncherVisualSettings(),
            onAddWidget: ({
              required String title,
              required String url,
              required int spanX,
              required int spanY,
              required int colorValue,
            }) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('TimetableDock'), findsAtLeastNWidgets(1));
    expect(find.text('ClockDock'), findsAtLeastNWidgets(1));
    expect(find.text('EatDock'), findsAtLeastNWidgets(1));
    expect(find.text('CloudDock'), findsAtLeastNWidgets(1));
  });

  test('WorkspacePersistenceService saves and restores Bo-dock widgets & icons',
      () async {
    SharedPreferences.setMockInitialValues({});
    final client1 = LauncherEngineClient(enableProcessSpawn: false);
    await client1.connect();
    await client1.initGrid(
      countX: 6,
      countY: 5,
      cellWidth: 120,
      cellHeight: 104,
      hotseatCount: 6,
      hasVerticalHotseat: true,
    );
    await client1.addItemAtCell(
      title: '오늘 급식',
      itemType: AospFavorites.itemTypeCustomAppWidget,
      screenId: 0,
      cellX: 4,
      cellY: 0,
      spanX: 2,
      spanY: 2,
      url: 'widget://bodock_meal_today',
      packageName: 'widget.bodock_meal_today',
      colorValue: 0xFFF59E0B,
    );
    final savedState = await client1.addItemAtCell(
      title: '시간표 모듈',
      itemType: AospFavorites.itemTypeApplication,
      screenId: 0,
      cellX: 0,
      cellY: 3,
      spanX: 1,
      spanY: 1,
      url: 'bodock://mod-timetable',
      packageName: 'bodock.module.mod-timetable',
      colorValue: 0xFF6366F1,
    );

    await WorkspacePersistenceService.saveState(savedState);
    final raw = await WorkspacePersistenceService.loadRawLayout();
    expect(raw, isNotNull);

    // Simulate cold restart with a brand-new engine client
    final client2 = LauncherEngineClient(enableProcessSpawn: false);
    await client2.connect();
    final restored = await client2.restoreSavedLayout(raw!);
    expect(restored, isNotNull);
    expect(restored!.countX, 6);
    expect(restored.countY, 5);
    expect(restored.hasVerticalHotseat, isTrue);

    final mealWidget = restored.items.firstWhere(
      (it) => it.url == 'widget://bodock_meal_today',
    );
    expect(mealWidget.title, '오늘 급식');
    expect(mealWidget.itemType, AospFavorites.itemTypeCustomAppWidget);
    expect(mealWidget.cellX, 4);
    expect(mealWidget.cellY, 0);
    expect(mealWidget.spanX, 2);
    expect(mealWidget.spanY, 2);
    expect(mealWidget.screenId, 0);
    expect(mealWidget.colorValue, 0xFFF59E0B);
    expect(mealWidget.packageName, 'widget.bodock_meal_today');

    final modIcon = restored.items.firstWhere(
      (it) => it.url == 'bodock://mod-timetable',
    );
    expect(modIcon.title, '시간표 모듈');
    expect(modIcon.itemType, AospFavorites.itemTypeApplication);
    expect(modIcon.cellX, 0);
    expect(modIcon.cellY, 3);
    expect(modIcon.packageName, 'bodock.module.mod-timetable');
    expect(modIcon.resolvedIcon, Icons.extension_rounded);
  });

  testWidgets('AllAppsDrawer shows category tabs and filters properly',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final apps = [
      const LauncherItem(
        id: -1,
        title: 'Bo-dock 스토어',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'bodock.module.sys-store',
        url: 'bodock://sys-store',
        colorValue: 0xFF00C2A8,
      ),
      const LauncherItem(
        id: -2,
        title: 'Bo-dock 급식',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'bodock.module.mod-meal',
        url: 'bodock://mod-meal',
        colorValue: 0xFF6366F1,
      ),
      const LauncherItem(
        id: -3,
        title: 'Calculator',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.calculator2',
        colorValue: 0xFF334155,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AllAppsDrawer(
            apps: apps,
            predictedApps: const [],
            settings: const LauncherVisualSettings(),
            onLaunch: (_) {},
            onPinToHome: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('전체'), findsOneWidget);
    expect(find.text('Bo-dock 모듈'), findsOneWidget);
    expect(find.text('시스템 앱'), findsOneWidget);
    expect(find.text('Windows 앱'), findsOneWidget);

    await tester.tap(find.text('Bo-dock 모듈'));
    await tester.pumpAndSettle();
    expect(find.text('Bo-dock 급식'), findsOneWidget);
    expect(find.text('Bo-dock 스토어'), findsNothing);
    expect(find.text('Calculator'), findsNothing);

    await tester.tap(find.text('시스템 앱'));
    await tester.pumpAndSettle();
    expect(find.text('Bo-dock 스토어'), findsOneWidget);
    expect(find.text('Bo-dock 급식'), findsNothing);
    expect(find.text('Calculator'), findsNothing);

    await tester.tap(find.text('Windows 앱'));
    await tester.pumpAndSettle();
    expect(find.text('Calculator'), findsOneWidget);
    expect(find.text('Bo-dock 스토어'), findsNothing);
    expect(find.text('Bo-dock 급식'), findsNothing);
  });

  testWidgets('Tapping Bo-dock big clock widget routes to mod-clock',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    String? openedModule;
    const clockItem = LauncherItem(
      id: 1,
      title: 'ClockDock',
      itemType: AospFavorites.itemTypeCustomAppWidget,
      container: AospFavorites.containerDesktop,
      screenId: 0,
      cellX: 0,
      cellY: 0,
      spanX: 6,
      spanY: 3,
      url: 'widget://bodock_big_clock',
      colorValue: 0xFF22D3EE,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 220,
            child: WebWidgetCard(
              item: clockItem,
              settings: const LauncherVisualSettings(),
              isResizing: false,
              onOpen: () => openedModule = 'mod-clock',
              onSecondaryTap: null,
              onResizeDelta: (_, _) {},
              onExitResize: () {},
              now: DateTime(2026, 12, 5, 10, 25, 30),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byType(WebWidgetCard));
    await tester.pump(const Duration(milliseconds: 200));
    expect(openedModule, 'mod-clock');
  });
}
