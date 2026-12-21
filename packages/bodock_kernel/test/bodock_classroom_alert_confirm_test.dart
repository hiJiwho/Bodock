import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('respondToClassroomAlert RTDB acknowledgement & banner dismissal', () {
    test('meal_call confirm PATCHes eat_calls/<docId> with called:false and clears active banner', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_confirm_meal_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final requests = <({String method, String path, Map<String, dynamic> body})>[];
      final mockClient = MockClient((request) async {
        requests.add((
          method: request.method,
          path: request.url.path,
          body: jsonDecode(request.body) as Map<String, dynamic>,
        ));
        return http.Response('{}', 200);
      });

      final manager = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(mockClient);
      await manager.initialize();
      await manager.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 1,
      );
      addTearDown(manager.dispose);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ingested = manager.ingestClassroomEatCall(
        <String, dynamic>{
          'called': true,
          'calledBy': '김지후',
          'lastCalledAt': nowMs,
          'mealMessage': '1학년 1반 급식실로 오세요!',
        },
        docId: '7081508_1_1',
      );
      expect(ingested, isTrue);
      final alert = manager.activeClassroomAlert;
      expect(alert, isNotNull);
      expect(alert!.type, 'meal_call');

      await manager.respondToClassroomAlert(alert, response: 'confirmed');

      expect(manager.activeClassroomAlert, isNull);
      expect(requests, hasLength(1));
      expect(requests.first.method, 'PATCH');
      expect(requests.first.path, '/eat_calls/7081508_1_1.json');
      expect(requests.first.body['called'], isFalse);
      expect(requests.first.body['response'], 'confirmed');
      expect(requests.first.body['acknowledged'], isTrue);
    });

    test('teacher message confirm PATCHes eat_calls acknowledged:true and PATCHes message_responses', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_confirm_msg_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final requests = <({String method, String path, Map<String, dynamic> body})>[];
      final mockClient = MockClient((request) async {
        requests.add((
          method: request.method,
          path: request.url.path,
          body: jsonDecode(request.body) as Map<String, dynamic>,
        ));
        return http.Response('{}', 200);
      });

      final manager = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(mockClient);
      await manager.initialize();
      await manager.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 1,
      );
      addTearDown(manager.dispose);

      final alert = BodockClassroomAlert(
        id: 'msg_101',
        type: 'message',
        title: '선생님 알림',
        body: '종례 후 청소하세요',
        from: '담임교사',
        docId: '7081508_1_1',
        sentAtMs: DateTime.now().millisecondsSinceEpoch,
        messageId: 'msg_101',
      );

      await manager.respondToClassroomAlert(alert, response: 'confirmed');

      expect(manager.activeClassroomAlert, isNull);
      expect(requests, hasLength(2));
      expect(requests[0].method, 'PATCH');
      expect(requests[0].path, '/eat_calls/7081508_1_1.json');
      expect(requests[0].body['acknowledged'], isTrue);
      expect(requests[1].method, 'PATCH');
      expect(requests[1].path, '/message_responses/msg_101.json');
      expect(requests[1].body['response'], 'confirmed');
      expect(requests[1].body['classLabel'], '1-1');
      expect(requests[1].body['respondedAt'], isA<int>());
      expect(requests[1].body['byClass/1-1'], isA<Map>());
    });
  });
}
