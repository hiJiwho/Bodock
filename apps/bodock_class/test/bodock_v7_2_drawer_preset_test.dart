import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AllAppsDrawer v0.7.2.0 fixes (filter, dedup PenDock, Windows launch)', () {
    testWidgets(
      'keeps system apps out of Bo-dock tab, removes duplicate PenDock, and opens ClockDock/EatDock after dismiss',
      (tester) async {
        final manager = BodockModuleManager();
        final openedModules = <String>[];
        var drawerClosedCount = 0;

        final mixedItems = <LauncherItem>[
          const LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock:mod-clock',
            url: 'bodock://mod-clock',
          ),
          const LauncherItem(
            id: 2,
            title: 'EatDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock:mod-meal',
            url: 'bodock://mod-meal',
          ),
          const LauncherItem(
            id: 3,
            title: 'PenDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock:mod-pendock',
            url: 'bodock://mod-pendock',
          ),
          // Legacy duplicate PenDock (must be filtered out)
          const LauncherItem(
            id: 4,
            title: 'PenDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock:mod-board-tools',
            url: 'bodock://mod-board-tools',
          ),
          // Internal system service (must be hidden)
          const LauncherItem(
            id: 5,
            title: 'Auth Service',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock:sys-auth',
            url: 'bodock://sys-auth',
          ),
          // Windows OS system app (must NOT leak into Bo-dock tab)
          const LauncherItem(
            id: 6,
            title: '메모장',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'win:C:\\Windows\\notepad.exe',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: mixedItems,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onOpenBodockModule: openedModules.add,
                onLaunch: (_) {},
                onPinToHome: (_) {},
                onClose: () => drawerClosedCount++,
              ),
            ),
          ),
        );
        await tester.pump();

        // Switch to "Bo-dock 모듈" filter tab
        await tester.tap(find.text('Bo-dock 모듈'));
        await tester.pump();

        // System app "메모장" and internal "Auth Service" must not appear
        expect(find.text('메모장'), findsNothing);
        expect(find.text('Auth Service'), findsNothing);

        // PenDock must appear exactly once (duplicate mod-board-tools hidden)
        expect(find.text('PenDock'), findsOneWidget);

        // Tapping ClockDock closes drawer AND launches mod-clock on post-frame
        await tester.tap(find.text('ClockDock'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(drawerClosedCount, 1);
        expect(openedModules, contains('mod-clock'));

        // Tapping EatDock closes drawer AND launches mod-meal on post-frame
        await tester.tap(find.text('EatDock'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(drawerClosedCount, 2);
        expect(openedModules, contains('mod-meal'));
      },
    );
  });

  group('Boardest Class Dashboard Preset & Floating Widget Host', () {
    test(
      'default workspace preset includes ClockDock, Textbook Card, EatDock, Timetable, TaskDock, CloudDock',
      () async {
        final client = LauncherEngineClient(enableProcessSpawn: false);
        final state = await client.connect();
        final widgetUrls = state.items
            .where((i) => i.itemType == AospFavorites.itemTypeCustomAppWidget)
            .map((i) => i.url ?? '')
            .toList();

        expect(widgetUrls, contains('widget://bodock_big_clock'));
        expect(widgetUrls, contains('widget://bodock_current_class'));
        expect(widgetUrls, contains('widget://bodock_meal_today'));
        expect(widgetUrls, contains('widget://bodock_daily_timetable'));
        expect(widgetUrls, contains('widget://bodock_assessment_list'));
        expect(widgetUrls, contains('widget://bodock_cloud_storage'));
      },
    );

    testWidgets(
      'BodockFloatingWidgetHost renders floating window chrome and closes cleanly',
      (tester) async {
        final manager = BodockModuleManager();
        final controller = BodockFloatingWindowController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockFloatingWidgetHost(
                manager: manager,
                controller: controller,
                child: const Center(child: Text('Launcher Home')),
              ),
            ),
          ),
        );
        await tester.pump();

        controller.openFloating(
          module: const BodockModuleManifest(
            id: 'mod-clock',
            name: 'ClockDock',
            version: '0.7.2.0',
            layer: BodockLayer.firstmod,
            entry: 'logic.js',
          ),
        );
        await tester.pump();

        expect(find.text('Launcher Home'), findsOneWidget);
        expect(find.text('ClockDock'), findsWidgets);

        controller.closeAll();
        await tester.pump();
        expect(controller.hasWindows, isFalse);
      },
    );
  });
}
