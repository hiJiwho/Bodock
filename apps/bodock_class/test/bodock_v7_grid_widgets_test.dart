import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/models/launcher_preferences.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('LauncherGridOption v7 ultra-fine grid profiles', () {
    test('grid15x9 and grid9x15 have expected dimensions, orientation, and defaults',
        () {
      expect(LauncherGridOption.grid15x9.columns, 15);
      expect(LauncherGridOption.grid15x9.rows, 9);
      expect(LauncherGridOption.grid15x9.label, '15×9');
      expect(LauncherGridOption.grid15x9.isLandscapeProfile, isTrue);
      expect(LauncherGridOption.grid15x9.isFineGrid, isTrue);

      expect(LauncherGridOption.grid9x15.columns, 9);
      expect(LauncherGridOption.grid9x15.rows, 15);
      expect(LauncherGridOption.grid9x15.label, '9×15');
      expect(LauncherGridOption.grid9x15.isLandscapeProfile, isFalse);
      expect(LauncherGridOption.grid9x15.isFineGrid, isTrue);

      expect(LauncherGridOption.defaultLandscape, LauncherGridOption.grid15x9);
      expect(LauncherGridOption.defaultPortrait, LauncherGridOption.grid9x15);

      expect(
        LauncherGridOption.fromDimensions(15, 9),
        LauncherGridOption.grid15x9,
      );
      expect(
        LauncherGridOption.fromDimensions(9, 15),
        LauncherGridOption.grid9x15,
      );
    });
  });

  group('WebWidgetCard v7 fluid responsive widget tests', () {
    const responsiveSizes = <(String label, Size size, int spanX, int spanY)>[
      ('tight_120x110', Size(120, 110), 2, 2),
      ('wide_strip_260x105', Size(260, 105), 4, 2),
      ('spacious_320x260', Size(320, 260), 4, 3),
    ];

    Future<void> pumpWidgetCard({
      required WidgetTester tester,
      required String kind,
      required String title,
      required Size size,
      required int spanX,
      required int spanY,
      required BodockModuleManager manager,
      int colorValue = 0xFF6366F1,
    }) async {
      final item = LauncherItem(
        id: 700,
        title: title,
        itemType: AospFavorites.itemTypeCustomAppWidget,
        spanX: spanX,
        spanY: spanY,
        url: 'widget://$kind',
        packageName: 'widget.$kind',
        colorValue: colorValue,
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
                  now: DateTime(2026, 12, 5, 10, 25, 30),
                  manager: manager,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets(
      'bodock_random_picker renders cleanly at all sizes and spin/dice taps work without throwing',
      (tester) async {
        final manager = BodockModuleManager();
        try {

        for (final (label, size, spanX, spanY) in responsiveSizes) {
          await pumpWidgetCard(
            tester: tester,
            kind: 'bodock_random_picker',
            title: 'RandomDock 뽑기',
            size: size,
            spanX: spanX,
            spanY: spanY,
            manager: manager,
            colorValue: 0xFFA855F7,
          );

          expect(tester.takeException(), isNull, reason: 'Render error at $label');

          // Tap spin (뽑기) button or result area
          final spinBtn = find.textContaining('뽑기');
          final sparkleBtn = find.byIcon(Icons.auto_awesome_rounded);
          if (spinBtn.evaluate().isNotEmpty) {
            await tester.tap(spinBtn.first);
          } else if (sparkleBtn.evaluate().isNotEmpty) {
            await tester.tap(sparkleBtn.first);
          } else {
            await tester.tap(find.byType(WebWidgetCard));
          }
          await tester.pump(const Duration(milliseconds: 900));
          expect(tester.takeException(), isNull);

          // Tap dice (주사위 / casino icon)
          final diceIcon = find.byIcon(Icons.casino_rounded);
          expect(
            diceIcon,
            findsAtLeastNWidgets(1),
            reason: 'Expected dice button on bodock_random_picker at $label',
          );
          await tester.tap(diceIcon.first);
          await tester.pump(const Duration(milliseconds: 950));
          expect(tester.takeException(), isNull);
          expect(tester.takeException(), isNull, reason: 'Tap error at $label');

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
        } finally {
          manager.dispose();
        }
      },
    );

    testWidgets(
      'bodock_cloud_storage renders QR/OTP state cleanly without overflow at all sizes',
      (tester) async {
        final manager = BodockModuleManager();
        try {

        for (final (label, size, spanX, spanY) in responsiveSizes) {
          await pumpWidgetCard(
            tester: tester,
            kind: 'bodock_cloud_storage',
            title: 'CloudDock',
            size: size,
            spanX: spanX,
            spanY: spanY,
            manager: manager,
            colorValue: 0xFF2563EB,
          );

          expect(tester.takeException(), isNull, reason: 'Cloud overflow at $label');
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
        } finally {
          manager.dispose();
        }
      },
    );

    testWidgets(
      'Teacher widgets (timetable, otp, mealcall, msg) render with zero RenderFlex overflow at all sizes',
      (tester) async {
        final manager = BodockModuleManager();
        try {

        const teacherWidgets = <(String kind, String title, int color)>[
          ('bodock_teacher_timetable', '교사 시간표', 0xFF6366F1),
          ('bodock_teacher_otp', '전자칠판 OTP', 0xFF2563EB),
          ('bodock_teacher_mealcall', '원탭 급식 호출', 0xFFF97316),
          ('bodock_teacher_msg', '원탭 교실 쪽지', 0xFF3B82F6),
        ];

        for (final (kind, title, color) in teacherWidgets) {
          for (final (label, size, spanX, spanY) in responsiveSizes) {
            await pumpWidgetCard(
              tester: tester,
              kind: kind,
              title: title,
              size: size,
              spanX: spanX,
              spanY: spanY,
              manager: manager,
              colorValue: color,
            );

            expect(tester.takeException(), isNull, reason: 'Teacher overflow for $kind at $label');
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        }
        } finally {
          manager.dispose();
        }
      },
    );
  });
}
