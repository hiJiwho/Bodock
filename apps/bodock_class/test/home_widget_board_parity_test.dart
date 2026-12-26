import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_class/widgets/widgets_picker_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const allBodockWidgets = <(String kind, String title, String expectedModule)>[
    ('bodock_big_clock', 'ClockDock · 큰 시계', 'mod-clock'),
    ('bodock_remaining_time', 'ClockDock · 남은 시간', 'mod-clock'),
    ('bodock_daily_timetable', 'TimetableDock · 일간 시간표', 'mod-timetable'),
    ('bodock_current_class', 'TimetableDock · 지금 수업', 'mod-timetable'),
    ('bodock_meal_today', 'EatDock · 오늘 급식', 'mod-meal'),
    ('bodock_meal_tomorrow', 'EatDock · 내일 급식', 'mod-meal'),
    ('bodock_pendock_shortcut', 'PenDock · 칠판 판서', 'mod-pendock'),
    ('bodock_cloud_storage', 'CloudDock · 라이브 QR & Drive', 'mod-cloud'),
    ('bodock_random_picker', 'RandomDock · 발표자 & 주사위', 'mod-randomdock'),
    ('bodock_assessment_list', 'TaskDock · 수행평가 & 알림장', 'mod-assessment'),
    ('bodock_teacher_timetable', 'TeacherDock · 교사 오늘 시간표', 'mod-teacher'),
    ('bodock_teacher_otp', 'CloudDock · 전자칠판 60초 OTP', 'mod-cloud'),
    ('bodock_teacher_mealcall', 'MealCallDock · 원탭 급식 호출', 'mod-mealcall-teacher'),
    ('bodock_teacher_msg', 'MsgDock · 원탭 교실 쪽지', 'mod-msgdock-teacher'),
  ];

  const allAospWidgets = <(String kind, String title)>[
    ('analog_clock', '아날로그 시계'),
    ('digital_clock', '디지털 시계'),
    ('clock_weather', '한눈에 보기'),
    ('weather_forecast', '날씨 예보'),
    ('calendar_agenda', '다가오는 일정'),
    ('search_bar', '검색창'),
    ('quick_note', '빠른 메모'),
    ('android_app_widget', 'Android 시스템 위젯'),
  ];

  const layoutMatrix = <(String label, Size size, int spanX, int spanY)>[
    ('1x1_micro_72x72', Size(72, 72), 1, 1),
    ('2x1_strip_160x72', Size(160, 72), 2, 1),
    ('1x2_tall_84x160', Size(84, 160), 1, 2),
    ('2x2_compact_120x110', Size(120, 110), 2, 2),
    ('wide_strip_260x105', Size(260, 105), 4, 2),
    ('spacious_340x260', Size(340, 260), 4, 4),
  ];

  Future<void> pumpCard(
    WidgetTester tester, {
    required String kind,
    required String title,
    required Size size,
    required int spanX,
    required int spanY,
    BodockModuleManager? manager,
    bool isResizing = false,
    VoidCallback? onOpen,
    ValueChanged<String>? onOpenModule,
    VoidCallback? onRefresh,
    void Function(int dx, int dy)? onResizeDelta,
    VoidCallback? onExitResize,
  }) async {
    final item = LauncherItem(
      id: kind.hashCode,
      title: title,
      itemType: AospFavorites.itemTypeCustomAppWidget,
      spanX: spanX,
      spanY: spanY,
      url: 'widget://$kind',
      packageName: 'widget.$kind',
      colorValue: 0xFF6366F1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0A0F1D),
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: WebWidgetCard(
                item: item,
                settings: const LauncherVisualSettings(),
                isResizing: isResizing,
                onOpen: onOpen ?? () {},
                onSecondaryTap: null,
                onResizeDelta: onResizeDelta ?? (_, _) {},
                onExitResize: onExitResize ?? () {},
                now: DateTime(2026, 12, 18, 10, 25, 30),
                manager: manager,
                onOpenModule: onOpenModule,
                onRefresh: onRefresh,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('Home Widget Board Parity & Zero-Overflow Regression', () {
    testWidgets(
      'Regression: bodock_pendock_shortcut (web_widget_card.dart:882) has 0 overflow at tight & compact sizes',
      (tester) async {
        const tightSizes = <(String, Size, int, int)>[
          ('64x64', Size(64, 64), 1, 1),
          ('84x74', Size(84, 74), 1, 1),
          ('120x84', Size(120, 84), 2, 1),
          ('130x98', Size(130, 98), 2, 2),
          ('168x112', Size(168, 112), 3, 2),
          ('300x200', Size(300, 200), 4, 3),
        ];

        for (final (label, size, sx, sy) in tightSizes) {
          await pumpCard(
            tester,
            kind: 'bodock_pendock_shortcut',
            title: 'PenDock · 칠판 판서',
            size: size,
            spanX: sx,
            spanY: sy,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'bodock_pendock_shortcut overflowed at $label ($size)',
          );
          expect(find.text('판서 바로 열기'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'All 14 Bo-dock module widgets render with 0 RenderFlex overflow across 1x1 to 4x4 sizes',
      (tester) async {
        final manager = BodockModuleManager();
        try {
          for (final (kind, title, _) in allBodockWidgets) {
            for (final (label, size, sx, sy) in layoutMatrix) {
              await pumpCard(
                tester,
                kind: kind,
                title: title,
                size: size,
                spanX: sx,
                spanY: sy,
                manager: manager,
              );
              expect(
                tester.takeException(),
                isNull,
                reason: 'RenderFlex overflow on $kind at $label ($size)',
              );
            }
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        } finally {
          manager.dispose();
        }
      },
    );

    testWidgets(
      'All standard AOSP & Android AppWidget cards render with 0 overflow across tight and spacious sizes',
      (tester) async {
        for (final (kind, title) in allAospWidgets) {
          for (final (label, size, sx, sy) in layoutMatrix) {
            await pumpCard(
              tester,
              kind: kind,
              title: title,
              size: size,
              spanX: sx,
              spanY: sy,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow on standard widget $kind at $label ($size)',
            );
          }
        }
      },
    );

    testWidgets(
      'Refresh, open-module, and resize callbacks work cleanly on WebWidgetCard',
      (tester) async {
        var refreshCount = 0;
        String? openedModule;

        await pumpCard(
          tester,
          kind: 'bodock_meal_today',
          title: 'EatDock · 오늘 급식',
          size: const Size(260, 200),
          spanX: 4,
          spanY: 4,
          onRefresh: () => refreshCount++,
          onOpenModule: (modId) => openedModule = modId,
        );

        final refreshFinder = find.byKey(const Key('widget_refresh_bodock_meal_today'));
        expect(refreshFinder, findsOneWidget);
        await tester.tap(refreshFinder);
        await tester.pump();
        expect(refreshCount, 1);

        // BDK-R48-S1: no sample menu/calorie is fabricated without NEIS data.
        expect(find.textContaining('현미밥'), findsNothing);
        expect(find.textContaining('785 Kcal'), findsNothing);

        // Tap card body to open module
        await tester.tap(find.text('급식 정보가 없습니다'));
        await tester.pump();
        expect(openedModule, 'mod-meal');

        // Enter resize mode and verify exit resize on tap
        var exitedResize = false;
        await pumpCard(
          tester,
          kind: 'bodock_meal_today',
          title: 'EatDock · 오늘 급식',
          size: const Size(260, 200),
          spanX: 4,
          spanY: 4,
          isResizing: true,
          onExitResize: () => exitedResize = true,
        );
        // Refresh button hidden during resize mode
        expect(
          find.byKey(const Key('widget_refresh_bodock_meal_today')),
          findsNothing,
        );
        await tester.tapAt(tester.getCenter(find.byType(WebWidgetCard)));
        await tester.pump();
        expect(exitedResize, isTrue);
      },
    );
  });

  group('WidgetsPickerSheet Module Parity & Callbacks', () {
    const expectedBodockGroups = <String>[
      'bodock_timetable',
      'bodock_clock',
      'bodock_meal',
      'bodock_pendock',
      'bodock_cloud',
      'bodock_random',
      'bodock_task',
      'bodock_teacher',
    ];

    testWidgets(
      'Two-pane picker lists all Bo-dock module groups, previews render without overflow, and add callback fires',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? addedTitle;
        String? addedUrl;
        int? addedSpanX;
        int? addedSpanY;
        var closed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WidgetsPickerSheet(
                settings: const LauncherVisualSettings(),
                isTwoPaneLayout: true,
                onAddWidget: ({
                  required String title,
                  required String url,
                  required int spanX,
                  required int spanY,
                  required int colorValue,
                }) {
                  addedTitle = title;
                  addedUrl = url;
                  addedSpanX = spanX;
                  addedSpanY = spanY;
                },
                onClose: () => closed = true,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);

        final leftPaneScrollable = find
            .descendant(
              of: find.byKey(const Key('widgets_left_pane')),
              matching: find.byType(Scrollable),
            )
            .last;

        for (final groupId in expectedBodockGroups) {
          final groupFinder = find.byKey(Key('widget_group_$groupId'));
          await tester.scrollUntilVisible(
            groupFinder,
            120,
            scrollable: leftPaneScrollable,
          );
          expect(groupFinder, findsOneWidget, reason: 'Missing group $groupId');
          await tester.tap(groupFinder);
          await tester.pump(const Duration(milliseconds: 80));
          expect(
            tester.takeException(),
            isNull,
            reason: 'Preview overflow in picker group $groupId',
          );
        }

        // Select PenDock group and add bodock_pendock_shortcut
        final penGroup = find.byKey(const Key('widget_group_bodock_pendock'));
        await tester.scrollUntilVisible(
          penGroup,
          -120,
          scrollable: leftPaneScrollable,
        );
        await tester.tap(penGroup);
        await tester.pump(const Duration(milliseconds: 80));

        final addBtn = find.byKey(const Key('widget_add_bodock_pendock_shortcut'));
        expect(addBtn, findsOneWidget);
        await tester.tap(addBtn);
        await tester.pump();

        expect(addedUrl, 'widget://bodock_pendock_shortcut');
        expect(addedTitle, contains('PenDock'));
        expect(addedSpanX, 3);
        expect(addedSpanY, 2);
        expect(closed, isTrue);
      },
    );

    testWidgets(
      'Single-pane picker searches Korean widget labels cleanly and adds selected widget',
      (tester) async {
        tester.view.physicalSize = const Size(420, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? addedUrl;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WidgetsPickerSheet(
                settings: const LauncherVisualSettings(),
                isTwoPaneLayout: false,
                onAddWidget: ({
                  required String title,
                  required String url,
                  required int spanX,
                  required int spanY,
                  required int colorValue,
                }) {
                  addedUrl = url;
                },
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('widgets_search_field')),
          '판서',
        );
        await tester.pump(const Duration(milliseconds: 80));

        final penCell = find.byKey(const Key('widget_cell_bodock_pendock_shortcut'));
        expect(penCell, findsOneWidget);
        await tester.tap(penCell);
        await tester.pump(const Duration(milliseconds: 80));

        final addBtn = find.byKey(const Key('widget_add_bodock_pendock_shortcut'));
        expect(addBtn, findsOneWidget);
        await tester.tap(addBtn);
        await tester.pump();

        expect(addedUrl, 'widget://bodock_pendock_shortcut');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
