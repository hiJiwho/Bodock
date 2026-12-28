import 'package:bodock_class/features/teacher/classroom_display_screen.dart';
import 'package:bodock_class/features/teacher/teacher_home.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('W6: TeacherDock 교실 화면 열기 opens ClassroomDisplayScreen (not TimetableDock)', () {
    testWidgets('tapping 교실 화면 열기 opens ClassroomDisplayScreen and ESC closes it', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await manager.saveOobeProfile(
        role: 'teacher',
        schoolId: '7010083',
        schoolName: '서울고등학교',
        grade: 2,
        classNo: 3,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TeacherHome(
              manager: manager,
              onOpenStore: () {},
              onOpenSettings: () {},
              onOpenClassScreen: () {
                Navigator.of(ctx).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ClassroomDisplayScreen(
                      manager: manager,
                      nowOverride: DateTime(2026, 12, 28, 10, 15, 0),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to '도구' tab
      await tester.tap(find.text('도구'));
      await tester.pumpAndSettle();

      // Tap '교실 화면 열기'
      final openBtn = find.byKey(const Key('teacher_home_open_class_screen_tile'));
      expect(openBtn, findsOneWidget);
      await tester.tap(openBtn);
      await tester.pumpAndSettle();

      // Verify ClassroomDisplayScreen is opened (NOT TimetableDock)
      expect(find.byKey(const Key('bodock_classroom_display_screen')), findsOneWidget);
      expect(find.textContaining('서울고등학교'), findsWidgets);
      expect(find.text('10:15:00'), findsOneWidget);
      expect(find.byKey(const Key('bodock_timetable_empty_state')), findsNothing);

      // Press ESC -> closes ClassroomDisplayScreen back to TeacherHome
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_classroom_display_screen')), findsNothing);
      expect(find.text('교사 도구'), findsOneWidget);
    });
  });
}
