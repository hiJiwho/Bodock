import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track 3: BodockClassroomIdentity (Boardest-style hidden classroom account + FCM/SSE)', () {
    test('derives deterministic hidden classroom email and RTDB/FCM paths', () {
      const id = BodockClassroomIdentity(
        schoolId: '7010537',
        grade: 3,
        classNum: 2,
      );
      expect(id.classKey, '3-2');
      expect(id.hiddenEmail, '302@7010537.bodock.local');
      expect(id.fcmTokenRtdbPath, 'fcm_tokens/7010537/3-2');
      expect(id.mealCallRtdbPath, 'eat_calls/7010537_3_2.json');
      expect(id.classMessageRtdbPath, 'messages/7010537/3-2/latest.json');
    });

    test('distinguishes native FCM platforms from Windows SSE fallback', () {
      expect(
        BodockClassroomIdentity.supportsNativeFcm(isWeb: true, isWindows: false),
        isTrue,
      );
      expect(
        BodockClassroomIdentity.supportsNativeFcm(isWeb: false, isWindows: true),
        isFalse,
      );
    });
  });

  group('Track 3: BodockRootBootstrapPlan (Frozen Kernel + Root Module)', () {
    test('parses and serializes dynamic bootstrap plan without host reinstall', () {
      final plan = BodockRootBootstrapPlan.fromJson(<String, dynamic>{
        'rootModuleId': 'root',
        'rootVersion': '1.0.0',
        'oobeModuleId': 'oobe',
        'bootstrapModules': <String>['timetable', 'meal', 'clock', 'class-msg'],
        'defaultWidgets': <String>['clock', 'timetable'],
      });
      expect(plan.rootModuleId, kBodockRootModuleId);
      expect(plan.requiresHostReinstall, isFalse);
      expect(plan.bootstrapModules, containsAll(<String>['timetable', 'meal']));
      expect(plan.toJson()['defaultWidgets'], <String>['clock', 'timetable']);
    });
  });
}
