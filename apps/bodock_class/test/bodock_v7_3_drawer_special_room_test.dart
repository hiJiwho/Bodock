import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/screens/bodock_class_shell.dart';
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

  group('AllAppsDrawer v0.7.3.0 — Dock launch, OS filter & 3rd-party UX', () {
    testWidgets(
      '(a) tapping ClockDock, EatDock, and PenDock closes drawer AND invokes onOpenBodockModule immediately after frame',
      (tester) async {
        final manager = BodockModuleManager();
        final openedModules = <String>[];
        var drawerClosedCount = 0;

        const dockItems = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
          LauncherItem(
            id: 2,
            title: 'EatDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-meal',
            url: 'bodock://mod-meal',
          ),
          LauncherItem(
            id: 3,
            title: 'PenDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-pendock',
            url: 'bodock://mod-pendock',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: dockItems,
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

        await tester.tap(find.text('Bo-dock 모듈'));
        await tester.pump();

        // ClockDock
        await tester.tap(find.text('ClockDock'));
        expect(drawerClosedCount, 1);
        await tester.pump();
        expect(openedModules, ['clock']);

        // EatDock
        await tester.tap(find.text('EatDock'));
        expect(drawerClosedCount, 2);
        await tester.pump();
        expect(openedModules, ['clock', 'meal']);

        // PenDock
        await tester.tap(find.text('PenDock'));
        expect(drawerClosedCount, 3);
        await tester.pump();
        expect(openedModules, ['clock', 'meal', 'pendock']);
      },
    );

    testWidgets(
      '(b) Windows/macOS/Android system apps (win:, WIN:, C:\\...\\app.exe, notepad.lnk, etc.) NEVER appear in Bo-dock 모듈 tab',
      (tester) async {
        final manager = BodockModuleManager();

        const mixedItems = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
          LauncherItem(
            id: 2,
            title: 'Win Lower App',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'win:C:\\Windows\\notepad.exe',
          ),
          LauncherItem(
            id: 3,
            title: 'Win Upper App',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'WIN:C:\\Windows\\System32\\calc.exe',
          ),
          LauncherItem(
            id: 4,
            title: 'Exe Path App',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'C:\\Program Files\\Vendor\\app.exe',
          ),
          LauncherItem(
            id: 5,
            title: 'Notepad Shortcut',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'notepad.lnk',
          ),
          LauncherItem(
            id: 6,
            title: 'Mac System App',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'mac:/Applications/Safari.app',
          ),
          LauncherItem(
            id: 7,
            title: 'Android Settings',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'com.android.settings',
          ),
          LauncherItem(
            id: 8,
            title: 'Sneaky Backslash URL',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-fake',
            url: 'C:\\Windows\\explorer.exe',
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
                onOpenBodockModule: (_) {},
                onLaunch: (_) {},
                onPinToHome: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        // Switch to "Bo-dock 모듈" tab
        await tester.tap(find.text('Bo-dock 모듈'));
        await tester.pump();

        // Official Bo-dock module appears
        expect(find.text('ClockDock'), findsOneWidget);

        // ZERO OS system apps may appear
        expect(find.text('Win Lower App'), findsNothing);
        expect(find.text('Win Upper App'), findsNothing);
        expect(find.text('Exe Path App'), findsNothing);
        expect(find.text('Notepad Shortcut'), findsNothing);
        expect(find.text('Mac System App'), findsNothing);
        expect(find.text('Android Settings'), findsNothing);
        expect(find.text('Sneaky Backslash URL'), findsNothing);

        // Switch to "시스템 앱" tab — Bo-dock system modules only; OS apps & regular modules must NOT appear
        await tester.tap(find.text('시스템 앱'));
        await tester.pump();
        expect(find.text('ClockDock'), findsNothing);
        expect(find.text('Win Lower App'), findsNothing);
        expect(find.text('Win Upper App'), findsNothing);
        expect(find.text('Exe Path App'), findsNothing);
        expect(find.text('Notepad Shortcut'), findsNothing);
        expect(find.text('Mac System App'), findsNothing);
        expect(find.text('Android Settings'), findsNothing);
        expect(find.text('Sneaky Backslash URL'), findsNothing);

        // Switch to "Windows 앱" tab — OS installed apps appear there, Bo-dock module does not
        await tester.tap(find.text('Windows 앱'));
        await tester.pump();
        expect(find.text('ClockDock'), findsNothing);
        expect(find.text('Win Lower App'), findsOneWidget);
        expect(find.text('Win Upper App'), findsOneWidget);
        expect(find.text('Exe Path App'), findsOneWidget);
        expect(find.text('Notepad Shortcut'), findsOneWidget);
      },
    );

    testWidgets(
      '(c) 3rd-party modules show 서드파티 badge, separate section, and + 서드파티 모듈 설치 opens store',
      (tester) async {
        final manager = BodockModuleManager();
        var storeOpenedCount = 0;
        var drawerClosedCount = 0;

        const items = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
          LauncherItem(
            id: 2,
            title: 'QuizMaster',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.com.edu.quizmaster',
            url: 'bodock://com.edu.quizmaster',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: items,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onOpenBodockModule: (_) {},
                onOpenStore: () => storeOpenedCount++,
                onLaunch: (_) {},
                onPinToHome: (_) {},
                onClose: () => drawerClosedCount++,
              ),
            ),
          ),
        );
        await tester.pump();

        // Switch to "Bo-dock 모듈" tab
        await tester.tap(find.text('Bo-dock 모듈'));
        await tester.pump();

        // Separate official and 3rd-party sections
        expect(find.text('공식 Bo-dock 모듈'), findsOneWidget);
        expect(find.text('서드파티 모듈'), findsOneWidget);

        // 3rd-party badge shown on QuizMaster
        expect(find.text('서드파티'), findsOneWidget);
        expect(find.text('QuizMaster'), findsOneWidget);

        // Quick "+ 서드파티 모듈 설치" chip/button in Bo-dock 모듈 tab header
        final installChip = find.byKey(
          const Key('all_apps_install_third_party_button'),
        );
        expect(installChip, findsOneWidget);
        expect(find.text('+ 서드파티 모듈 설치'), findsOneWidget);

        await tester.tap(installChip);
        expect(drawerClosedCount, 1);
        await tester.pump();
        expect(storeOpenedCount, 1);
      },
    );
  });

  group('Special Classroom (특별실) badge & service persistence', () {
    testWidgets(
      'BodockSpecialRoomBadge hides for regularClassroom and renders [특별실 · <방이름>] pill when active',
      (tester) async {
        var tapped = 0;

        await BodockSpecialRoomService.saveSettings(
          type: BodockSpecialRoomType.reservableSpecialRoom,
          roomName: '과학실',
          teacherAbbr: '김과학',
        );
        final loaded = await BodockSpecialRoomService.loadSettings();
        expect(loaded.type, BodockSpecialRoomType.reservableSpecialRoom);
        expect(loaded.roomName, '과학실');
        expect(loaded.teacherAbbr, '김과학');

        // Regular classroom -> hidden
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: BodockSpecialRoomBadge(
                type: BodockSpecialRoomType.regularClassroom,
                roomName: '',
              ),
            ),
          ),
        );
        expect(find.byKey(const Key('bodock_special_room_badge')), findsNothing);

        // Special classroom -> compact Obsidian/Cyan pill
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockSpecialRoomBadge(
                type: loaded.type,
                roomName: loaded.roomName,
                teacherAbbr: loaded.teacherAbbr,
                onTap: () => tapped++,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('bodock_special_room_badge')),
          findsOneWidget,
        );
        expect(find.text('특별실 · 과학실'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_special_room_badge')));
        await tester.pump();
        expect(tapped, 1);
      },
    );
  });
}
