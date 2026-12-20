import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  bool isAllAppsDrawerOpen(WidgetTester tester) {
    return find.byType(AllAppsDrawer).evaluate().isNotEmpty;
  }

  Rect getHandleGlobalRect(WidgetTester tester) {
    final handleFinder = find.byKey(const Key('all_apps_drawer_handle'));
    expect(handleFinder, findsOneWidget);
    final box = tester.renderObject<RenderBox>(handleFinder);
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  Future<void> tapAndSettleDrawer(WidgetTester tester, Offset position) async {
    await tester.tapAt(position);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> pumpHome(
    WidgetTester tester, {
    required Size viewportSize,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: HomeScreen(
          engineClient: engine,
          fixedClock: DateTime(2026, 12, 18, 9, 0),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('all_apps_drawer_handle visual vs hit-test alignment', () {
    testWidgets(
      'desktop viewport: tapping visual rect center opens drawer; tapping 24px outside does not',
      (tester) async {
        await pumpHome(tester, viewportSize: const Size(1280, 800));

        expect(tester.takeException(), isNull);
        expect(isAllAppsDrawerOpen(tester), isFalse);
        final rect = getHandleGlobalRect(tester);
        expect(rect.height, greaterThanOrEqualTo(32.0));
        expect(rect.width, greaterThanOrEqualTo(48.0));

        // 24px outside the handle rect (horizontally left & above) must NOT open drawer.
        // Note: rect.right + 24.0 now lands on the adjacent routine_preset_button
        // added in Track G (8px*s gap), which opens RoutinePresetSheet.
        await tapAndSettleDrawer(tester, Offset(rect.left - 24.0, rect.center.dy));
        expect(isAllAppsDrawerOpen(tester), isFalse);

        await tapAndSettleDrawer(tester, Offset(rect.center.dx, rect.top - 24.0));
        expect(isAllAppsDrawerOpen(tester), isFalse);

        // Tapping exact visual center MUST open the drawer
        await tapAndSettleDrawer(tester, rect.center);
        expect(isAllAppsDrawerOpen(tester), isTrue);
      },
    );

    testWidgets(
      'high text scale: no handle overflow and 8px vertical hit slop opens drawer',
      (tester) async {
        await pumpHome(
          tester,
          viewportSize: const Size(1280, 960),
          textScale: 1.4,
        );

        expect(tester.takeException(), isNull);
        expect(isAllAppsDrawerOpen(tester), isFalse);

        final rect = getHandleGlobalRect(tester);
        expect(rect.height, greaterThanOrEqualTo(32.0));

        // 24px above handle rect must NOT open drawer
        await tapAndSettleDrawer(tester, Offset(rect.center.dx, rect.top - 24.0));
        expect(isAllAppsDrawerOpen(tester), isFalse);

        // Within 8px vertical hit comfort (top - 4px) opens drawer
        await tapAndSettleDrawer(tester, Offset(rect.center.dx, rect.top - 4.0));
        expect(isAllAppsDrawerOpen(tester), isTrue);
      },
    );
  });
}
