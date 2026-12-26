@Timeout(Duration(seconds: 60))
library;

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
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  List<LauncherItem> buildDrawerItemsFromManager(BodockModuleManager manager) {
    final mods = BodockClassShell.collectDrawerModulesForManager(manager);
    final items = <LauncherItem>[
      const LauncherItem(
        id: -100000,
        title: 'Bodock 스토어',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'bodock.module.sys-store',
        url: 'bodock://sys-store',
      ),
    ];
    for (var i = 0; i < mods.length; i++) {
      final mod = mods[i];
      items.add(
        LauncherItem(
          id: -100001 - i,
          title: bodockDisplayName(mod.id, fallback: mod.name),
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.${mod.id}',
          url: 'bodock://${mod.id}',
        ),
      );
    }
    return items;
  }

  group('Defect 2: CloudDock fallback when legacy DriveManager is hidden', () {
    testWidgets(
      'un-updated device with legacy drive-manager still exposes CloudDock and matches drive/드라이브/tbp search',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        // Simulate un-updated device: legacy drive-manager + outdated sys-drive
        // are installed, while official `cloud` v2.0.0 is NOT installed yet.
        manager.seedStoreStateForTest(
          installedModules: <BodockModuleManifest>[
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'drive-manager',
              'name': 'DriveManager',
              'tier': 'first',
              'version': '1.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'sys-drive',
              'name': 'Google 드라이브 브리지',
              'tier': 'system',
              'version': '1.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'clock',
              'name': 'ClockDock',
              'tier': 'first',
              'version': '2.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
          ],
        );

        final collected =
            BodockClassShell.collectDrawerModulesForManager(manager);
        // Raw DriveManager must stay hidden, while CloudDock entry is rescued.
        expect(
          collected.any((m) => m.id.toLowerCase().contains('drive-manager')),
          isFalse,
        );
        expect(
          collected.where((m) => BodockModuleIds.canonicalize(m.id) == 'cloud'),
          hasLength(1),
        );

        final items = buildDrawerItemsFromManager(manager);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: items,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onLaunch: (_) {},
                onPinToHome: (_) {},
                onOpenBodockModule: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

        // 전체 tab: CloudDock visible, raw DriveManager hidden, Codock excluded.
        expect(find.text('CloudDock'), findsOneWidget);
        expect(find.textContaining('DriveManager'), findsNothing);
        expect(find.textContaining('Codock'), findsNothing);

        // Search "drive" -> CloudDock found (never "해당하는 앱이 없습니다").
        final searchField = find.byKey(const Key('all_apps_search_field'));
        await tester.enterText(searchField, 'drive');
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('CloudDock'), findsOneWidget);
        expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);

        // Search "드라이브" -> CloudDock found.
        await tester.enterText(searchField, '드라이브');
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('CloudDock'), findsOneWidget);
        expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);

        // Search "tbp" -> CloudDock found.
        await tester.enterText(searchField, 'tbp');
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('CloudDock'), findsOneWidget);
        expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);

        // Clear search and verify 시스템 앱 tab still shows Bodock 스토어 cleanly.
        await tester.enterText(searchField, '');
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('시스템 앱'));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Bodock 스토어'), findsOneWidget);
      },
    );

    test(
      'canonical cloud ID resolves to CloudDock brand (never DriveManager) and findModuleById skips hidden drive-manager',
      () {
        expect(bodockDisplayName('cloud', fallback: 'CloudDock'), 'CloudDock');
        expect(BodockPluginBrand.of('cloud').displayName, 'CloudDock');
        expect(bodockDisplayName('mod-cloud', fallback: 'CloudDock'), 'CloudDock');

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.seedStoreStateForTest(
          installedModules: <BodockModuleManifest>[
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'drive-manager',
              'name': 'DriveManager',
              'tier': 'first',
              'version': '1.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
          ],
        );
        final found = manager.findModuleById('mod-cloud');
        expect(found, isNotNull);
        expect(BodockModuleManager.isHiddenModuleId(found!.id), isFalse);
        expect(BodockModuleIds.canonicalize(found.id), 'cloud');
      },
    );

    testWidgets(
      'post-update-all state (8 sysmods + official cloud v2.0.0) renders single CloudDock in drawer and matches all search aliases',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        manager.seedStoreStateForTest(
          installedModules: <BodockModuleManifest>[
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'drive-manager',
              'name': 'DriveManager',
              'tier': 'first',
              'version': '1.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'sys-auth',
              'name': '인증 엔진',
              'tier': 'system',
              'version': '2.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'sys-drive',
              'name': 'Google 드라이브 브리지',
              'tier': 'system',
              'version': '2.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'sys-pdf',
              'name': 'PDF 판서 뷰어',
              'tier': 'system',
              'version': '2.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
            BodockModuleManifest.fromJson(const <String, dynamic>{
              'id': 'cloud',
              'name': 'CloudDock',
              'tier': 'first',
              'version': '2.0.0',
              'modes': <String>['classroom', 'teacher'],
            }),
          ],
        );

        final collected =
            BodockClassShell.collectDrawerModulesForManager(manager);
        final cloudMatches = collected
            .where((m) => BodockModuleIds.canonicalize(m.id) == 'cloud')
            .toList();
        expect(cloudMatches, hasLength(1));
        expect(cloudMatches.single.id, 'cloud');
        expect(cloudMatches.single.version, '2.0.0');

        final items = buildDrawerItemsFromManager(manager);
        final openedIds = <String>[];
        var dismissed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: items,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onLaunch: (_) {},
                onPinToHome: (_) {},
                onOpenBodockModule: openedIds.add,
                onClose: () => dismissed = true,
              ),
            ),
          ),
        );
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

        // 전체 tab: CloudDock visible (NOT mislabeled DriveManager and NOT dropped).
        expect(find.text('CloudDock'), findsOneWidget);
        expect(find.textContaining('DriveManager'), findsNothing);

        // Bodock 모듈 tab single-click switch shows CloudDock.
        await tester.tap(find.text('Bodock 모듈'));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('CloudDock'), findsOneWidget);

        // All 6 required search keywords find CloudDock.
        final searchField = find.byKey(const Key('all_apps_search_field'));
        for (final query in const <String>[
          'drive',
          '드라이브',
          'cloud',
          '클라우드',
          'tbp',
          '교과서',
        ]) {
          await tester.enterText(searchField, query);
          await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
          expect(find.text('CloudDock'), findsOneWidget, reason: 'query=$query');
          expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);
        }

        // First single click on search clear X clears query immediately.
        await tester.tap(find.byKey(const Key('all_apps_search_clear')));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('all_apps_search_clear')), findsNothing);

        // Tapping CloudDock launches canonical `cloud`.
        await tester.tap(find.text('CloudDock'));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(openedIds, isNotEmpty);
        expect(BodockModuleIds.canonicalize(openedIds.last), 'cloud');

        // First single click on drawer back button dismisses drawer immediately.
        await tester.tap(find.byKey(const Key('all_apps_back_button')));
        await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
        expect(dismissed, isTrue);
      },
    );
  });
}
