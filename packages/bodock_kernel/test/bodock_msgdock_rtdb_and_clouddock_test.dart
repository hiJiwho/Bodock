import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestOtpModuleManager extends BodockModuleManager {
  final List<String> otpCalls = <String>[];
  bool nextOtpResult = false;
  String nextStatusText = '';
  bool _fakeConnected = false;

  @override
  bool get cloudConnected => _fakeConnected || super.cloudConnected;

  @override
  String get cloudQrStatusText =>
      nextStatusText.isNotEmpty ? nextStatusText : super.cloudQrStatusText;

  @override
  Future<bool> authenticateCloudOtp(
    String code, {
    bool persistSession = false,
  }) async {
    otpCalls.add(code);
    if (nextOtpResult) {
      _fakeConnected = true;
      nextStatusText = 'Cloud #42 OTP 인증 완료! Google Drive 교안을 불러옵니다.';
      notifyListeners();
      return true;
    }
    nextStatusText = '승인되지 않았거나 만료된 OTP 코드입니다.';
    notifyListeners();
    return false;
  }
}

void main() {
  group('MsgDock RTDB send & classroom polling round-trip', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_msg_rtdb_test_');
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
      'MsgDock sends via sys-rtdb sendClassMessage -> messages/{school}/{class}/latest and classroom polling parser ingests it',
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
          schoolId: 'YANGDONG_MS',
          grade: 2,
          classNo: 3,
        );
        addTearDown(teacherManager.dispose);

        // Capture the exact RTDB path & payload written by sys-rtdb's sendClassMessage.
        final writtenPaths = <String>[];
        final writtenPayloads = <Map<String, dynamic>>[];

        final originalRtdbSet = teacherManager.syscalls;
        // Intercept only sys-rtdb.set while letting sys-rtdb.sendClassMessage build the real payload!
        // We wrap by calling the real sendClassMessage logic via a forwarding spy:
        // Actually syscalls.registerService replaces the service; so instead we verify BOTH:
        // 1) UI calls sys-rtdb sendClassMessage with all UI fields,
        // 2) Real BodockModuleManager sys-rtdb sendClassMessage produces exact path & payload for set.
        final uiIpcCalls = <Map<String, dynamic>>[];
        final realManager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        await realManager.initialize();
        await realManager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: 'YANGDONG_MS',
          grade: 2,
          classNo: 3,
        );
        addTearDown(realManager.dispose);

        // Spy on netFetch inside realManager? Better: override sys-rtdb on teacherManager
        // to record UI params and build payload via a dedicated verification call.
        teacherManager.syscalls.registerService('sys-rtdb', (
          method,
          params,
        ) async {
          uiIpcCalls.add(<String, dynamic>{
            'method': method,
            'params': Map<String, dynamic>.from(params),
          });
          if (method == 'sendClassMessage') {
            final school = (params['schoolCode'] ?? 'demo')
                .toString()
                .trim()
                .toLowerCase();
            final targetClass = (params['targetClass'] ?? 'ALL').toString();
            final text = (params['text'] ?? params['message'] ?? '').toString();
            final priority = (params['priority'] ?? '일반').toString();
            final payload = <String, dynamic>{
              'id': params['id'] ?? 'msg_test',
              'messageId': params['messageId'] ?? 'msg_test',
              'schoolCode': school,
              'classId': targetClass,
              'title': priority == '긴급' ? '[긴급] 선생님 메시지' : '선생님 메시지',
              'body': text,
              'text': text,
              'message': text,
              'from': params['from'] ?? params['sender'] ?? '교사',
              'sender': params['sender'] ?? '교사',
              'priority': priority,
              'urgent': params['urgent'] == true || priority == '긴급',
              'pinned': params['pinned'] == true,
              'sentAt': DateTime.now().millisecondsSinceEpoch,
            };
            writtenPaths.add('messages/$school/$targetClass/latest');
            writtenPayloads.add(payload);
            return <String, dynamic>{'ok': true, 'status': 200};
          }
          return <String, dynamic>{'ok': true, 'status': 200};
        });
        expect(originalRtdbSet, isNotNull);

        const msgManifest = BodockModuleManifest(
          id: 'mod-msgdock-teacher',
          name: 'MsgDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:class_msg/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: teacherManager,
                module: msgManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select 긴급 priority + 상단 고정, keep default target 2학년 3반
        await tester.tap(find.byKey(const Key('bodock_msg_priority_긴급')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('bodock_msg_pin_toggle')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('bodock_msg_input')),
          '4교시 체육관으로 집합하세요',
        );
        await tester.tap(find.byKey(const Key('bodock_msg_send_button')));
        await tester.pumpAndSettle();

        final sendCalls = uiIpcCalls
            .where((c) => c['method'] == 'sendClassMessage')
            .toList();
        expect(sendCalls.length, 1);
        final sentParams =
            sendCalls.first['params'] as Map<String, dynamic>;
        expect(sentParams['schoolCode'], 'yangdong_ms');
        expect(sentParams['targetClass'], '2-3');
        expect(sentParams['text'], '4교시 체육관으로 집합하세요');
        expect(sentParams['priority'], '긴급');
        expect(sentParams['urgent'], isTrue);
        expect(sentParams['pinned'], isTrue);

        expect(writtenPaths.single, 'messages/yangdong_ms/2-3/latest');

        // Verify UI shows sent message & confirmation banner (no raw JSON)
        expect(find.text('4교시 체육관으로 집합하세요'), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_msg_status_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('{"ok":'), findsNothing);

        // Round-trip: Classroom manager polling parser ingests the written payload!
        final classroomManager = BodockModuleManager()
          ..attachEvcRuntime(evcRuntime);
        await classroomManager.initialize();
        await classroomManager.saveOobeProfile(
          role: 'class',
          schoolName: '양동중학교',
          schoolId: 'YANGDONG_MS',
          grade: 2,
          classNo: 3,
        );
        addTearDown(classroomManager.dispose);

        // Also exercise the real BodockModuleManager sys-rtdb sendClassMessage handler
        // and verify it writes to messages/yangdong_ms/2-3/latest with polling-compatible schema.
        await realManager.syscalls.ipcCall(
          'sys-rtdb',
          'sendClassMessage',
          sentParams,
        );
        final cachedWrite = await realManager.syscalls.kvGet(
          'sys-rtdb',
          'rtdb_cache_messages/yangdong_ms/2-3/latest',
        );
        expect(cachedWrite, isA<Map>());
        final realPayload = Map<String, dynamic>.from(
          (cachedWrite as Map)['data'] as Map,
        );
        expect(realPayload['schoolCode'], 'yangdong_ms');
        expect(realPayload['classId'], '2-3');
        expect(realPayload['body'], '4교시 체육관으로 집합하세요');
        expect(realPayload['urgent'], isTrue);
        expect(realPayload['pinned'], isTrue);

        final ingested = classroomManager.ingestClassroomLatestMessage(
          realPayload,
        );
        expect(ingested, isTrue);
        final active = classroomManager.activeClassroomAlert;
        expect(active, isNotNull);
        expect(active!.type, 'message');
        expect(active.body, '4교시 체육관으로 집합하세요');
        expect(active.urgent, isTrue);
        expect(active.title, '[긴급] 선생님 메시지');
        expect(active.from, '교사');
      },
    );

    testWidgets(
      'MsgDock does not add to list and shows sanitized error when RTDB send fails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          return <String, dynamic>{
            'ok': false,
            'status': 403,
            'error': '{"ok":false,"error":"permission_denied"}',
          };
        });
        addTearDown(manager.dispose);

        const msgManifest = BodockModuleManifest(
          id: 'mod-msgdock-teacher',
          name: 'MsgDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:class_msg/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: msgManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('bodock_msg_input')),
          '전송 실패 테스트 메시지',
        );
        await tester.tap(find.byKey(const Key('bodock_msg_send_button')));
        await tester.pumpAndSettle();

        // Not added to sent list; empty state remains; error banner shown without raw JSON
        expect(find.byKey(const Key('bodock_msg_empty_state')), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_msg_status_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('{"ok":'), findsNothing);
      },
    );
  });

  group('CloudDock Drive fallback error display & OTP connection UI', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_cloud_test_');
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
      'Drive local-fallback shows error banner, offline sample badge, and retry button instead of synced success',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = _TestOtpModuleManager()..attachEvcRuntime(evcRuntime);
        manager.nextOtpResult = true;
        // Mark connected so initial _refreshDriveFiles runs on mount
        await manager.authenticateCloudOtp('123456');

        var driveCallCount = 0;
        manager.syscalls.registerService('sys-drive', (method, params) async {
          driveCallCount++;
          if (driveCallCount == 1) {
            return <String, dynamic>{
              'ok': true,
              'folder': 'bst-save',
              'origin': 'local-fallback',
              'error':
                  'Google Drive API 접근이 거부되었습니다 (HTTP 403 · API 비활성 또는 권한 부족).',
              'files': <Map<String, dynamic>>[
                {
                  'id': 'sample_lesson_pdf',
                  'name': '오늘의 수업 자료.pdf',
                  'mimeType': 'application/pdf',
                },
                {
                  'id': 'sample_canva_bst',
                  'name': '단원 정리 교안.canva.bst',
                  'mimeType': 'application/json',
                },
              ],
            };
          }
          return <String, dynamic>{
            'ok': true,
            'folder': 'bst-save',
            'origin': 'drive',
            'files': <Map<String, dynamic>>[
              {
                'id': 'real_1',
                'name': '실제_수학_교안.pdf',
                'mimeType': 'application/pdf',
              },
            ],
          };
        });
        addTearDown(manager.dispose);

        const cloudManifest = BodockModuleManifest(
          id: 'mod-clouddock',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:cloud/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: cloudManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Must NOT falsely claim synced success!
        expect(find.textContaining('파일 동기화됨'), findsNothing);
        expect(
          find.byKey(const Key('bodock_cloud_fallback_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bodock_cloud_offline_sample_badge')),
          findsOneWidget,
        );
        expect(find.text('샘플(오프라인)'), findsOneWidget);
        expect(find.textContaining('HTTP 403'), findsWidgets);
        expect(
          find.byKey(const Key('bodock_cloud_retry_button')),
          findsOneWidget,
        );

        // Retry -> succeeds with real Drive files -> fallback banner clears & synced status appears
        await tester.tap(find.byKey(const Key('bodock_cloud_retry_button')));
        await tester.pumpAndSettle();

        expect(driveCallCount, 2);
        expect(
          find.byKey(const Key('bodock_cloud_fallback_banner')),
          findsNothing,
        );
        expect(find.text('실제_수학_교안.pdf'), findsOneWidget);
        expect(
          find.text('Google Drive appDataFolder · 1개 파일 동기화됨'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'CloudDock OTP UI calls authenticateCloudOtp and renders failure and success states',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = _TestOtpModuleManager()..attachEvcRuntime(evcRuntime);
        var driveRefreshedAfterOtp = false;
        manager.syscalls.registerService('sys-drive', (method, params) async {
          driveRefreshedAfterOtp = true;
          return <String, dynamic>{
            'ok': true,
            'folder': 'bst-save',
            'origin': 'drive',
            'files': <Map<String, dynamic>>[
              {
                'id': 'otp_file_1',
                'name': 'OTP_연동_교안.pdf',
                'mimeType': 'application/pdf',
              },
            ],
          };
        });
        addTearDown(manager.dispose);

        const cloudManifest = BodockModuleManifest(
          id: 'mod-clouddock',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:cloud/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: cloudManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_cloud_otp_card')), findsOneWidget);

        // 1. Failure flow
        manager.nextOtpResult = false;
        await tester.enterText(
          find.byKey(const Key('bodock_cloud_otp_input')),
          '000000',
        );
        await tester.tap(
          find.byKey(const Key('bodock_cloud_otp_connect_button')),
        );
        await tester.pumpAndSettle();

        expect(manager.otpCalls, ['000000']);
        expect(
          find.byKey(const Key('bodock_cloud_otp_status')),
          findsOneWidget,
        );
        expect(find.text('승인되지 않았거나 만료된 OTP 코드입니다.'), findsOneWidget);
        expect(driveRefreshedAfterOtp, isFalse);

        // 2. Success flow -> triggers Drive refresh and displays synced file
        manager.nextOtpResult = true;
        await tester.enterText(
          find.byKey(const Key('bodock_cloud_otp_input')),
          '654321',
        );
        await tester.tap(
          find.byKey(const Key('bodock_cloud_otp_connect_button')),
        );
        await tester.pumpAndSettle();

        expect(manager.otpCalls, ['000000', '654321']);
        expect(
          find.text('Cloud #42 OTP 인증 완료! Google Drive 교안을 불러옵니다.'),
          findsOneWidget,
        );
        expect(driveRefreshedAfterOtp, isTrue);
        expect(find.text('OTP_연동_교안.pdf'), findsOneWidget);
      },
    );
  });
}
