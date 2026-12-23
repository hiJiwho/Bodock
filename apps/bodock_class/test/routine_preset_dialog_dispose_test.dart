import 'package:bodock_class/models/classroom_routine_preset.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'RoutinePresetSheet save and rename dialogs dispose controllers without pending timers',
    (WidgetTester tester) async {
      String? savedName;
      String? renamedTo;
      final customPreset = ClassroomRoutinePreset(
        id: 'custom_1',
        name: '기존 프리셋',
        description: '사용자 저장 프리셋',
        isBuiltIn: false,
        countX: 15,
        countY: 9,
        screenOrder: const [0],
        items: const [],
        hotseatItems: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoutinePresetSheet(
              builtInPresets: const [],
              customPresets: [customPreset],
              installedModuleIds: const <String>{},
              isTeacherMode: true,
              canUndo: false,
              onApplyPreset: (_) async {},
              onSaveCurrentAsPreset: (name) async {
                savedName = name;
              },
              onRenameCustomPreset: (_, newName) async {
                renamedTo = newName;
              },
              onDeleteCustomPreset: (_) async {},
              onUndoLastApply: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open save dialog, enter name, confirm, and verify no lingering delayed timer.
      await tester.tap(find.byKey(const Key('routine_preset_save_current_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('routine_preset_save_name_field')),
        '과학 실험 수업',
      );
      await tester.tap(find.byKey(const Key('routine_preset_save_confirm_button')));
      await tester.pumpAndSettle();
      expect(savedName, '과학 실험 수업');

      // 2. Open rename dialog, update name, confirm, and verify immediate clean teardown.
      await tester.tap(
        find.byKey(Key('routine_preset_rename_${customPreset.id}')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('routine_preset_rename_field')),
        '수정된 프리셋',
      );
      await tester.tap(
        find.byKey(const Key('routine_preset_rename_confirm_button')),
      );
      await tester.pumpAndSettle();
      expect(renamedTo, '수정된 프리셋');

      // Teardown immediately without extra wait: Flutter test harness fails if
      // any Future.delayed timer is still pending.
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
