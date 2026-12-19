import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('MealCall dispatch key fix & classroom polling round-trip', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_mealcall_test_');
      abStore = BodockAbSlotStore(tmpDir);
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'MealCallDock UI sends classNum, schoolCode, and teacherName sender via sys-rtdb sendMealCall -> eat_calls/{school}_{grade}_{classNum}',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final teacherManager = BodockModuleManager()
          ..attachEvcRuntime(evcRuntime);
        await teacherManager.initialize();
        await teacherManager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 1,
          classNo: 1,
          teacherName: '김지후',
        );
        addTearDown(teacherManager.dispose);

        final capturedCalls = <Map<String, dynamic>>[];
        teacherManager.syscalls.registerService('sys-rtdb',
            (method, params) async {
          if (method == 'sendMealCall') {
            capturedCalls.add(Map<String, dynamic>.from(params));
            return {'ok': true};
          }
          return {'ok': true};
        });

        const mealModule = BodockModuleManifest(
          id: 'mealcall',
          name: 'MealCallDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: teacherManager,
                module: mealModule,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final callBtn = find.byKey(const Key('bodock_mealcall_send_button'));
        expect(callBtn, findsOneWidget);
        await tester.ensureVisible(callBtn);
        await tester.tap(callBtn);
        await tester.pumpAndSettle();

        expect(capturedCalls, hasLength(1));
        final sent = capturedCalls.first;
        expect(sent['grade'], 1);
        expect(sent['classNum'], 1);
        expect(sent['classNo'], 1);
        expect(sent['schoolCode'], '7081508');
        expect(sent['schoolId'], '7081508');
        expect(sent['sender'], '김지후');

        // Exercise the real BodockModuleManager sys-rtdb sendMealCall handler
        // with the exact params sent by the UI and verify RTDB cache write path + payload.
        final realManager = BodockModuleManager()
          ..attachEvcRuntime(evcRuntime);
        await realManager.initialize();
        await realManager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 1,
          classNo: 1,
          teacherName: '김지후',
        );
        addTearDown(realManager.dispose);

        await realManager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', sent);
        final cached = await realManager.syscalls.kvGet(
          'sys-rtdb',
          'rtdb_cache_eat_calls/7081508_1_1',
        );
        expect(cached, isA<Map>());
        final realPayload = Map<String, dynamic>.from(
          (cached as Map)['data'] as Map,
        );
        expect(realPayload['called'], isTrue);
        expect(realPayload['calledBy'], '김지후');
        expect(realPayload['grade'], 1);
        expect(realPayload['classNum'], 1);
        expect(realPayload['classNo'], 1);
        expect(realPayload['schoolCode'], '7081508');

        // Classroom polling parser ingests the exact payload written to eat_calls/7081508_1_1.
        final classroomManager = BodockModuleManager()
          ..attachEvcRuntime(evcRuntime);
        await classroomManager.initialize();
        await classroomManager.saveOobeProfile(
          role: 'class',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 1,
          classNo: 1,
        );
        addTearDown(classroomManager.dispose);

        final ingested = classroomManager.ingestClassroomEatCall(
          realPayload,
          docId: '7081508_1_1',
        );
        expect(ingested, isTrue);
        final active = classroomManager.activeClassroomAlert;
        expect(active, isNotNull);
        expect(active!.type, 'meal_call');
        expect(active.from, '김지후');
        expect(active.docId, '7081508_1_1');
        expect(active.urgent, isTrue);
      },
    );

    test(
      'sys-rtdb sendMealCall accepts legacy classNo/schoolId and targetClass formats',
      () async {
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 1,
          classNo: 1,
        );
        addTearDown(manager.dispose);

        // 1) Legacy classNo + schoolId without classNum/schoolCode/sender
        await manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'grade': 2,
          'classNo': 3,
          'schoolId': '7081508',
        });
        final legacyCached = await manager.syscalls.kvGet(
          'sys-rtdb',
          'rtdb_cache_eat_calls/7081508_2_3',
        );
        expect(legacyCached, isA<Map>());
        final legacyPayload = Map<String, dynamic>.from(
          (legacyCached as Map)['data'] as Map,
        );
        expect(legacyPayload['calledBy'], '교사');
        expect(legacyPayload['classNum'], 3);
        expect(legacyPayload['grade'], 2);

        // 2) targetClass format (used by web_widget_card / boteach)
        await manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': '7081508',
          'targetClass': '3-4',
          'message': '지금 급식실로 이동해 주세요!',
        });
        final targetCached = await manager.syscalls.kvGet(
          'sys-rtdb',
          'rtdb_cache_eat_calls/7081508_3_4',
        );
        expect(targetCached, isA<Map>());
        final targetPayload = Map<String, dynamic>.from(
          (targetCached as Map)['data'] as Map,
        );
        expect(targetPayload['grade'], 3);
        expect(targetPayload['classNum'], 4);
        expect(targetPayload['mealMessage'], '지금 급식실로 이동해 주세요!');
      },
    );
  });
}
