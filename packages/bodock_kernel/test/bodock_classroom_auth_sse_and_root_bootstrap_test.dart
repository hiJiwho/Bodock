import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Boardest hidden classroom auth, FCM registration, RTDB SSE & Root Bootstrap', () {
    test('hiddenEmail and hiddenPassword are deterministic and Firebase-compliant', () {
      const id = BodockClassroomIdentity(
        schoolId: '7081508',
        grade: 1,
        classNum: 2,
      );
      expect(id.hiddenEmail, '102@7081508.bodock.local');
      expect(id.hiddenPassword.length, greaterThanOrEqualTo(24));
      expect(
        id.hiddenPassword,
        const BodockClassroomIdentity(
          schoolId: '7081508',
          grade: 1,
          classNum: 2,
        ).hiddenPassword,
      );
      expect(id.fcmTokenRtdbPath, 'fcm_tokens/7081508/1-2');
      expect(
        BodockClassroomIdentity.supportsNativeFcm(
          isWeb: false,
          isWindows: true,
        ),
        isFalse,
      );
      expect(
        BodockClassroomIdentity.supportsNativeFcm(
          isWeb: true,
          isWindows: false,
        ),
        isTrue,
      );
    });

    test('signInOrSignUp falls back to signUp on EMAIL_NOT_FOUND and registers FCM token', () async {
      final requestedPaths = <String>[];
      Map<String, dynamic>? registeredBody;

      final mockClient = MockClient((request) async {
        requestedPaths.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('accounts:signInWithPassword')) {
          return http.Response(
            jsonEncode({
              'error': {'message': 'EMAIL_NOT_FOUND'},
            }),
            400,
          );
        }
        if (request.url.path.endsWith('accounts:signUp')) {
          return http.Response(
            jsonEncode({
              'localId': 'uid_class_101',
              'idToken': 'id_tok_abc',
              'refreshToken': 'ref_tok_xyz',
              'email': '101@7081508.bodock.local',
              'expiresIn': '3600',
            }),
            200,
          );
        }
        if (request.method == 'PUT' &&
            request.url.path.endsWith('/fcm_tokens/7081508/1-1.json')) {
          expect(request.url.queryParameters['auth'], 'id_tok_abc');
          registeredBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode(registeredBody), 200);
        }
        return http.Response('not found', 404);
      });

      final svc = BodockClassroomIdentityService(client: mockClient);
      const id = BodockClassroomIdentity(
        schoolId: '7081508',
        grade: 1,
        classNum: 1,
      );

      final session = await svc.signInOrSignUp(
        id,
        firebaseApiKey: 'AIzaTestKey',
      );
      expect(session, isNotNull);
      expect(session!.uid, 'uid_class_101');
      expect(session.idToken, 'id_tok_abc');

      final ok = await svc.registerFcmToken(
        id,
        rtdbBaseUrl: 'https://demo-rtdb.firebaseio.com',
        fcmToken: 'fcm_token_device_1',
        platform: 'android',
        idToken: session.idToken,
      );
      expect(ok, isTrue);
      expect(registeredBody?['token'], 'fcm_token_device_1');
      expect(registeredBody?['platform'], 'android');
      expect(registeredBody?['classKey'], '1-1');
      expect(requestedPaths, [
        'POST /v1/accounts:signInWithPassword',
        'POST /v1/accounts:signUp',
        'PUT /fcm_tokens/7081508/1-1.json',
      ]);
    });

    test('parseRtdbSseStream parses eat_calls SSE put event and feeds classroom alert queue', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_sse_test_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final classroom = BodockModuleManager()..attachEvcRuntime(evc);
      await classroom.initialize();
      await classroom.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 1,
      );
      addTearDown(classroom.dispose);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final sseLines = Stream<String>.fromIterable([
        'event: keep-alive',
        'data: null',
        '',
        'event: put',
        'data: ${jsonEncode({
          'path': '/',
          'data': {
            'called': true,
            'calledBy': '김지후',
            'lastCalledAt': nowMs,
            'mealMessage': '1학년 1반 급식실로 오세요!',
          },
        })}',
        '',
      ]);

      final events =
          await BodockClassroomIdentityService.parseRtdbSseStream(sseLines)
              .toList();
      expect(events, hasLength(1));
      expect(events.first.event, 'put');
      expect(events.first.data, isA<Map>());

      final ingested = classroom.ingestClassroomEatCall(
        Map<String, dynamic>.from(events.first.data as Map),
        docId: '7081508_1_1',
      );
      expect(ingested, isTrue);
      expect(classroom.activeClassroomAlert?.from, '김지후');
      expect(classroom.activeClassroomAlert?.body, '1학년 1반 급식실로 오세요!');
    });

    test('executeRootBootstrapPlan installs bootstrapModules/defaultWidgets dynamically and skips native oobe', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_root_test_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final manager = BodockModuleManager()..attachEvcRuntime(evc);
      await manager.initialize();
      addTearDown(manager.dispose);

      final plan = BodockRootBootstrapPlan.fromJson({
        'rootModuleId': 'root',
        'rootVersion': '0.9.7',
        'oobeModuleId': 'oobe',
        'bootstrapModules': ['oobe', 'custom-quiz', 'custom-timer'],
        'defaultWidgets': ['custom-timer', 'custom-board'],
      });
      expect(plan.requiresHostReinstall, isFalse);

      final installedCalls = <String>[];
      final res = await manager.executeRootBootstrapPlan(
        plan,
        installer: (id) async {
          installedCalls.add(id);
          return id != 'custom-board';
        },
      );

      expect(res['skipped'], contains('oobe'));
      expect(res['installed'], containsAll(['custom-quiz', 'custom-timer']));
      expect(res['failed'], ['custom-board']);
      expect(installedCalls, ['custom-quiz', 'custom-timer', 'custom-board']);
    });

    test('startClassroomAlertPolling opens live RTDB SSE stream and ingests eat_calls push immediately', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_live_sse_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sseController = StreamController<List<int>>();
      String? seenAcceptHeader;
      String? seenUrlPath;

      final streamingClient = MockClient.streaming((request, bodyStream) async {
        seenAcceptHeader = request.headers['Accept'];
        seenUrlPath = request.url.path;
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
        classNo: 1,
      );
      addTearDown(() async {
        classroom.stopClassroomAlertPolling();
        await sseController.close();
        classroom.dispose();
      });

      await classroom.startClassroomAlertSse();
      expect(seenAcceptHeader, 'text/event-stream');
      expect(seenUrlPath, endsWith('/eat_calls/7081508_1_1.json'));

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final frame = 'event: put\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'called': true,
              'calledBy': '김지후',
              'lastCalledAt': nowMs,
              'mealMessage': 'SSE 실시간 급식 호출!',
            },
          })}\n\n';
      sseController.add(utf8.encode(frame));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(classroom.activeClassroomAlert, isNotNull);
      expect(classroom.activeClassroomAlert!.type, 'meal_call');
      expect(classroom.activeClassroomAlert!.from, '김지후');
      expect(classroom.activeClassroomAlert!.body, 'SSE 실시간 급식 호출!');

      classroom.stopClassroomAlertPolling();
    });

    test('runDefaultRootBootstrapOnce runs default plan once per session and is idempotent', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_root_once_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final manager = BodockModuleManager()..attachEvcRuntime(evc);
      await manager.initialize();
      addTearDown(manager.dispose);

      expect(manager.rootBootstrapExecuted, isFalse);
      final calls = <String>[];
      final first = await manager.runDefaultRootBootstrapOnce(
        installer: (id) async {
          calls.add(id);
          return true;
        },
      );
      expect(manager.rootBootstrapExecuted, isTrue);
      expect(first['installed']!.length + first['skipped']!.length,
          greaterThan(0));

      final callCountAfterFirst = calls.length;
      final second = await manager.runDefaultRootBootstrapOnce(
        installer: (id) async {
          calls.add(id);
          return true;
        },
      );
      expect(calls.length, callCountAfterFirst);
      expect(second['installed'], isEmpty);
      expect(second['skipped'], isEmpty);
      expect(second['failed'], isEmpty);
    });

    test('startClassroomAlertSse attaches auth query param and drops stale in-flight generation after stop', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_sse_gen_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sendGate = Completer<void>();
      final staleController = StreamController<List<int>>.broadcast();
      String? seenAuthParam;

      final streamingClient = MockClient.streaming((request, bodyStream) async {
        seenAuthParam = request.url.queryParameters['auth'];
        await sendGate.future;
        return http.StreamedResponse(
          staleController.stream,
          200,
          headers: const {'content-type': 'text/event-stream'},
        );
      });

      final classroom = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(streamingClient)
        ..setClassroomAuthIdToken('tok_classroom_hidden_123');
      await classroom.initialize();
      await classroom.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 1,
      );
      addTearDown(() async {
        classroom.stopClassroomAlertPolling();
        await staleController.close();
        classroom.dispose();
      });

      final startFuture = classroom.startClassroomAlertSse();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // Stop before the in-flight HTTP stream resolves to simulate overlap/cancel.
      classroom.stopClassroomAlertSse();
      sendGate.complete();
      await startFuture;

      expect(seenAuthParam, 'tok_classroom_hidden_123');

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      staleController.add(utf8.encode(
        'event: put\n'
        'data: ${jsonEncode({
          'path': '/',
          'data': {
            'called': true,
            'calledBy': '김지후',
            'lastCalledAt': nowMs,
            'mealMessage': 'stale frame should be ignored',
          },
        })}\n\n',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(classroom.activeClassroomAlert, isNull);
    });

    test('registerClassroomFcmTokenIfAvailable no-ops without token and registers rule-compliant payload when token + apiKey exist', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir = await Directory.systemTemp.createTemp('bodock_fcm_hook_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      int requestCount = 0;
      Map<String, dynamic>? savedFcmBody;
      String? savedFcmPath;
      String? savedAuthParam;

      final mockClient = MockClient((request) async {
        requestCount++;
        if (request.url.path.endsWith('accounts:signInWithPassword')) {
          return http.Response(
            jsonEncode({
              'localId': 'uid_class_101',
              'idToken': 'tok_live_fcm',
              'refreshToken': 'ref_live_fcm',
              'email': '101@7081508.bodock.local',
              'expiresIn': '3600',
            }),
            200,
          );
        }
        if (request.method == 'PUT' &&
            request.url.path.endsWith('/fcm_tokens/7081508/1-1.json')) {
          savedFcmPath = request.url.path;
          savedAuthParam = request.url.queryParameters['auth'];
          savedFcmBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode(savedFcmBody), 200);
        }
        return http.Response('not found', 404);
      });

      final classroom = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(mockClient);
      await classroom.initialize();
      await classroom.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 1,
      );
      addTearDown(classroom.dispose);

      // 1) No token -> safe no-op with 0 network calls
      final skipped = await classroom.registerClassroomFcmTokenIfAvailable(
        fcmToken: null,
        platform: 'web',
        firebaseApiKey: 'AIzaTestKey',
      );
      expect(skipped, isFalse);
      expect(requestCount, 0);

      // 2) Token + API key -> signs in, caches auth token, writes rule-compliant payload
      final registered = await classroom.registerClassroomFcmTokenIfAvailable(
        fcmToken: 'fcm_web_token_999',
        platform: 'web',
        firebaseApiKey: 'AIzaTestKey',
      );
      expect(registered, isTrue);
      expect(classroom.classroomAuthIdToken, 'tok_live_fcm');
      expect(savedFcmPath, endsWith('/fcm_tokens/7081508/1-1.json'));
      expect(savedAuthParam, 'tok_live_fcm');
      expect(savedFcmBody?['token'], isA<String>());
      expect(savedFcmBody?['token'], 'fcm_web_token_999');
      expect(savedFcmBody?['platform'], 'web');
      expect(savedFcmBody?['updatedAt'], isA<int>());
      expect(savedFcmBody?['classKey'], '1-1');
    });
  });
}
