import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_class/widgets/widgets_picker_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestWidgetModuleManager extends BodockModuleManager {
  _TestWidgetModuleManager(this._testModules);

  final List<BodockModuleManifest> _testModules;

  @override
  List<BodockModuleManifest> get installedModules => _testModules;

  @override
  BodockModuleManifest? findModuleById(String id) {
    for (final m in _testModules) {
      if (m.id == id) return m;
    }
    return super.findModuleById(id);
  }
}

void main() {
  group('Home Widget Picker & Grid Rendering for installed .BDM widgets', () {
    late Directory tmpDir;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_picker_bdm_test_');
      evcRuntime = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'WidgetsPickerSheet shows installed hasWidget==true .BDM modules, excludes non-widget/system modules, and adds widget://bodock_mod/<id>',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final widgetMod = BodockModuleManifest.fromJson({
          'id': 'codock-weather-card',
          'name': '코독 날씨 카드',
          'version': '0.9.7',
          'tier': 'third',
          'format': 'web.BDM',
          'entry': 'index.html',
          'hasWidget': true,
          'description': 'Codock에서 만든 교실 날씨 홈 위젯',
          'accentColor': '#00C49A',
          'widget': {
            'enabled': true,
            'entry': 'widget.html',
            'defaultSpanX': 3,
            'defaultSpanY': 2,
            'minSpanX': 2,
            'minSpanY': 1,
            'maxSpanX': 6,
            'maxSpanY': 6,
          },
        });
        final nonWidgetMod = BodockModuleManifest.fromJson({
          'id': 'codock-plain-app',
          'name': '위젯 없는 일반 앱',
          'version': '0.9.7',
          'tier': 'third',
          'format': 'web.BDM',
          'entry': 'index.html',
          'hasWidget': false,
        });

        final manager = _TestWidgetModuleManager([widgetMod, nonWidgetMod])
          ..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        Map<String, Object?>? addedWidget;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WidgetsPickerSheet(
                settings: const LauncherVisualSettings(),
                bodockManager: manager,
                isTwoPaneLayout: false,
                onAddWidget: ({
                  required String title,
                  required String url,
                  required int spanX,
                  required int spanY,
                  required int colorValue,
                }) async {
                  addedWidget = {
                    'title': title,
                    'url': url,
                    'spanX': spanX,
                    'spanY': spanY,
                    'colorValue': colorValue,
                  };
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filter via search box so the dynamic BDM group is immediately visible
        final searchField = find.byType(TextField);
        expect(searchField, findsOneWidget);
        await tester.enterText(searchField, '코독 날씨');
        await tester.pumpAndSettle();

        expect(find.text('코독 날씨 카드'), findsWidgets);
        expect(find.text('위젯 없는 일반 앱'), findsNothing);

        final cell = find.byKey(
          const Key('widget_cell_bodock_mod_codock-weather-card'),
        );
        expect(cell, findsOneWidget);
        await tester.tap(cell);
        await tester.pumpAndSettle();

        final addBtn = find.byKey(
          const Key('widget_add_bodock_mod_codock-weather-card'),
        );
        expect(addBtn, findsOneWidget);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        expect(addedWidget, isNotNull);
        expect(addedWidget!['title'], '코독 날씨 카드');
        expect(addedWidget!['url'], 'widget://bodock_mod/codock-weather-card');
        expect(addedWidget!['spanX'], 3);
        expect(addedWidget!['spanY'], 2);

        // Now verify WebWidgetCard renders BodockModuleView(isWidgetMode: true) on the home grid!
        final homeItem = LauncherItem(
          id: 901,
          title: addedWidget!['title'] as String,
          itemType: AospFavorites.itemTypeCustomAppWidget,
          container: AospFavorites.containerDesktop,
          screenId: 0,
          cellX: 0,
          cellY: 0,
          spanX: addedWidget!['spanX'] as int,
          spanY: addedWidget!['spanY'] as int,
          url: addedWidget!['url'] as String,
          colorValue: addedWidget!['colorValue'] as int,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 220,
                child: WebWidgetCard(
                  item: homeItem,
                  settings: const LauncherVisualSettings(),
                  manager: manager,
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final modViewFinder = find.byType(BodockModuleView);
        expect(modViewFinder, findsOneWidget);
        final modView = tester.widget<BodockModuleView>(modViewFinder);
        expect(modView.module.id, 'codock-weather-card');
        expect(modView.isWidgetMode, isTrue);
        expect(modView.spanX, 3);
        expect(modView.spanY, 2);
        expect(modView.hideHeader, isTrue);
      },
    );
  });
}
