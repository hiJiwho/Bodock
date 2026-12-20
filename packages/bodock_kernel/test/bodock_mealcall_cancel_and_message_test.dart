import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
      'MealCallDock edits, previews, saves, persists, dispatches, restores default message, and supports cancel/recall',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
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
      rtdbCalls.add(
        {'method': method, 'params': Map<String, dynamic>.from(params)},
      );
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

    // Edit custom message, verify live preview on call screen, and save
    const customMsg = '1학년 2반 손 씻고 급식실로 내려오세요!';
    await tester.enterText(
      find.byKey(const Key('bodock_mealcall_message_input')),
      customMsg,
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('bodock_mealcall_active_message_preview')),
          )
          .data,
      contains(customMsg),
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

    // Re-mount view and verify custom message persisted from sys-school KV
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockModuleView(
            key: const ValueKey('remounted_mealcall_msg'),
            manager: manager,
            module: mealCallManifest,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('bodock_mealcall_active_message_preview')),
          )
          .data,
      contains(customMsg),
    );

    // Restore default message and verify preview & persisted KV reset
    await tester.tap(find.byKey(const Key('bodock_mealcall_reset_message_btn')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester
          .widget<Text>(
            find.byKey(const Key('bodock_mealcall_active_message_preview')),
          )
          .data,
      contains('급식실로 이동해 주세요!'),
    );
    final persisted = await tester.runAsync(
      () => manager.syscalls.kvGet('sys-school', 'meal_call_message'),
    );
    expect(persisted, '급식실로 이동해 주세요!');
  });

  testWidgets(
      'MealCallDock cancel handles offline/error RTDB safely without crashing or locking UI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    var failCancel = true;
    manager.syscalls.registerService('sys-rtdb', (method, params) async {
      if (method == 'cancelMealCall' && failCancel) {
        throw const SocketException('Network unreachable');
      }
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

    // Send 1학년 1반 call, then cancel while offline
    await tester.tap(find.byKey(const Key('bodock_mealcall_send_button')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('최근 호출: 1학년 1반'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('bodock_mealcall_cancel_latest_button')),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('호출 취소됨: 1학년 1반'), findsOneWidget);
    expect(find.textContaining('오프라인'), findsOneWidget);

    // Send another call and cancel from history item with offlineCached response
    failCancel = false;
    manager.syscalls.registerService('sys-rtdb', (method, params) async {
      if (method == 'cancelMealCall') {
        return <String, dynamic>{
          'ok': true,
          'offlineCached': true,
          'error': 'offline',
        };
      }
      return <String, dynamic>{'ok': true, 'status': 200};
    });

    await tester.tap(find.byKey(const Key('bodock_mealcall_grade_3')));
    await tester.tap(find.byKey(const Key('bodock_mealcall_class_2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('bodock_mealcall_send_button')));
    await tester.pump(const Duration(milliseconds: 100));

    final histCancelBtn = find.byKey(const Key('bodock_mealcall_cancel_item_0'));
    expect(histCancelBtn, findsOneWidget);
    await tester.ensureVisible(histCancelBtn);
    await tester.tap(histCancelBtn);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('호출 취소됨: 3학년 2반'), findsOneWidget);
    expect(find.textContaining('오프라인'), findsOneWidget);
  });

  group('Classroom real-time meal call cancellation propagation', () {
    late Directory tmpDir;
    late BodockEvcRuntime evc;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_meal_cancel_');
      evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evc.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test(
        'sendMealCall -> cancelMealCall retracts active banner & history while preserving non-meal alerts and allowing re-call',
        () async {
      final teacher = BodockModuleManager()..attachEvcRuntime(evc);
      await teacher.initialize();
      await teacher.saveOobeProfile(
        role: 'teacher',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 2,
        classNo: 3,
        teacherName: '김지후',
      );
      addTearDown(teacher.dispose);

      final classroom = BodockModuleManager()..attachEvcRuntime(evc);
      await classroom.initialize();
      await classroom.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 2,
        classNo: 3,
      );
      addTearDown(classroom.dispose);

      final nowMs = DateTime.now().millisecondsSinceEpoch;

      // Seed an unrelated teacher message in classroom alert history
      classroom.ingestClassroomLatestMessage(
        <String, dynamic>{
          'messageId': 'msg_keep_1',
          'body': '체육복 챙겨 오세요',
          'sender': '담임',
          'sentAt': nowMs - 1000,
        },
        nowMs: nowMs,
        docId: '7081508_2_3',
      );
      expect(classroom.classroomAlertHistory, hasLength(1));

      // Teacher dispatches custom meal call
      await teacher.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'schoolCode': '7081508',
        'grade': 2,
        'classNum': 3,
        'mealMessage': '2학년 3반 1급식실로 천천히 내려오세요!',
        'sender': '김지후',
      });
      final sentCache = await teacher.syscalls.kvGet(
        'sys-rtdb',
        'rtdb_cache_eat_calls/7081508_2_3',
      ) as Map;
      final sentPayload = Map<String, dynamic>.from(sentCache['data'] as Map);
      expect(sentPayload['called'], isTrue);
      expect(sentPayload['cancelled'], isFalse);

      // Classroom receives meal call
      final ingested = classroom.ingestClassroomEatCall(
        sentPayload,
        docId: '7081508_2_3',
      );
      expect(ingested, isTrue);
      expect(classroom.activeClassroomAlert?.type, 'meal_call');
      expect(
        classroom.activeClassroomAlert?.body,
        '2학년 3반 1급식실로 천천히 내려오세요!',
      );
      expect(classroom.classroomAlertHistory, hasLength(2));

      // Out-of-order older cancel must NOT retract the newer call
      final staleRetracted = classroom.retractClassroomMealCall(
        docId: '7081508_2_3',
        cancelledAtMs: (sentPayload['lastCalledAt'] as int) - 5000,
      );
      expect(staleRetracted, isFalse);
      expect(classroom.activeClassroomAlert, isNotNull);

      // Teacher cancels/recalls the call
      await teacher.syscalls.ipcCall('sys-rtdb', 'cancelMealCall', {
        'schoolCode': '7081508',
        'grade': 2,
        'classNum': 3,
        'sender': '김지후',
      });
      final cancelCache = await teacher.syscalls.kvGet(
        'sys-rtdb',
        'rtdb_cache_eat_calls/7081508_2_3',
      ) as Map;
      final cancelPayload =
          Map<String, dynamic>.from(cancelCache['data'] as Map);
      expect(cancelPayload['called'], isFalse);
      expect(cancelPayload['cancelled'], isTrue);
      expect(cancelPayload['schoolCode'], '7081508');
      expect(cancelPayload['grade'], 2);
      expect(cancelPayload['classNum'], 3);

      // Classroom ingests cancellation -> active banner & meal history removed,
      // unrelated message remains in history.
      final cancelIngested = classroom.ingestClassroomEatCall(
        cancelPayload,
        docId: '7081508_2_3',
      );
      expect(cancelIngested, isFalse);
      expect(classroom.activeClassroomAlert, isNull);
      expect(classroom.classroomAlertHistory, hasLength(1));
      expect(classroom.classroomAlertHistory.single.type, 'message');

      // Re-calling later with a newer timestamp works cleanly
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await teacher.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'schoolCode': '7081508',
        'grade': 2,
        'classNum': 3,
        'mealMessage': '다시 호출합니다! 지금 이동해 주세요.',
        'sender': '김지후',
      });
      final recallCache = await teacher.syscalls.kvGet(
        'sys-rtdb',
        'rtdb_cache_eat_calls/7081508_2_3',
      ) as Map;
      final recallPayload =
          Map<String, dynamic>.from(recallCache['data'] as Map);
      expect(recallPayload['cancelled'], isFalse);
      expect(
        classroom.ingestClassroomEatCall(recallPayload, docId: '7081508_2_3'),
        isTrue,
      );
      expect(
        classroom.activeClassroomAlert?.body,
        '다시 호출합니다! 지금 이동해 주세요.',
      );
    });

    test(
        'RTDB SSE stream retracts active classroom meal banner and history on cancel patch & /called:false',
        () async {
      final sseController = StreamController<List<int>>();
      final streamingClient = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          sseController.stream,
          200,
          headers: const {'content-type': 'text/event-stream'},
        );
      });

      final classroom = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(streamingClient);
      await classroom.initialize();
      await classroom.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 2,
      );
      addTearDown(() async {
        classroom.stopClassroomAlertPolling();
        await sseController.close();
        classroom.dispose();
      });

      await classroom.startClassroomAlertSse();
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      // 1) Initial SSE meal call push
      final callFrame = 'event: put\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'schoolCode': '7081508',
              'grade': 1,
              'classNum': 2,
              'called': true,
              'cancelled': false,
              'calledBy': '김지후',
              'mealMessage': '1학년 2반 손 씻고 급식실로!',
              'lastCalledAt': nowMs,
            },
          })}\n\n';
      sseController.add(utf8.encode(callFrame));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(classroom.activeClassroomAlert, isNotNull);
      expect(classroom.activeClassroomAlert!.body, '1학년 2반 손 씻고 급식실로!');
      expect(classroom.classroomAlertHistory, hasLength(1));

      // 2) SSE cancel patch push
      final cancelFrame = 'event: patch\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'called': false,
              'cancelled': true,
              'cancelledAt': nowMs + 1000,
              'mealMessage': '',
            },
          })}\n\n';
      sseController.add(utf8.encode(cancelFrame));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(classroom.activeClassroomAlert, isNull);
      expect(classroom.classroomAlertHistory, isEmpty);

      // 3) Second call followed by leaf-path `put /called false`
      final callFrame2 = 'event: put\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'schoolCode': '7081508',
              'grade': 1,
              'classNum': 2,
              'called': true,
              'cancelled': false,
              'calledBy': '김지후',
              'mealMessage': '두 번째 호출',
              'lastCalledAt': nowMs + 2000,
            },
          })}\n\n';
      sseController.add(utf8.encode(callFrame2));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(classroom.activeClassroomAlert?.body, '두 번째 호출');

      final leafCancelFrame = 'event: put\n'
          'data: ${jsonEncode({'path': '/called', 'data': false})}\n\n';
      sseController.add(utf8.encode(leafCancelFrame));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(classroom.activeClassroomAlert, isNull);
      expect(classroom.classroomAlertHistory, isEmpty);
    });

    test('BodockPermissionGuard allows cancelMealCall for first-party and blocks third-party', () {
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.first, 'cancelMealCall'),
        isTrue,
      );
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.third, 'cancelMealCall'),
        isFalse,
      );
    });
  });
}
