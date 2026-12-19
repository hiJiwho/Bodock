import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'TaskDock swipe toggles completion with strikethrough and dim opacity',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const taskManifest = BodockModuleManifest(
        id: 'taskdock',
        name: 'TaskDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: taskManifest,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('bodock_assessment_title_input')),
        '내일 과제 제출',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('과제 제출'), findsOneWidget);

      await tester.fling(find.text('과제 제출'), const Offset(650, 0), 1000);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(Dismissible),
          matching: find.text('완료'),
        ),
        findsOneWidget,
      );
      final doneText = tester.widget<Text>(find.text('과제 제출'));
      expect(doneText.style?.decoration, TextDecoration.lineThrough);
      final opacityWidget = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.text('과제 제출'),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(opacityWidget.opacity, lessThan(1.0));

      // Swipe right again to restore active state.
      await tester.fling(find.text('과제 제출'), const Offset(650, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('D-1'), findsOneWidget);
    },
  );
}
