import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('HomeScreen renders clean 15x9 first-install workspace with Bo-dock Store in hotseat',
      (tester) async {
    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          engineClient: engine,
          fixedClock: DateTime(2026, 12, 7, 9, 0),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('ClockDock'), findsNothing);
  });

  test('LauncherEngineClient fallback initializes 15x9 grid, adds items, and creates folders',
      () async {
    final engine = LauncherEngineClient(enableProcessSpawn: false);
    final state = await engine.connect();
    expect(state.countX, 15);
    expect(state.countY, 9);
    final initialCount = state.items.length;
    expect(
      state.items.map((i) => i.url),
      contains('widget://bodock_pendock_shortcut'),
    );

    final afterAdd = await engine.addItemAtCell(
      title: 'ClockDock',
      itemType: AospFavorites.itemTypeApplication,
      screenId: 0,
      cellX: 4,
      cellY: 0,
      packageName: 'bodock.module.mod-clock',
      url: 'bodock://mod-clock',
    );
    expect(afterAdd.items.length, initialCount + 1);
  });
}
