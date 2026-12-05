import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/main.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/widgets/workspace_grid.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget buildTestApp({
    required LauncherEngineClient engine,
    Size surfaceSize = const Size(412, 915),
  }) {
    return MaterialApp(
      theme: ThemeData.dark(),
      home: MediaQuery(
        data: MediaQueryData(size: surfaceSize),
        child: HomeScreen(
          engineClient: engine,
          fixedClock: DateTime(2026, 12, 4, 9, 41),
        ),
      ),
    );
  }

  testWidgets(
      'HomeScreen renders AOSP 4x5 workspace, At a Glance, Google folder, Hotseat, and QSB',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    // At a Glance row 0 widget
    expect(find.byKey(const Key('at_a_glance_date')), findsOneWidget);
    expect(find.text('Fri, Dec 4'), findsOneWidget);

    // Default 4x5 AOSP apps & Google folder
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Play Store'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Clock'), findsOneWidget);
    expect(find.text('Calculator'), findsOneWidget);
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);

    // Exact AOSP QSB Search Pill (no fake all-apps button)
    expect(find.byKey(const Key('horizontal_hotseat')), findsOneWidget);
    expect(find.byKey(const Key('vertical_hotseat')), findsNothing);
    expect(find.byKey(const Key('qsb_search_bar')), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);
    expect(find.byKey(const Key('open_all_apps_button')), findsNothing);
  });

  testWidgets(
      'Tablet/Desktop 1280x800 uses right-edge vertical hotseat, 6x5 wide grid, floating All Apps, and 2-pane Widgets',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(
      buildTestApp(engine: engine, surfaceSize: const Size(1280, 800)),
    );
    await tester.pumpAndSettle();

    // Right-edge vertical hotseat + 6x5 workspace grid
    expect(find.byKey(const Key('vertical_hotseat')), findsOneWidget);
    expect(find.byKey(const Key('horizontal_hotseat')), findsNothing);
    final hotseatRect = tester.getRect(find.byKey(const Key('vertical_hotseat')));
    expect(hotseatRect.right, closeTo(1280, 12));
    expect(hotseatRect.height, greaterThan(400));

    final grid = tester.widget<WorkspaceGrid>(find.byType(WorkspaceGrid).first);
    expect(grid.countX, 6);
    expect(grid.countY, 5);

    // Floating tablet All Apps sheet
    await tester.tap(find.byKey(const Key('qsb_search_bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('all_apps_tablet_sheet')), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Two-pane Widgets Picker
    await tester.longPressAt(const Offset(600, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_option_widgets')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('widgets_two_pane_layout')), findsOneWidget);
    expect(find.byKey(const Key('widgets_left_pane')), findsOneWidget);
    expect(find.byKey(const Key('widgets_right_pane')), findsOneWidget);
  });

  testWidgets(
      'Live resize portrait 412x915 <-> landscape 1280x800 preserves all items and toggles vertical hotseat',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: HomeScreen(
          engineClient: engine,
          fixedClock: DateTime(2026, 12, 4, 9, 41),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('horizontal_hotseat')), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);

    // Resize live to 1280x800 landscape
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vertical_hotseat')), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);

    // Resize live back to 412x915 portrait
    tester.view.physicalSize = const Size(412, 915);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('horizontal_hotseat')), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets(
      'FHD 1920x1080 and 4K 3840x2160 render vertical hotseat, 6x5 grid, and floating sheets with zero overflow',
      (WidgetTester tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1.0;

    for (final size in const [Size(1920, 1080), Size(3840, 2160)]) {
      tester.view.physicalSize = size;
      final engine = LauncherEngineClient(enableProcessSpawn: false);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(size),
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: HomeScreen(
              engineClient: engine,
              fixedClock: DateTime(2026, 12, 4, 9, 41),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vertical_hotseat')), findsOneWidget);
      final grid =
          tester.widget<WorkspaceGrid>(find.byType(WorkspaceGrid).first);
      expect(grid.countX, 6);
      expect(grid.countY, 5);

      await tester.tap(find.byKey(const Key('qsb_search_bar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('all_apps_tablet_sheet')), findsOneWidget);
    }
  });

  testWidgets('Folder dialog opens Google folder and supports inline AOSP rename',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();

    // Verify 4 default children inside Google folder in exact AOSP 2x2 grid
    expect(find.text('Gmail'), findsOneWidget);
    expect(find.text('Maps'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);

    final folderGrid = tester.widget<GridView>(find.byType(GridView).first);
    final delegate =
        folderGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);

    // Inline FolderNameEditText rename
    await tester.enterText(
      find.byKey(const Key('folder_name_edit_field')),
      'Workspace Apps',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    // Dismiss folder dialog by tapping outside
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('Workspace Apps'), findsOneWidget);
  });

  testWidgets(
      'AllAppsDrawer opens via QSB, searches apps, and pins app to Home via popup',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const Launcher3App());
    await tester.pumpAndSettle();

    // Tap QSB to open All Apps drawer
    await tester.tap(find.byKey(const Key('qsb_search_bar')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('all_apps_search_field')), findsOneWidget);
    expect(find.text('Search apps'), findsOneWidget);
    expect(find.byKey(const Key('all_apps_fast_scroller')), findsOneWidget);

    // Search for an app not currently on the home screen (e.g. Drive)
    await tester.enterText(
      find.byKey(const Key('all_apps_search_field')),
      'Drive',
    );
    await tester.pumpAndSettle();

    expect(find.text('Drive'), findsAtLeastNWidgets(1));

    // Empty search message check
    await tester.enterText(
      find.byKey(const Key('all_apps_search_field')),
      'NonExistentAppXYZ',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('No apps found matching "NonExistentAppXYZ"'),
      findsOneWidget,
    );

    // Clear search and search Drive again to pin via long-press menu
    await tester.tap(find.byKey(const Key('all_apps_search_clear')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('all_apps_search_field')),
      'Drive',
    );
    await tester.pumpAndSettle();

    // Long press Drive without dragging to open AOSP popup -> Add to Home
    await tester.longPress(find.text('Drive').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('all_apps_option_add_to_home')), findsOneWidget);
    await tester.tap(find.byKey(const Key('all_apps_option_add_to_home')));
    await tester.pumpAndSettle();

    // Drawer dismissed and Drive is now on Home workspace
    expect(find.text('Drive'), findsOneWidget);
  });

  testWidgets(
      'Empty workspace menu shows exact 3 AOSP options and Widgets Picker adds placeholder widget',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    // Long press empty workspace area (row 1-2 is empty between At a Glance and Google folder)
    await tester.longPressAt(const Offset(206, 300));
    await tester.pumpAndSettle();

    // Exact 3 AOSP OptionsPopupView items
    expect(find.byKey(const Key('home_option_wallpaper_style')), findsOneWidget);
    expect(find.byKey(const Key('home_option_widgets')), findsOneWidget);
    expect(find.byKey(const Key('home_option_home_settings')), findsOneWidget);
    expect(find.text('Wallpaper & style'), findsOneWidget);
    expect(find.text('Widgets'), findsOneWidget);
    expect(find.text('Home settings'), findsOneWidget);

    // Open Widgets picker
    await tester.tap(find.byKey(const Key('home_option_widgets')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('widgets_search_field')), findsOneWidget);
    expect(find.text('Analog Clock'), findsOneWidget);
    expect(find.text('2 × 2'), findsOneWidget);

    // Tap "+ Add" on the pre-selected Analog Clock widget
    expect(find.byKey(const Key('widget_add_analog_clock')), findsOneWidget);
    await tester.tap(find.byKey(const Key('widget_add_analog_clock')));
    await tester.pumpAndSettle();

    // Verify Analog Clock widget was added to engine state
    final state = await engine.getState();
    expect(
      state.items.any((item) => item.title == 'Analog Clock' && item.isWidget),
      isTrue,
    );
  });

  testWidgets(
      'Home Settings shows authentic AOSP preferences, toggles switches, and switches grid 4x5 -> 5x5',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    // Open Home Options -> Home settings
    await tester.longPressAt(const Offset(206, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_option_home_settings')));
    await tester.pumpAndSettle();

    expect(find.text('Home settings'), findsAtLeastNWidgets(1));
    expect(find.byKey(const Key('pref_icon_badging')), findsOneWidget);
    expect(find.byKey(const Key('pref_add_icon_to_home')), findsOneWidget);
    expect(find.byKey(const Key('pref_allowRotation')), findsOneWidget);
    expect(find.byKey(const Key('pref_grid_option')), findsOneWidget);

    // Toggle Notification dots & Allow home screen rotation
    await tester.tap(find.byKey(const Key('pref_icon_badging')));
    await tester.pumpAndSettle();
    expect(find.text('On'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pref_allowRotation')));
    await tester.pumpAndSettle();

    // Switch grid to 5x5
    await tester.scrollUntilVisible(
      find.byKey(const Key('pref_grid_option')),
      150,
    );
    await tester.tap(find.byKey(const Key('pref_grid_option')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('grid_option_5x5')));
    await tester.pumpAndSettle();

    // Return to Home screen and verify 5x5 grid applied
    await tester.tap(find.byKey(const Key('home_settings_back_button')));
    await tester.pumpAndSettle();

    final grid = tester.widget<WorkspaceGrid>(find.byType(WorkspaceGrid).first);
    expect(grid.countX, 5);
    expect(grid.countY, 5);

    // Regression: tapping Wallpaper & style from Home Settings must not double-pop HomeScreen
    await tester.longPressAt(const Offset(206, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_option_home_settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('pref_wallpaper_style')),
      150,
    );
    await tester.tap(find.byKey(const Key('pref_wallpaper_style')));
    await tester.pumpAndSettle();
    expect(find.text('Wallpaper & style'), findsOneWidget);
    expect(find.text('Dusk Lavender'), findsOneWidget);
    expect(find.byKey(const Key('wallpaper_sheet_handle')), findsOneWidget);
    // Regression: drag handle sits near top of WallpaperStyleSheet (no large blank top gap)
    final handleTop =
        tester.getTopLeft(find.byKey(const Key('wallpaper_sheet_handle'))).dy;
    final sheetTitleTop = tester.getTopLeft(find.text('Wallpaper & style')).dy;
    expect(sheetTitleTop - handleTop, lessThan(36));

    await tester.tap(find.byKey(const Key('wallpaper_preset_dusk_lavender')));
    await tester.pumpAndSettle();
    // HomeScreen is still alive on the navigator stack!
    expect(find.byKey(const Key('qsb_search_bar')), findsOneWidget);
  });

  testWidgets('Suggestions toggle in Home Settings live-hides All Apps prediction row',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    // Open All Apps -> prediction row visible by default
    await tester.tap(find.byKey(const Key('qsb_search_bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('all_apps_prediction_row')), findsOneWidget);

    // Dismiss All Apps by tapping top scrim
    await tester.tapAt(const Offset(206, 15));
    await tester.pumpAndSettle();

    // Open Home Settings -> Suggestions -> toggle off All Apps suggestions
    await tester.longPressAt(const Offset(206, 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_option_home_settings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('pref_suggestions')), 150);
    await tester.tap(find.byKey(const Key('pref_suggestions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pref_suggestions_all_apps_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_settings_back_button')));
    await tester.pumpAndSettle();

    // Open All Apps again -> prediction row hidden
    await tester.tap(find.byKey(const Key('qsb_search_bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('all_apps_prediction_row')), findsNothing);
  });

  testWidgets('Stationary long-press on Home icon opens AOSP PopupContainerWithArrow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = LauncherEngineClient(enableProcessSpawn: false);
    await tester.pumpWidget(buildTestApp(engine: engine));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Photos'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('item_option_app_info')), findsOneWidget);
    expect(find.byKey(const Key('item_option_remove')), findsOneWidget);
  });

  test(
      'LauncherEngineClient fallback supports addItemAtCell, dropOnItem folder creation, renameFolder, and initGrid',
      () async {
    final engine = LauncherEngineClient(enableProcessSpawn: false);
    final initial = await engine.connect();
    expect(initial.countX, 4);
    expect(initial.countY, 5);
    expect(initial.hotseatItems.length, 4);

    // Add item at an exact cell
    final afterAdd = await engine.addItemAtCell(
      title: 'Keep Notes',
      itemType: AospFavorites.itemTypeApplication,
      screenId: 0,
      cellX: 1,
      cellY: 1,
      packageName: 'com.google.android.keep',
    );
    final added = afterAdd.items.firstWhere((i) => i.title == 'Keep Notes');
    expect(added.cellX, 1);
    expect(added.cellY, 1);

    // Combine two icons into a new folder via dropOnItem
    final clock = afterAdd.items.firstWhere((i) => i.title == 'Clock');
    final calc = afterAdd.items.firstWhere((i) => i.title == 'Calculator');
    final afterFolder = await engine.dropOnItem(
      targetItemId: clock.id,
      draggedItemId: calc.id,
      title: 'Utilities',
    );
    final folder = afterFolder.items.firstWhere(
      (i) => i.isFolder && i.title == 'Utilities',
    );
    expect(folder.folderItems.length, 2);

    // Rename folder
    final afterRename = await engine.renameFolder(
      folderId: folder.id,
      title: 'Tools',
    );
    expect(
      afterRename.items.any((i) => i.id == folder.id && i.title == 'Tools'),
      isTrue,
    );

    // Switch grid to 5x5 (5 columns + 5 Hotseat icons)
    final grid5x5 = await engine.initGrid(
      countX: 5,
      countY: 5,
      cellWidth: 96,
      cellHeight: 110,
      hotseatCount: 5,
    );
    expect(grid5x5.countX, 5);
    expect(grid5x5.countY, 5);
    expect(grid5x5.hotseatItems.length, 5);

    // Pinned At a Glance (clock_weather) stays locked at (0, 0) even when dragging over row 0
    final contacts = grid5x5.items.firstWhere((i) => i.title == 'Contacts');
    final afterRow0Drag = await engine.commitReorder(
      itemId: contacts.id,
      targetScreenId: 0,
      pixelX: 48,
      pixelY: 20,
    );
    final smartspace =
        afterRow0Drag.items.firstWhere((i) => i.isPinnedSmartspace);
    expect(smartspace.cellX, 0);
    expect(smartspace.cellY, 0);
    expect(smartspace.spanX, 5);

    // 4-item Google folder uses exact AOSP FolderGridOrganizer 2x2 grid
    final google = afterRow0Drag.items.firstWhere((i) => i.title == 'Google');
    expect(google.folderCountX, 2);
    expect(google.folderCountY, 2);
  });

  test('LauncherEngineClient communicates via JSON-RPC transport', () async {
    final recordedMethods = <String>[];
    final client = LauncherEngineClient(
      rpcTransport: (requestJson) async {
        final map = jsonDecode(requestJson) as Map<String, dynamic>;
        recordedMethods.add(map['method'] as String);
        return jsonEncode({
          'ok': true,
          'countX': 4,
          'countY': 5,
          'cellWidth': 96,
          'cellHeight': 110,
          'screenOrder': [0],
          'items': [
            {
              'id': 42,
              'title': 'AOSP',
              'itemType': AospFavorites.itemTypeDeepShortcut,
              'cellX': 1,
              'cellY': 2,
              'spanX': 1,
              'spanY': 1,
            },
          ],
          'hotseatItems': const [],
        });
      },
    );

    final state = await client.connect();
    expect(state.backend, EngineBackend.androidJava);
    expect(state.items.single.id, 42);
    await client.renameFolder(folderId: 8, title: 'Renamed');
    expect(recordedMethods, ['getState', 'renameFolder']);
  });
}
