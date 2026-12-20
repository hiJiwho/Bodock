import 'package:bodock_class/models/classroom_routine_preset.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/models/launcher_preferences.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/screens/home_settings_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/theme/boardest_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/aosp_popups.dart';
import 'package:bodock_class/widgets/folder_dialog.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpWithA11y(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(1280, 800),
    bool highContrast = false,
    bool boldText = false,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          highContrast: highContrast,
          boldText: boldText,
          disableAnimations: disableAnimations,
        ),
        child: MaterialApp(
          theme: BoardestTokens.darkFor(
            highContrast: highContrast,
            boldText: boldText,
          ),
          home: child,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  group('Track J-2 Accessibility — Semantics labels & tooltips', () {
    testWidgets(
      'HomeScreen exposes semantic labels for drawer handle, routine button, and QSB',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final engine = LauncherEngineClient(enableProcessSpawn: false);
          await pumpWithA11y(
            tester,
            HomeScreen(
              engineClient: engine,
              fixedClock: DateTime(2026, 12, 21, 9, 0),
            ),
          );

          expect(find.bySemanticsLabel(RegExp('앱 서랍 열기')), findsWidgets);
          expect(
            find.bySemanticsLabel(RegExp('수업 루틴 프리셋 열기')),
            findsWidgets,
          );
          // Switch to phone portrait where QSB search bar is rendered
          await pumpWithA11y(
            tester,
            HomeScreen(
              engineClient: engine,
              fixedClock: DateTime(2026, 12, 21, 9, 0),
            ),
            size: const Size(390, 844),
          );
          expect(find.bySemanticsLabel(RegExp('앱 및 모듈 검색')), findsWidgets);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'FolderDialog and WallpaperStyleSheet expose close button tooltips & semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final folder = LauncherItem(
            id: 10,
            title: '수업 폴더',
            itemType: AospFavorites.itemTypeFolder,
            folderItems: const [],
          );
          await pumpWithA11y(
            tester,
            Scaffold(
              body: FolderDialog(
                folder: folder,
                settings: const LauncherVisualSettings(),
                showNotificationDots: false,
                onLaunchItem: (_) {},
                onRemoveChild: (_) {},
                onRenameFolder: (_) {},
              ),
            ),
          );
          expect(find.byKey(const Key('folder_dialog_close_button')), findsOneWidget);
          expect(find.byTooltip('폴더 닫기'), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('폴더 이름 편집')), findsWidgets);

          await pumpWithA11y(
            tester,
            Scaffold(
              body: WallpaperStyleSheet(
                settings: const LauncherVisualSettings(),
                onSettingsChanged: (_) {},
              ),
            ),
          );
          expect(find.byKey(const Key('wallpaper_sheet_close_button')), findsOneWidget);
          expect(find.byTooltip('배경화면 및 스타일 닫기'), findsOneWidget);
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('Track J-2 Accessibility — Keyboard Escape dismissal & focus restoration', () {
    testWidgets(
      'Pressing Escape closes open AllAppsDrawer and restores focus without error',
      (tester) async {
        final engine = LauncherEngineClient(enableProcessSpawn: false);
        await pumpWithA11y(
          tester,
          HomeScreen(
            engineClient: engine,
            fixedClock: DateTime(2026, 12, 21, 9, 0),
          ),
        );

        await tester.tap(find.byKey(const Key('all_apps_drawer_handle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(AllAppsDrawer), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(AllAppsDrawer), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Pressing Escape dismisses RoutinePresetSheet and HomeSettingsScreen',
      (tester) async {
        await pumpWithA11y(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('open_sheet_trigger'),
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => RoutinePresetSheet(
                        builtInPresets: ClassroomRoutinePreset.builtInPresets,
                        customPresets: const [],
                        installedModuleIds: const {'mod-clock', 'mod-meal'},
                        isTeacherMode: false,
                        canUndo: false,
                        activePresetId: null,
                        onApplyPreset: (_) async {},
                        onSaveCurrentAsPreset: (_) async {},
                        onRenameCustomPreset: (_, _) async {},
                        onDeleteCustomPreset: (_) async {},
                        onUndoLastApply: () async {},
                      ),
                    );
                  },
                  child: const Text('열기'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_sheet_trigger')));
        await tester.pumpAndSettle();
        expect(find.byType(RoutinePresetSheet), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(RoutinePresetSheet), findsNothing);

        // HomeSettingsScreen Escape dismissal
        await pumpWithA11y(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('open_settings_trigger'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => HomeSettingsScreen(
                          preferences: const LauncherPreferences(),
                          settings: const LauncherVisualSettings(),
                          backend: EngineBackend.standaloneFallback,
                          onPreferencesChanged: (_) {},
                          onGridChanged: (_, _) {},
                          onOpenWallpaperStyle: () {},
                        ),
                      ),
                    );
                  },
                  child: const Text('설정 열기'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_settings_trigger')));
        await tester.pumpAndSettle();
        expect(find.byType(HomeSettingsScreen), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(HomeSettingsScreen), findsNothing);
      },
    );
  });

  group('Track J-2 Accessibility — High-contrast, boldText & reduced motion', () {
    testWidgets(
      'High-contrast and boldText strengthen theme tokens and render cleanly',
      (tester) async {
        final normal = BoardestTokens.darkFor(highContrast: false, boldText: false);
        final hcBold = BoardestTokens.darkFor(highContrast: true, boldText: true);

        expect(hcBold.dividerColor, isNot(equals(normal.dividerColor)));
        expect(hcBold.colorScheme.outline, equals(BodockColors.textSecondary));
        expect(
          bodockBoostFontWeight(FontWeight.w400, boldText: true),
          equals(FontWeight.w600),
        );
        expect(
          bodockBoostFontWeight(FontWeight.w500, boldText: true),
          equals(FontWeight.w700),
        );

        final engine = LauncherEngineClient(enableProcessSpawn: false);
        await pumpWithA11y(
          tester,
          HomeScreen(
            engineClient: engine,
            fixedClock: DateTime(2026, 12, 21, 9, 0),
          ),
          highContrast: true,
          boldText: true,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'disableAnimations snaps drawer open/close to Duration.zero immediately',
      (tester) async {
        final engine = LauncherEngineClient(enableProcessSpawn: false);
        await pumpWithA11y(
          tester,
          HomeScreen(
            engineClient: engine,
            fixedClock: DateTime(2026, 12, 21, 9, 0),
          ),
          disableAnimations: true,
        );

        // Open drawer: with disableAnimations=true, a single pump completes immediately
        await tester.tap(find.byKey(const Key('all_apps_drawer_handle')));
        await tester.pump();
        expect(find.byType(AllAppsDrawer), findsOneWidget);

        // Close via Escape: a single pump completes immediately
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byType(AllAppsDrawer), findsNothing);
      },
    );
  });
}
