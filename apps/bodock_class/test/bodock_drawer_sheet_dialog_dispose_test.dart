import 'package:bodock_class/services/bodock_customization_service.dart';
import 'package:bodock_class/services/windows_desktop_shell_service.dart';
import 'package:bodock_class/widgets/bodock_drawer_sheet.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'BodockDrawerSheet customize dialog saves edits and disposes controllers cleanly',
    (tester) async {
      final manager = BodockModuleManager();
      final customization = BodockCustomizationService();
      addTearDown(() {
        manager.dispose();
        customization.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockDrawerSheet(
              manager: manager,
              customization: customization,
              onOpenModule: (_) {},
              onOpenStore: () {},
              systemApps: const [
                WindowsSystemAppEntry(
                  name: '메모장',
                  launchPath: 'notepad.exe',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to the system apps tab and long-press the entry to customize.
      await tester.tap(find.textContaining('시스템 앱').first);
      await tester.pumpAndSettle();

      final itemFinder = find.text('메모장').first;
      expect(itemFinder, findsOneWidget);

      await tester.longPress(itemFinder);
      await tester.pumpAndSettle();

      expect(find.text('아이콘 · 사진 커스텀'), findsOneWidget);

      final textFields = find.byType(TextField);
      expect(textFields, findsAtLeastNWidgets(2));
      await tester.enterText(
        textFields.at(textFields.evaluate().length - 2),
        '새 메모장',
      );
      await tester.enterText(
        textFields.at(textFields.evaluate().length - 1),
        '/tmp/pic.png',
      );

      await tester.tap(find.text('저장'));
      await tester.pumpAndSettle();

      expect(find.text('아이콘 · 사진 커스텀'), findsNothing);
      expect(find.text('새 메모장'), findsOneWidget);

      // Re-open and cancel to verify cancel path also disposes cleanly.
      await tester.longPress(find.text('새 메모장').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();

      expect(find.text('아이콘 · 사진 커스텀'), findsNothing);
    },
  );
}
