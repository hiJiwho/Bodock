@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as flutter_material;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 4}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('HomeScreen 수업 루틴 & 앱 서랍 pill responsiveness (R47)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'opens RoutinePresetSheet reliably on outer vertical hit-slop and 3 repeated clicks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              flutter_material.DefaultMaterialLocalizations.delegate,
            ],
            home: HomeScreen(bodockManager: manager),
          ),
        );
        await _pumpBounded(tester);

        final hitArea = find.byKey(const Key('routine_preset_button_hit_area'));
        final button = find.byKey(const Key('routine_preset_button'));
        expect(hitArea, findsOneWidget);
        expect(button, findsOneWidget);

        // 1st click on the outer vertical hit-slop (top edge inside 8px padding).
        final rect = tester.getRect(hitArea);
        await tester.tapAt(Offset(rect.center.dx, rect.top + 2.0));
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        // Close sheet cleanly.
        Navigator.of(tester.element(find.byType(RoutinePresetSheet))).pop();
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // 2nd click on bottom edge inside 8px padding.
        await tester.tapAt(Offset(rect.center.dx, rect.bottom - 2.0));
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        Navigator.of(tester.element(find.byType(RoutinePresetSheet))).pop();
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // 3rd click directly on button center.
        await tester.tap(button);
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        Navigator.of(tester.element(find.byType(RoutinePresetSheet))).pop();
        await _pumpBounded(tester);
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // Verify App Drawer pill also responds cleanly (unified single InkWell).
        final drawerPill = find.byKey(const Key('all_apps_drawer_handle'));
        expect(drawerPill, findsOneWidget);
        await tester.tap(drawerPill);
        await _pumpBounded(tester);
        expect(find.byType(AllAppsDrawer), findsOneWidget);
      },
    );
  });
}
