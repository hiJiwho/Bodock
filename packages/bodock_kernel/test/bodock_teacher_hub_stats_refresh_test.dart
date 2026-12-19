import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const teacherHubManifest = BodockModuleManifest(
    id: 'teacher-hub',
    name: 'TeacherHub',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  testWidgets(
      'TeacherHub loads assessment/meal-call/message counts on entry and recalculates on refresh',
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

    // Seed initial KV state before entering TeacherHub.
    await manager.syscalls.kvSet('mod-assessment', 'items', <Map<String, dynamic>>[
      {'id': 'a1', 'subject': '국어', 'title': '독후감 제출', 'done': false},
      {'id': 'a2', 'subject': '수학', 'title': '함수 수행평가', 'done': false},
    ]);
    await manager.syscalls.kvSet('sys-school', 'meal_call_history', <Map<String, dynamic>>[
      {'grade': 1, 'classNo': 2, 'time': '12:10', 'sender': '교사'},
    ]);
    await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', <Map<String, dynamic>>[
      {'id': 'm1', 'text': '과학실 이동', 'target': 'ALL', 'time': '09:10'},
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockModuleView(
            manager: manager,
            module: teacherHubManifest,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Switch to '학급 관리' tab where 수행평가 / 급식 호출 / 학급 쪽지 badges live.
    await tester.tap(find.byKey(const Key('bodock_teacher_tab_manage')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
      '2건',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_meal-call'))).data,
      '1건',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_class-msg'))).data,
      '1건',
    );

    // Simulate new records created in other modules after initial entry.
    await manager.syscalls.kvSet('mod-assessment', 'items', <Map<String, dynamic>>[
      {'id': 'a1', 'subject': '국어', 'title': '독후감 제출', 'done': false},
      {'id': 'a2', 'subject': '수학', 'title': '함수 수행평가', 'done': false},
      {'id': 'a3', 'subject': '영어', 'title': '말하기 평가', 'done': false},
    ]);
    await manager.syscalls.kvSet('sys-school', 'meal_call_history', <Map<String, dynamic>>[
      {'grade': 1, 'classNo': 2, 'time': '12:10', 'sender': '교사'},
      {'grade': 1, 'classNo': 3, 'time': '12:15', 'sender': '교사'},
    ]);
    await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', <Map<String, dynamic>>[
      {'id': 'm1', 'text': '과학실 이동', 'target': 'ALL', 'time': '09:10'},
      {'id': 'm2', 'text': '청소 안내', 'target': 'ALL', 'time': '15:10'},
      {'id': 'm3', 'text': '가정통신문', 'target': 'ALL', 'time': '15:20'},
    ]);

    // Trigger TeacherHub refresh ('동기화') and verify badges recalculate.
    await tester.tap(find.byKey(const Key('bodock_teacher_hub_refresh_button')));
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_assessment'))).data,
      '3건',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_meal-call'))).data,
      '2건',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('bodock_teacher_badge_class-msg'))).data,
      '3건',
    );
  });
}
