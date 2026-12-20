import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Defect 4-B: App drawer lists & searches TimetableDock and MsgDock',
      () {
    List<LauncherItem> buildDrawerItems() => const <LauncherItem>[
          LauncherItem(
            id: 5001,
            title: 'TimetableDock',
            itemType: AospFavorites.itemTypeApplication,
            url: 'bodock://mod-timetable',
            packageName: 'bodock.module.mod-timetable',
          ),
          LauncherItem(
            id: 5002,
            title: 'MsgDock',
            itemType: AospFavorites.itemTypeApplication,
            url: 'bodock://mod-msgdock-teacher',
            packageName: 'bodock.module.mod-msgdock-teacher',
          ),
          LauncherItem(
            id: 5003,
            title: 'EatDock',
            itemType: AospFavorites.itemTypeApplication,
            url: 'bodock://mod-meal',
            packageName: 'bodock.module.mod-meal',
          ),
        ];

    testWidgets(
        'Classroom mode shows TimetableDock & MsgDock and matches Korean search 시간표 / 쪽지',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      expect(manager.userRole, 'class');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockDrawerModuleScope(
              manager: manager,
              onOpenBodockModule: (_) {},
              child: AllAppsDrawer(
                apps: buildDrawerItems(),
                settings: const LauncherVisualSettings(),
                onLaunch: (_) {},
                onPinToHome: (_) {},
                bodockManager: manager,
                onOpenBodockModule: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both apps appear in the drawer in classroom mode
      expect(find.text('TimetableDock'), findsWidgets);
      expect(find.text('MsgDock'), findsWidgets);
      // Invariants: Codock and TBP must never appear in Bo-dock app drawer
      expect(find.textContaining('Codock'), findsNothing);
      expect(find.textContaining('TBP'), findsNothing);

      // Search "시간표" -> TimetableDock
      final searchField = find.byType(TextField).first;
      await tester.enterText(searchField, '시간표');
      await tester.pumpAndSettle();
      expect(find.text('TimetableDock'), findsWidgets);
      expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);

      // Search "쪽지" -> MsgDock
      await tester.enterText(searchField, '쪽지');
      await tester.pumpAndSettle();
      expect(find.text('MsgDock'), findsWidgets);
      expect(find.textContaining('해당하는 앱이 없습니다'), findsNothing);
    });
  });
}
