import 'dart:io';

import 'package:bodock_class/screens/bodock_class_shell.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyClassroomAlertManager extends BodockModuleManager {
  BodockClassroomAlert? respondedAlert;
  String? respondedValue;
  bool dismissedDirectly = false;

  @override
  Future<void> respondToClassroomAlert(
    BodockClassroomAlert alert, {
    required String response,
    String? responseText,
  }) async {
    respondedAlert = alert;
    respondedValue = response;
  }

  @override
  void dismissClassroomAlert() {
    dismissedDirectly = true;
    super.dismissClassroomAlert();
  }
}

void main() {
  test('confirmClassroomAlertBanner calls respondToClassroomAlert(confirmed) instead of dismissClassroomAlert', () async {
    final spy = _SpyClassroomAlertManager();
    addTearDown(spy.dispose);

    final alert = BodockClassroomAlert(
      id: 'meal_101',
      type: 'meal_call',
      title: '급식 호출',
      body: '1학년 1반 급식실로 오세요!',
      from: '김지후',
      docId: '7081508_1_1',
      sentAtMs: DateTime(2026, 12, 21, 9, 0).millisecondsSinceEpoch,
    );

    await confirmClassroomAlertBanner(spy, alert);

    expect(spy.dismissedDirectly, isFalse);
    expect(spy.respondedAlert, same(alert));
    expect(spy.respondedValue, 'confirmed');
  });

  test('bodock_class_shell confirm button delegates to confirmClassroomAlertBanner (not dismissClassroomAlert)', () {
    final shellSrc = File('lib/screens/bodock_class_shell.dart').readAsStringSync();
    expect(shellSrc, contains("Key('classroom_alert_confirm_button')"));
    expect(shellSrc, contains('confirmClassroomAlertBanner('));
    expect(shellSrc, isNot(contains('onPressed: _manager.dismissClassroomAlert')));
  });
}
