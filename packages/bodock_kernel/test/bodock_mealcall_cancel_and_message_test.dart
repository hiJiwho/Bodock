import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mealCallManifest = BodockModuleManifest(
    id: 'meal-call',
    name: 'MealCallDock',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  testWidgets(
      'MealCallDock saves & dispatches custom call message and supports cancel/recall',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    final rtdbCalls = <Map<String, dynamic>>[];
    manager.syscalls.registerService('sys-rtdb', (method, params) async {
      rtdbCalls.add({'method': method, 'params': Map<String, dynamic>.from(params)});
      return <String, dynamic>{'ok': true, 'status': 200};
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockModuleView(
            manager: manager,
            module: mealCallManifest,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Edit custom message and save
    const customMsg = '1학년 2반 손 씻고 급식실로 내려오세요!';
    await tester.enterText(
      find.byKey(const Key('bodock_mealcall_message_input')),
      customMsg,
    );
    await tester.tap(find.byKey(const Key('bodock_mealcall_save_message_btn')));
    await tester.pump(const Duration(milliseconds: 50));

    // Select 2학년 3반 and send call
    await tester.tap(find.byKey(const Key('bodock_mealcall_grade_2')));
    await tester.tap(find.byKey(const Key('bodock_mealcall_class_3')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('bodock_mealcall_send_button')));
    await tester.pump(const Duration(milliseconds: 100));

    // Verify custom message was persisted & sent
    expect(rtdbCalls.length, 1);
    expect(rtdbCalls.first['method'], 'sendMealCall');
    expect(rtdbCalls.first['params']['mealMessage'], customMsg);
    expect(rtdbCalls.first['params']['grade'], 2);
    expect(rtdbCalls.first['params']['classNo'], 3);
    expect(find.textContaining('최근 호출: 2학년 3반'), findsOneWidget);
    expect(find.textContaining(customMsg), findsWidgets);

    // Cancel / recall the latest call from the status banner
    await tester.tap(
      find.byKey(const Key('bodock_mealcall_cancel_latest_button')),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(rtdbCalls.length, 2);
    expect(rtdbCalls.last['method'], 'cancelMealCall');
    expect(rtdbCalls.last['params']['grade'], 2);
    expect(rtdbCalls.last['params']['classNo'], 3);
    expect(find.textContaining('호출 취소됨: 2학년 3반'), findsOneWidget);
    expect(
      find.byKey(const Key('bodock_mealcall_cancel_latest_button')),
      findsNothing,
    );
  });
}
