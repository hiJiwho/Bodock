import 'dart:convert';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/models/launcher_preferences.dart';
import 'package:bodock_class/screens/home_settings_screen.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/drop_target_bar.dart';
import 'package:bodock_class/widgets/folder_dialog.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<BodockModuleManager> _createManager(
  WidgetTester tester, {
  required String role,
}) async {
  SharedPreferences.setMockInitialValues({
    'bodock_oobe_profile_v1': jsonEncode({
      'role': role,
      'oobeCompleted': true,
      'schoolId': 'test-school',
      'schoolName': '테스트학교',
    }),
  });
  final manager = BodockModuleManager(
    registryUrl: 'http://127.0.0.1:1/registry.json',
    fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
    sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
  );
  await tester.runAsync(() => manager.loadLocalState());
  return manager;
}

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
    colorValue: 0xFF3B82F6,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Issue #4 & #1: AllAppsDrawer role filtering and CloudDock dedup', () {
    testWidgets(
        'hides teacher-only and student-only modules in classroom role and unifies CloudDock',
        (tester) async {
      final manager = await _createManager(tester, role: 'class');
      addTearDown(manager.dispose);
      final teacherOnly = BodockModuleManifest.fromJson({
        'id': 'teacher-hub',
        'name': '교사 통합 허브',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['teacher'],
      });
      final studentOnly = BodockModuleManifest.fromJson({
        'id': 'student-planner',
        'name': '학생 플래너',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['student'],
      });
      final cloud = BodockModuleManifest.fromJson({
        'id': 'cloud',
        'name': 'CloudDock',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['classroom', 'teacher'],
      });
      final clock = BodockModuleManifest.fromJson({
        'id': 'clock',
        'name': 'ClockDock',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['classroom', 'teacher'],
      });

      manager.seedStoreStateForTest(
        installedModules: [teacherOnly, studentOnly, cloud, clock],
      );

      final apps = [
        _bodockAppItem(1, 'teacher-hub', '교사 통합 허브'),
        _bodockAppItem(2, 'student-planner', '학생 플래너'),
        _bodockAppItem(3, 'cloud', 'CloudDock'),
        _bodockAppItem(4, 'drive-manager', 'DriveManager'),
        _bodockAppItem(5, 'files', 'FilesDock'),
        _bodockAppItem(6, 'clock', 'ClockDock'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AllAppsDrawer(
              apps: apps,
              settings: const LauncherVisualSettings(),
              showSuggestions: false,
              bodockManager: manager,
              onLaunch: (_) {},
              onPinToHome: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('ClockDock'), findsOneWidget);
      expect(find.text('CloudDock'), findsOneWidget);
      expect(find.text('DriveManager'), findsNothing);
      expect(find.text('FilesDock'), findsNothing);
      expect(find.text('교사 통합 허브'), findsNothing);
      expect(find.text('학생 플래너'), findsNothing);
    });

    testWidgets('shows teacher-only module when role is teacher',
        (tester) async {
      final manager = await _createManager(tester, role: 'teacher');
      addTearDown(manager.dispose);
      final teacherOnly = BodockModuleManifest.fromJson({
        'id': 'teacher-hub',
        'name': '교사 통합 허브',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['teacher'],
      });
      manager.seedStoreStateForTest(installedModules: [teacherOnly]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AllAppsDrawer(
              apps: [_bodockAppItem(1, 'teacher-hub', '교사 통합 허브')],
              settings: const LauncherVisualSettings(),
              showSuggestions: false,
              bodockManager: manager,
              onLaunch: (_) {},
              onPinToHome: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('교사 통합 허브'), findsOneWidget);
    });
  });

  group('Issue #2: Classroom launcher UI Korean localization', () {
    testWidgets('HomeSettingsScreen displays Korean labels', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeSettingsScreen(
            preferences: const LauncherPreferences(),
            settings: const LauncherVisualSettings(),
            backend: EngineBackend.standaloneFallback,
            onPreferencesChanged: (_) {},
            onGridChanged: (_, _) {},
            onOpenWallpaperStyle: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('홈 화면 설정'), findsAtLeastNWidgets(1));
      expect(find.text('알림 배지'), findsOneWidget);
      expect(find.text('홈 화면 격자'), findsOneWidget);
      expect(find.text('배경화면 및 스타일'), findsOneWidget);
      expect(find.text('Bo-dock 런처 정보'), findsOneWidget);
      expect(find.text('Home settings'), findsNothing);
      expect(find.text('About Launcher3'), findsNothing);
    });

    testWidgets('DropTargetBar and FolderDialog display Korean labels',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                DropTargetBar(
                  visible: true,
                  isNewDrag: false,
                  showAppInfo: true,
                  settings: const LauncherVisualSettings(),
                  onRemoveDrop: (_) {},
                  onAppInfoDrop: (_) {},
                ),
                Expanded(
                  child: FolderDialog(
                    folder: const LauncherItem(
                      id: 99,
                      title: '',
                      itemType: AospFavorites.itemTypeFolder,
                      container: AospFavorites.containerDesktop,
                      screenId: 0,
                      cellX: 0,
                      cellY: 0,
                      colorValue: 0xFF3B82F6,
                    ),
                    settings: const LauncherVisualSettings(),
                    showNotificationDots: false,
                    onLaunchItem: (_) {},
                    onRenameFolder: (_) {},
                    onRemoveChild: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('제거'), findsOneWidget);
      expect(find.text('앱 정보'), findsOneWidget);
      expect(find.text('폴더'), findsOneWidget);
      expect(find.text('폴더 이름 편집'), findsOneWidget);
      expect(find.text('Remove'), findsNothing);
      expect(find.text('App info'), findsNothing);
      expect(find.text('Edit Name'), findsNothing);
    });
  });

  group('Defect #3: AllAppsDrawer hides standalone DriveManager variants', () {
    testWidgets(
      'hides drive-manager and variants even when CloudDock is absent from apps list',
      (tester) async {
        final manager = await _createManager(tester, role: 'class');
        addTearDown(manager.dispose);

        final apps = [
          _bodockAppItem(1, 'clock', 'ClockDock'),
          _bodockAppItem(2, 'drive-manager', 'DriveManager'),
          _bodockAppItem(3, 'mod-drive-manager', 'DriveManager (mod)'),
          _bodockAppItem(4, 'drivemanager', 'DriveManager (compact)'),
          _bodockAppItem(5, 'mod-drivemanager', 'DriveManager (mod compact)'),
          _bodockAppItem(6, 'drive_manager', 'DriveManager (underscore)'),
          _bodockAppItem(7, 'DRIVE-MANAGER', 'DriveManager (upper)'),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: apps,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onLaunch: (_) {},
                onPinToHome: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('ClockDock'), findsOneWidget);
        expect(find.textContaining('DriveManager'), findsNothing);
      },
    );
  });
}
