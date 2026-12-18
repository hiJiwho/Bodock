import 'package:bodock_class/models/launcher_item.dart';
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

  group('AllAppsDrawer — 시스템 앱 / Bo-dock 모듈 / Windows 앱 탭 분리', () {
    testWidgets(
      '시스템 모듈은 시스템 앱 탭에만 나오고 Bo-dock 모듈 탭에는 나오지 않는다',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final customSysModule = BodockModuleManifest.fromJson({
          'id': 'custom-sys-service',
          'name': '커스텀 시스템 모듈',
          'tier': 'system',
          'version': '1.0.0',
          'modes': ['classroom', 'teacher'],
        });
        final regularModule = BodockModuleManifest.fromJson({
          'id': 'clock',
          'name': 'ClockDock',
          'tier': 'first',
          'version': '2.0.0',
          'modes': ['classroom', 'teacher'],
        });
        manager.seedStoreStateForTest(
          installedModules: [customSysModule, regularModule],
        );

        const apps = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'Bo-dock 스토어',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.sys-store',
            url: 'bodock://sys-store',
          ),
          LauncherItem(
            id: 2,
            title: '커스텀 시스템 모듈',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.custom-sys-service',
            url: 'bodock://custom-sys-service',
          ),
          LauncherItem(
            id: 3,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.clock',
            url: 'bodock://clock',
          ),
          LauncherItem(
            id: 4,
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

        // OS 앱이 없으므로 Windows 앱 탭은 노출되지 않음
        expect(find.text('전체'), findsOneWidget);
        expect(find.text('Bo-dock 모듈'), findsOneWidget);
        expect(find.text('시스템 앱'), findsOneWidget);
        expect(find.text('Windows 앱'), findsNothing);

        // 전체 탭: 모든 모듈 노출
        expect(find.text('Bo-dock 스토어'), findsOneWidget);
        expect(find.text('커스텀 시스템 모듈'), findsOneWidget);
        expect(find.text('ClockDock'), findsOneWidget);
        expect(find.text('QuizMaster'), findsOneWidget);

        // Bo-dock 모듈 탭: 시스템 모듈 제외, 일반(퍼스트/서드파티) 모듈만 노출
        await tester.tap(find.text('Bo-dock 모듈'));
        await tester.pump();
        expect(find.text('ClockDock'), findsOneWidget);
        expect(find.text('QuizMaster'), findsOneWidget);
        expect(find.text('Bo-dock 스토어'), findsNothing);
        expect(find.text('커스텀 시스템 모듈'), findsNothing);

        // 시스템 앱 탭: Bo-dock 시스템 모듈만 노출
        await tester.tap(find.text('시스템 앱'));
        await tester.pump();
        expect(find.text('Bo-dock 스토어'), findsOneWidget);
        expect(find.text('커스텀 시스템 모듈'), findsOneWidget);
        expect(find.text('ClockDock'), findsNothing);
        expect(find.text('QuizMaster'), findsNothing);
      },
    );

    testWidgets(
      'OS 앱(Calculator, win: 항목 등)은 시스템 앱 탭에 나오지 않고 Windows 앱 탭에 나온다',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        const apps = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'Bo-dock 스토어',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.sys-store',
            url: 'bodock://sys-store',
          ),
          LauncherItem(
            id: 2,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
          LauncherItem(
            id: 3,
            title: 'Calculator',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'com.android.calculator2',
          ),
          LauncherItem(
            id: 4,
            title: 'Chrome',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'win:C:\\Program Files\\Google\\Chrome\\chrome.exe',
          ),
          LauncherItem(
            id: 5,
            title: 'Excel',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'win:C:\\Program Files\\Microsoft Office\\EXCEL.EXE',
          ),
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

        expect(find.text('Windows 앱'), findsOneWidget);

        // 시스템 앱 탭: Bo-dock 시스템 모듈만 나오고 OS 앱은 나오지 않음
        await tester.tap(find.text('시스템 앱'));
        await tester.pump();
        expect(find.text('Bo-dock 스토어'), findsOneWidget);
        expect(find.text('ClockDock'), findsNothing);
        expect(find.text('Calculator'), findsNothing);
        expect(find.text('Chrome'), findsNothing);
        expect(find.text('Excel'), findsNothing);

        // Windows 앱 탭: OS 앱만 나오고 Bo-dock 모듈/시스템 모듈은 나오지 않음
        await tester.tap(find.text('Windows 앱'));
        await tester.pump();
        expect(find.text('Calculator'), findsOneWidget);
        expect(find.text('Chrome'), findsOneWidget);
        expect(find.text('Excel'), findsOneWidget);
        expect(find.text('Bo-dock 스토어'), findsNothing);
        expect(find.text('ClockDock'), findsNothing);
      },
    );

    testWidgets(
      'Windows 앱 탭 선택 중 OS 앱이 사라지면 안전하게 전체 탭으로 초기화된다',
      (tester) async {
        const withOsApps = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
          LauncherItem(
            id: 2,
            title: 'Chrome',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'win:C:\\Program Files\\Google\\Chrome\\chrome.exe',
          ),
        ];
        const withoutOsApps = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.mod-clock',
            url: 'bodock://mod-clock',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: withOsApps,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                onLaunch: (_) {},
                onPinToHome: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.text('Windows 앱'));
        await tester.pump();
        expect(find.text('Chrome'), findsOneWidget);
        expect(find.text('ClockDock'), findsNothing);

        // OS 앱이 제거되어 재렌더링될 때 크래시 없이 전체 탭으로 복귀
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: withoutOsApps,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                onLaunch: (_) {},
                onPinToHome: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Windows 앱'), findsNothing);
        expect(find.text('ClockDock'), findsOneWidget);
      },
    );
  });
}
