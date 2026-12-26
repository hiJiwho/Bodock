@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object> _profilePrefs() => <String, Object>{
      'bodock_oobe_profile_v1': jsonEncode(<String, dynamic>{
        'role': 'class',
        'schoolId': '7010057',
        'schoolName': '테스트중학교',
        'atptCode': 'B10',
        'sdSchulCode': '7010057',
        'grade': 2,
        'classNo': 1,
        'oobeCompleted': true,
      }),
    };

Future<void> _pumpMealCard(
  WidgetTester tester, {
  required BodockModuleManager? manager,
  required DateTime now,
  Size size = const Size(280, 220),
}) async {
  final item = LauncherItem(
    id: 'meal-today'.hashCode,
    title: 'EatDock · 오늘 급식',
    itemType: AospFavorites.itemTypeCustomAppWidget,
    spanX: 4,
    spanY: 4,
    url: 'widget://bodock_meal_today',
    packageName: 'widget.bodock_meal_today',
    colorValue: 0xFFFBBF24,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: WebWidgetCard(
              item: item,
              settings: const LauncherVisualSettings(),
              isResizing: false,
              onOpen: () {},
              onSecondaryTap: null,
              onResizeDelta: (_, _) {},
              onExitResize: () {},
              now: now,
              manager: manager,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _pumpShellLikeHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final engine = LauncherEngineClient(enableProcessSpawn: false);
  await tester.pumpWidget(
    MaterialApp(
      home: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () {},
        },
        child: Focus(
          autofocus: true,
          child: HomeScreen(
            engineClient: engine,
            fixedClock: DateTime(2026, 12, 21, 9, 0),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BDK-R48-S1: home EatDock widget never shows fabricated or stale meal data', () {
    testWidgets('renders empty state without 785 Kcal sample when no NEIS cache exists', (tester) async {
      await _pumpMealCard(tester, manager: null, now: DateTime(2026, 12, 27, 9, 0));
      expect(find.textContaining('785 Kcal'), findsNothing);
      expect(find.textContaining('현미밥'), findsNothing);
      expect(find.text('급식 정보가 없습니다'), findsOneWidget);
    });

    testWidgets('previous-day cached meal is not shown as today meal', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        ..._profilePrefs(),
        'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
          'requestedYmd': '20261226',
          'ymd': '20261226',
          'origin': 'neis',
          'dishes': <String>['어제 급식'],
          'calories': '800 Kcal',
        }),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.nowOverride = () => DateTime(2026, 12, 27, 9, 0);
      await tester.runAsync(() => manager.loadLocalStateForSubWindow());

      await _pumpMealCard(tester, manager: manager, now: DateTime(2026, 12, 27, 9, 0));
      expect(find.textContaining('어제 급식'), findsNothing);
      expect(find.textContaining('800 Kcal'), findsNothing);
      expect(find.text('급식 정보가 없습니다'), findsOneWidget);
    });

    testWidgets('fresh same-day cached meal still renders dishes and calories', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        ..._profilePrefs(),
        'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
          'requestedYmd': '20261227',
          'ymd': '20261227',
          'origin': 'neis',
          'dishes': <String>['김치찌개', '계란말이'],
          'calories': '812 Kcal',
        }),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.nowOverride = () => DateTime(2026, 12, 27, 9, 0);
      await tester.runAsync(() => manager.loadLocalStateForSubWindow());

      await _pumpMealCard(tester, manager: manager, now: DateTime(2026, 12, 27, 9, 0));
      expect(find.textContaining('812 Kcal'), findsOneWidget);
      expect(find.textContaining('김치찌개'), findsOneWidget);
    });
  });

  group('BDK-R48-S6: Escape closes overlays immediately after opening', () {
    testWidgets('app drawer closes on first Escape even when focus is on shell ancestor', (tester) async {
      await _pumpShellLikeHome(tester);
      await tester.tap(find.byKey(const Key('all_apps_drawer_handle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(AllAppsDrawer), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(AllAppsDrawer), findsNothing);
    });

    testWidgets('routine preset sheet closes on first Escape', (tester) async {
      await _pumpShellLikeHome(tester);
      await tester.tap(find.byKey(const Key('routine_preset_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(RoutinePresetSheet), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(RoutinePresetSheet), findsNothing);
    });

    testWidgets(
      'store dialog + third-party dialog: first Esc closes only the dialog, second Esc closes the store',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        barrierDismissible: true,
                        barrierColor: Colors.black54,
                        builder: (storeCtx) {
                          void handleStoreEscape() {
                            if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
                            final route = ModalRoute.of(storeCtx);
                            if (route != null && !route.isCurrent) return;
                            Navigator.of(storeCtx).maybePop();
                          }

                          return CallbackShortcuts(
                            bindings: <ShortcutActivator, VoidCallback>{
                              const SingleActivator(LogicalKeyboardKey.escape): handleStoreEscape,
                            },
                            child: Focus(
                              autofocus: true,
                              onKeyEvent: (_, event) {
                                if (event is KeyDownEvent &&
                                    event.logicalKey == LogicalKeyboardKey.escape) {
                                  handleStoreEscape();
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: Dialog(
                                backgroundColor: Colors.transparent,
                                child: SizedBox(
                                  width: 860,
                                  height: 640,
                                  child: Scaffold(
                                    body: BodockStoreView(
                                      manager: manager,
                                      onClose: () => Navigator.of(storeCtx).maybePop(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                    child: const Text('open store'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('open store'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('서드파티 설치'), findsOneWidget);

        await tester.tap(find.text('서드파티 설치'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('서드파티 모듈 설치'), findsOneWidget);

        // First Escape immediately after opening (no click inside the dialog).
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('서드파티 모듈 설치'), findsNothing);
        expect(find.text('서드파티 설치'), findsOneWidget,
            reason: 'store dialog must stay open after closing only the sub-dialog');

        // Second Escape closes the store dialog itself.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('서드파티 설치'), findsNothing);
      },
    );
  });

  group('BDK-R48-S5: local .web.BDM sample path chip fills an absolute path', () {
    testWidgets('예시 경로 채우기 fills an absolute path', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BodockStoreView(manager: manager)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('서드파티 설치'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('예시 경로 채우기'));
      await tester.pump();

      // The kernel store view builds Flutter's own material TextField, which is
      // a different type from material_ui's TextField imported by this test.
      final dynamic field = tester.widget(
        find.byKey(const ValueKey('bodock_thirdparty_input_file')),
      );
      final text = (field.controller?.text as String?) ?? '';
      expect(text, isNot('./my-module.web.BDM'));
      expect(text.endsWith('my-module.web.BDM'), isTrue);
      expect(text.startsWith('/') || text.startsWith(r'C:\'), isTrue,
          reason: 'sample path must be absolute: $text');

      await tester.tap(find.text('취소'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}
