@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart' as flutter_material show DefaultMaterialLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/desktop_system_apps_service.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R40 Slot3 Windows real-device regressions (S3-01..S3-05)', () {
    test(
      'S3-01: clean install 15x9 Bento clears colliding PenDock seed and lands 135/135 on page 0',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        await manager.loadLocalState();
        // Ensure all 5 classroom Bento modules are installed.
        for (final mod in const <BodockModuleManifest>[
          BodockModuleManifest(
            id: 'mod-clock',
            name: 'ClockDock',
            version: '1.0.0',
            layer: BodockLayer.firstmod,
            entry: 'logic.js',
          ),
          BodockModuleManifest(
            id: 'mod-assessment',
            name: 'TaskDock',
            version: '1.0.0',
            layer: BodockLayer.firstmod,
            entry: 'logic.js',
          ),
          BodockModuleManifest(
            id: 'mod-cloud',
            name: 'CloudDock',
            version: '1.0.0',
            layer: BodockLayer.firstmod,
            entry: 'logic.js',
          ),
          BodockModuleManifest(
            id: 'mod-meal',
            name: 'EatDock',
            version: '1.0.0',
            layer: BodockLayer.firstmod,
            entry: 'logic.js',
          ),
        ]) {
          await manager.installModule(mod);
        }

        final engine = LauncherEngineClient(seedDefaultSystemApps: true);
        final initial = await engine.connect();
        // Verify default seed still contains PenDock shortcut before Bento seeding.
        expect(
          initial.items.any((it) => it.url == 'widget://bodock_pendock_shortcut'),
          isTrue,
        );

        final seeded = await HomeScreen.seedClassroomBentoWidgets(
          engine,
          initial,
          manager,
        );
        final state = seeded.state;

        expect(seeded.seededAny, isTrue);
        expect(state.screenOrder, hasLength(1),
            reason: 'CloudDock must not spill onto page 2');
        expect(state.items, hasLength(5));
        expect(
          state.items.any((it) => it.url == 'widget://bodock_pendock_shortcut'),
          isFalse,
          reason: 'Colliding default PenDock shortcut must be cleared on 15x9 Bento',
        );
        expect(
          state.hotseatItems.any((it) => it.url == 'bodock://mod-pendock'),
          isTrue,
          reason: 'PenDock remains accessible in Hotseat',
        );

        // Verify exact coordinates and 135/135 cell coverage on page 0.
        final byUrl = {for (final it in state.items) it.url!: it};
        final clock = byUrl['widget://bodock_big_clock']!;
        final task = byUrl['widget://bodock_assessment_list']!;
        final cloud = byUrl['widget://bodock_cloud_storage']!;
        final timetable = byUrl['widget://bodock_daily_timetable']!;
        final eat = byUrl['widget://bodock_meal_today']!;

        expect((clock.screenId, clock.cellX, clock.cellY, clock.spanX, clock.spanY),
            (0, 0, 0, 6, 3));
        expect((task.screenId, task.cellX, task.cellY, task.spanX, task.spanY),
            (0, 6, 0, 5, 3));
        expect((cloud.screenId, cloud.cellX, cloud.cellY, cloud.spanX, cloud.spanY),
            (0, 11, 0, 4, 3));
        expect(
          (timetable.screenId, timetable.cellX, timetable.cellY, timetable.spanX, timetable.spanY),
          (0, 0, 3, 8, 6),
        );
        expect((eat.screenId, eat.cellX, eat.cellY, eat.spanX, eat.spanY),
            (0, 8, 3, 7, 6));

        final totalCells = state.items.fold<int>(
          0,
          (sum, it) => sum + (it.spanX * it.spanY),
        );
        expect(totalCells, 135);

        await engine.dispose();
        manager.dispose();
      },
    );

    testWidgets(
      'S3-02: tapping Bodock 스토어 in AllAppsDrawer calls onOpenStore directly (never onOpenBodockModule)',
      (tester) async {
        var openStoreCalls = 0;
        final openedModules = <String>[];
        final launchedItems = <LauncherItem>[];

        const storeItem = LauncherItem(
          id: -9000,
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          iconData: Icons.storefront_rounded,
          colorValue: 0xFF3B82F6,
        );

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              flutter_material.DefaultMaterialLocalizations.delegate,
            ],
            home: Scaffold(
              body: AllAppsDrawer(
                apps: const [storeItem],
                settings: const LauncherVisualSettings(),
                onLaunch: launchedItems.add,
                onPinToHome: (_) {},
                onClose: () {},
                onOpenStore: () => openStoreCalls++,
                onOpenBodockModule: openedModules.add,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.text('Bodock 스토어').first);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));

        expect(openStoreCalls, 1);
        expect(openedModules, isEmpty);
        expect(launchedItems, isEmpty);
      },
    );

    test(
      'S3-04: DesktopSystemAppsService filters self Bo-dock / Bodock shortcuts on Windows',
      () async {
        expect(
          DesktopSystemAppsService.isSelfBodockDesktopApp('Bo-dock'),
          isTrue,
        );
        expect(
          DesktopSystemAppsService.isSelfBodockDesktopApp('Bodock'),
          isTrue,
        );
        expect(
          DesktopSystemAppsService.isSelfBodockDesktopApp(
            '수업 도우미',
            launchPath: r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Bo-dock.lnk',
          ),
          isTrue,
        );
        expect(
          DesktopSystemAppsService.isSelfBodockDesktopApp(
            'Notepad',
            launchPath: r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Notepad.lnk',
          ),
          isFalse,
        );

        DesktopSystemAppsService.resetForTest();
        addTearDown(DesktopSystemAppsService.resetForTest);
        DesktopSystemAppsService.isWindowsOverride = true;
        DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
          final payload = jsonEncode([
            {
              'name': 'Bo-dock',
              'path': r'C:\Users\Test\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Bo-dock.lnk',
              'iconBase64': null,
            },
            {
              'name': 'Bodock',
              'path': r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Bodock.lnk',
              'iconBase64': null,
            },
            {
              'name': 'Chrome',
              'path': r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Google Chrome.lnk',
              'iconBase64': null,
            },
          ]);
          return ProcessResult(1234, 0, payload, '');
        };

        final apps = await DesktopSystemAppsService.scanDesktopApps();
        expect(apps.map((e) => e.title).toList(), ['Chrome']);
      },
    );

    testWidgets(
      'S3-05: Esc key closes Store dialog cleanly when active',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        var closed = false;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              flutter_material.DefaultMaterialLocalizations.delegate,
            ],
            home: Scaffold(
              body: BodockStoreView(
                manager: manager,
                onClose: () => closed = true,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 50));

        expect(closed, isTrue);
      },
    );
  });
}
