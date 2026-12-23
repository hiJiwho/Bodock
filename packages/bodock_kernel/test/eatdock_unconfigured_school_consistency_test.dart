import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('EatDock unconfigured school consistency across Today & Tomorrow (Y-3)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('getMeal returns empty unconfigured payload for both today and tomorrow when no school is set', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      expect(manager.schoolName, isEmpty);
      expect(manager.atptCode, isEmpty);
      expect(manager.sdSchulCode, isEmpty);

      final today = await manager.fetchMeal(offsetDays: 0);
      final tomorrow = await manager.fetchMeal(offsetDays: 1);

      expect(today['origin'], 'unconfigured');
      expect(today['unconfigured'], isTrue);
      expect(today['dishes'], isEmpty);

      expect(tomorrow['origin'], 'unconfigured');
      expect(tomorrow['unconfigured'], isTrue);
      expect(tomorrow['dishes'], isEmpty);
    });

    testWidgets(
      'EatDock shows unconfigured school notice consistently on both 오늘 and 내일 tabs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        const eatManifest = BodockModuleManifest(
          id: 'mod-meal',
          name: 'EatDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:meal/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                module: eatManifest,
                manager: manager,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Today tab -> shows unconfigured school notice, no demo/NEIS dishes.
        expect(find.text('학교 정보가 설정되지 않았습니다.'), findsOneWidget);
        expect(find.text('현미밥'), findsNothing);

        // Switch to Tomorrow tab -> must ALSO show unconfigured school notice, never demo/NEIS dishes.
        await tester.tap(find.byKey(const Key('bodock_meal_tomorrow_tab')));
        await tester.pumpAndSettle();

        expect(find.text('학교 정보가 설정되지 않았습니다.'), findsOneWidget);
        expect(find.text('현미밥'), findsNothing);
      },
    );
  });
}
