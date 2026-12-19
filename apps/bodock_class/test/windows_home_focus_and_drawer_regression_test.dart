import 'package:bodock_class/screens/home_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'closing AllAppsDrawer invokes onAllAppsClosed so Ctrl+K shortcut focus is restored',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final shellFocusNode = FocusNode(debugLabel: 'test_shell_focus');
      addTearDown(shellFocusNode.dispose);

      var ctrlKTriggered = 0;
      var drawerClosedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                  () => ctrlKTriggered++,
            },
            child: Focus(
              focusNode: shellFocusNode,
              autofocus: true,
              child: HomeScreen(
                fixedClock: DateTime(2026, 12, 19, 10, 30),
                onAllAppsClosed: () {
                  drawerClosedCount++;
                  shellFocusNode.requestFocus();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Verify Ctrl+K works initially.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(ctrlKTriggered, 1);

      // Open All Apps drawer via swipe up on home workspace.
      await tester.fling(find.byType(HomeScreen), const Offset(0, -300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Dismiss All Apps drawer via system back.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(drawerClosedCount, greaterThanOrEqualTo(1));
      expect(shellFocusNode.hasFocus, isTrue);

      // Verify Ctrl+K still works after drawer closes.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(ctrlKTriggered, 2);
    },
  );
}
