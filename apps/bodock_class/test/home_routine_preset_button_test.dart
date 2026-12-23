import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as flutter_material;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('HomeScreen 수업 루틴 button responsiveness (Y-4)', () {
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
        await tester.pumpAndSettle();

        final hitArea = find.byKey(const Key('routine_preset_button_hit_area'));
        final button = find.byKey(const Key('routine_preset_button'));
        expect(hitArea, findsOneWidget);
        expect(button, findsOneWidget);

        // 1st click on the outer vertical hit-slop (top edge inside 8px padding).
        final rect = tester.getRect(hitArea);
        await tester.tapAt(Offset(rect.center.dx, rect.top + 2.0));
        await tester.pumpAndSettle();
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        // Close sheet cleanly.
        Navigator.of(tester.element(find.byType(RoutinePresetSheet))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // 2nd & 3rd consecutive clicks on the button must open the sheet every time.
        for (var i = 0; i < 2; i++) {
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(find.byType(RoutinePresetSheet), findsOneWidget);

          Navigator.of(tester.element(find.byType(RoutinePresetSheet))).pop();
          await tester.pumpAndSettle();
          expect(find.byType(RoutinePresetSheet), findsNothing);
        }
      },
    );
  });
}
