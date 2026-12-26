@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/features/student/student_home.dart';
import 'package:bodock_class/features/teacher/teacher_home.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/models/launcher_preferences.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/screens/home_settings_screen.dart';
import 'package:bodock_class/services/bodock_customization_service.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/aosp_popups.dart';
import 'package:bodock_class/widgets/bodock_drawer_sheet.dart';
import 'package:bodock_class/widgets/drop_target_bar.dart';
import 'package:bodock_class/widgets/folder_dialog.dart';
import 'package:bodock_class/widgets/widgets_picker_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

LauncherItem _bodockAppItem(int id, String modId, String title) {
  return LauncherItem(
    id: id,
    title: title,
    itemType: AospFavorites.itemTypeApplication,
    container: AospFavorites.containerDesktop,
    screenId: 0,
    cellX: 0,
    cellY: 0,
    packageName: 'bodock.module.$modId',
    url: 'bodock://$modId',
    colorValue: 0xFF1A73E8,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mobileSizes = <Size>[
    Size(360, 640),
    Size(390, 844),
    Size(480, 800),
  ];

  Widget wrapViewport({
    required Size size,
    required Widget child,
    double textScale = 1.0,
    double bottomInset = 0.0,
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
          viewInsets: EdgeInsets.only(bottom: bottomInset),
        ),
        child: Scaffold(body: child),
      ),
    );
  }

  Future<void> setSurface(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  List<LauncherItem> sampleApps() => <LauncherItem>[
        _bodockAppItem(1, 'clock', 'ClockDock 교실 시계 아주 긴 모듈 이름 테스트'),
        _bodockAppItem(2, 'eat', 'EatDock 오늘의 급식'),
        _bodockAppItem(3, 'community.timer.pro', '서드파티 수업 타이머 프로'),
        _bodockAppItem(4, 'store', 'Bodock 스토어'),
      ];

  group('Track F-1 Mobile Responsive Regression Tests (360-480px)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'DropTargetBar has zero overflow and >=44px target at 360px + 1.4x scale',
      (tester) async {
        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            child: DropTargetBar(
              visible: true,
              isNewDrag: false,
              showAppInfo: true,
              settings: const LauncherVisualSettings(),
              onRemoveDrop: (_) {},
              onAppInfoDrop: (_) {},
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        final barSize = tester.getSize(find.byType(DropTargetBar));
        expect(barSize.height, greaterThanOrEqualTo(44.0));
      },
    );

    testWidgets(
      'AllAppsDrawer renders cleanly across 360/390/480px with keyboard inset & touch targets',
      (tester) async {
        final manager = BodockModuleManager(
          registryUrl: 'http://127.0.0.1:1/registry.json',
          fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
          sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
        );
        addTearDown(manager.dispose);

        for (final size in mobileSizes) {
          await setSurface(tester, size);
          await tester.pumpWidget(
            wrapViewport(
              size: size,
              textScale: 1.25,
              bottomInset: 240,
              child: AllAppsDrawer(
                apps: sampleApps(),
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onLaunch: (_) {},
                onPinToHome: (_) {},
                onClose: () {},
              ),
            ),
          );
          await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: 'Overflow at $size');

          final backFinder = find.byKey(const Key('all_apps_back_button'));
          expect(backFinder, findsOneWidget);
          final backSize = tester.getSize(backFinder);
          expect(backSize.width, greaterThanOrEqualTo(44.0));
          expect(backSize.height, greaterThanOrEqualTo(44.0));

          // Category tabs must all be visible & tappable inside 360px
          await tester.tap(find.text('Bodock 모듈'));
          await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);

          final installBtn =
              find.byKey(const Key('all_apps_install_third_party_button'));
          if (installBtn.evaluate().isNotEmpty) {
            expect(
              tester.getSize(installBtn).height,
              greaterThanOrEqualTo(44.0),
            );
          }
        }
      },
    );

    testWidgets(
      'BodockDrawerSheet renders cleanly at 360x640 with 1.4x scale and keyboard inset',
      (tester) async {
        final manager = BodockModuleManager(
          registryUrl: 'http://127.0.0.1:1/registry.json',
          fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
          sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
        );
        addTearDown(manager.dispose);
        final customization = BodockCustomizationService();
        addTearDown(customization.dispose);

        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            bottomInset: 260,
            child: BodockDrawerSheet(
              manager: manager,
              customization: customization,
              onOpenModule: (_) {},
              onOpenStore: () {},
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WidgetsPickerSheet renders cleanly across 360/390/480px with 1.35x scale & keyboard inset',
      (tester) async {
        final manager = BodockModuleManager(
          registryUrl: 'http://127.0.0.1:1/registry.json',
          fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
          sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
        );
        addTearDown(manager.dispose);

        for (final size in mobileSizes) {
          await setSurface(tester, size);
          await tester.pumpWidget(
            wrapViewport(
              size: size,
              textScale: 1.35,
              bottomInset: 220,
              child: WidgetsPickerSheet(
                settings: const LauncherVisualSettings(),
                bodockManager: manager,
                onAddWidget: ({required title, required url, required spanX, required spanY, required colorValue}) {},
                onClose: () {},
              ),
            ),
          );
          await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: 'Overflow at $size');

          final backFinder = find.byKey(const Key('widgets_picker_back_button'));
          expect(backFinder, findsOneWidget);
          expect(tester.getSize(backFinder).height, greaterThanOrEqualTo(44.0));
        }
      },
    );

    testWidgets(
      'FolderDialog renders 9 items cleanly at 360x640 with keyboard inset',
      (tester) async {
        await setSurface(tester, const Size(360, 640));
        final children = List.generate(
          9,
          (i) => LauncherItem(
            id: 100 + i,
            title: '긴 한국어 앱 이름 $i번 테스트',
            itemType: AospFavorites.itemTypeApplication,
            container: 99,
            screenId: 0,
            cellX: 0,
            cellY: 0,
            url: 'https://example.com/$i',
            colorValue: 0xFF1A73E8,
          ),
        );
        final folder = LauncherItem(
          id: 99,
          title: '우리 반 수업 도구 모음 폴더',
          itemType: AospFavorites.itemTypeFolder,
          container: AospFavorites.containerDesktop,
          screenId: 0,
          cellX: 0,
          cellY: 0,
          colorValue: 0xFF1A73E8,
          folderItems: children,
        );
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.3,
            bottomInset: 240,
            child: FolderDialog(
              folder: folder,
              settings: const LauncherVisualSettings(),
              showNotificationDots: false,
              onLaunchItem: (_) {},
              onRemoveChild: (_) {},
              onRenameFolder: (_) {},
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'WallpaperStyleSheet renders cleanly at 360x640 with 1.4x scale',
      (tester) async {
        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            child: WallpaperStyleSheet(
              settings: const LauncherVisualSettings(),
              onSettingsChanged: (_) {},
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'HomeSettingsScreen & grid picker dialog render cleanly at 360x640 + 1.4x scale',
      (tester) async {
        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            child: HomeSettingsScreen(
              settings: const LauncherVisualSettings(),
              preferences: const LauncherPreferences(),
              backend: EngineBackend.standaloneFallback,
              onPreferencesChanged: (_) {},
              onGridChanged: (_, _) {},
              onOpenWallpaperStyle: () {},
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        // Scroll to and open grid picker dialog
        final gridTile = find.text('홈 화면 격자');
        await tester.scrollUntilVisible(
          gridTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(gridTile);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(gridTile, findsOneWidget);
        await tester.tap(gridTile);
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'StudentHome renders cleanly at 360x640 with 1.4x text scale',
      (tester) async {
        final manager = BodockModuleManager(
          registryUrl: 'http://127.0.0.1:1/registry.json',
          fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
          sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
        );
        addTearDown(manager.dispose);

        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            child: StudentHome(
              manager: manager,
              onOpenStore: () {},
              onOpenSettings: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TeacherHome (Cockpit, Broadcast, CloudNotes) renders cleanly at 360x640 + 1.4x scale',
      (tester) async {
        final manager = BodockModuleManager(
          registryUrl: 'http://127.0.0.1:1/registry.json',
          fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
          sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
        );
        addTearDown(manager.dispose);

        await setSurface(tester, const Size(360, 640));
        await tester.pumpWidget(
          wrapViewport(
            size: const Size(360, 640),
            textScale: 1.4,
            bottomInset: 220,
            child: TeacherHome(
              manager: manager,
              onOpenStore: () {},
              onOpenSettings: () {},
              onOpenClassScreen: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        for (final label in const ['방송', '클라우드', '설정']) {
          final navItem = find.text(label);
          if (navItem.evaluate().isNotEmpty) {
            await tester.tap(navItem.first);
            await tester.pump(const Duration(milliseconds: 200));
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on tab $label',
            );
          }
        }
      },
    );

    testWidgets(
      'HomeScreen renders cleanly across 360x640, 390x844, 480x800 with >=44px QSB',
      (tester) async {
        for (final size in mobileSizes) {
          await setSurface(tester, size);
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(size: size),
                child: HomeScreen(
                  fixedClock: DateTime(2026, 12, 21, 9, 30),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: 'Overflow at $size');

          final qsb = find.byKey(const Key('qsb_search_bar'));
          if (qsb.evaluate().isNotEmpty) {
            expect(tester.getSize(qsb).height, greaterThanOrEqualTo(44.0));
          }
        }
      },
    );
  });
}
