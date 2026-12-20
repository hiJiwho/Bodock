import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'bodock_teacher_mealcall home widget uses saved custom message and supports cancel/recall',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const customMsg = '2학년 3반 손 씻고 1급식실로 오세요!';
      await tester.runAsync(() async {
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 2,
          classNo: 3,
          teacherName: '김지후',
        );
        await manager.syscalls
            .kvSet('sys-school', 'meal_call_message', customMsg);
      });

      final rtdbCalls = <Map<String, dynamic>>[];
      manager.syscalls.registerService('sys-rtdb', (method, params) async {
        rtdbCalls.add({
          'method': method,
          'params': Map<String, dynamic>.from(params),
        });
        return <String, dynamic>{'ok': true, 'status': 200};
      });

      final item = LauncherItem(
        id: 'bodock_teacher_mealcall'.hashCode,
        title: 'MealCallDock · 원탭 급식 호출',
        itemType: AospFavorites.itemTypeCustomAppWidget,
        spanX: 4,
        spanY: 2,
        url: 'widget://bodock_teacher_mealcall',
        packageName: 'widget.bodock_teacher_mealcall',
        colorValue: 0xFF6366F1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: Center(
              child: SizedBox(
                width: 320,
                height: 150,
                child: WebWidgetCard(
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  now: DateTime(2026, 12, 20, 12, 5, 0),
                  manager: manager,
                  onRefresh: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Dispatch meal call from home widget -> uses saved custom message
      await tester.tap(find.text('급식 호출'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(rtdbCalls, hasLength(1));
      expect(rtdbCalls.first['method'], 'sendMealCall');
      expect(rtdbCalls.first['params']['mealMessage'], customMsg);
      expect(rtdbCalls.first['params']['message'], customMsg);
      expect(rtdbCalls.first['params']['grade'], 2);
      expect(rtdbCalls.first['params']['classNum'], 3);

      // Cancel button appears and dispatches cancelMealCall
      final cancelBtn = find.byKey(
        const Key('bodock_teacher_mealcall_widget_cancel_btn'),
      );
      expect(cancelBtn, findsOneWidget);
      await tester.tap(cancelBtn);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(rtdbCalls, hasLength(2));
      expect(rtdbCalls.last['method'], 'cancelMealCall');
      expect(rtdbCalls.last['params']['grade'], 2);
      expect(rtdbCalls.last['params']['classNum'], 3);
      expect(cancelBtn, findsNothing);

      // Drain 2600ms feedback timer cleanly before teardown
      await tester.pump(const Duration(seconds: 3));
    },
  );
}
