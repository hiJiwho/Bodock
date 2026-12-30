import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DriveExpiredSessionManager extends BodockModuleManager {
  @override
  bool get cloudConnected => true;

  @override
  String? get cloudTeacherEmail => 'teacher@school.kr';

  @override
  Future<void> disconnectCloudSession() async {}

  @override
  Future<BodockTeacherAuthResult> startTeacherGoogleLogin({
    Duration timeout = const Duration(minutes: 3),
    String? loginPortalBaseUrl,
  }) async {
    return const BodockTeacherAuthResult(success: true);
  }
}

class _InstantOobeManager extends BodockModuleManager {
  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {}

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return const BodockRegistry(
      schemaVersion: 1,
      cdnBaseUrl: 'https://bdo.web.app',
      portalUrl: 'https://bodock.web.app',
      presets: <String, BodockPreset>{},
      modules: <BodockModuleManifest>[],
    );
  }
}

void main() {
  group('0.9.7 bugfix bundle', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_097_bundle_test_');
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
      '1) CloudDock merges saved TBP links even when Drive session expires and after retry',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final savedLinksJson = jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'tbp_saved_1',
            'title': '중학 수학 1 교과서',
            'url': 'https://textbook.example.kr/math1',
            'createdAtMs': 1700000000000,
          },
        ]);
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_saved_tbp_links_v1': savedLinksJson,
        });

        final manager = _DriveExpiredSessionManager()
          ..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        addTearDown(manager.dispose);

        var listCalls = 0;
        manager.syscalls.registerService('sys-drive', (method, params) async {
          if (method == 'listFiles') {
            listCalls++;
            return <String, dynamic>{
              'ok': false,
              'origin': 'auth-expired',
              'files': const <Map<String, dynamic>>[],
              'error': 'Google Drive 인증이 만료되었습니다. 다시 로그인해 주세요.',
            };
          }
          return <String, dynamic>{'ok': true};
        });

        const cloudModule = BodockModuleManifest(
          id: 'mod-clouddock',
          name: 'CloudDock',
          version: '0.9.7',
          description: 'CloudDock',
          layer: BodockLayer.firstmod,
          entry: 'package:clouddock/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: cloudModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(listCalls, greaterThanOrEqualTo(1));
        expect(
          find.byKey(const Key('bodock_cloud_file_row_tbp_saved_1')),
          findsOneWidget,
        );
        expect(find.textContaining('중학 수학 1 교과서'), findsOneWidget);

        // Retry button should also preserve saved TBP links
        final retryBtn = find.text('다시 시도');
        expect(retryBtn, findsOneWidget);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        expect(listCalls, greaterThanOrEqualTo(2));
        expect(
          find.byKey(const Key('bodock_cloud_file_row_tbp_saved_1')),
          findsOneWidget,
        );
        expect(find.textContaining('중학 수학 1 교과서'), findsOneWidget);
      },
    );

    testWidgets(
      '2) OOBE role selection says Bodock and school registration uses 753210.xyz with Korean placeholder',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = _InstantOobeManager()..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'class',
              title: 'Bodock',
              onReady: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Bodock 환경'), findsOneWidget);
        expect(find.textContaining('Boardest 환경'), findsNothing);

        // Advance to school registration
        await tester.tap(find.textContaining('모드로 계속'));
        await tester.pumpAndSettle();

        expect(find.textContaining('bodock-class-753210.web.app'), findsNothing);
        expect(
          find.textContaining(
            '학교를 선택하면 연동 주소가 생성됩니다 (https://fast.bodock.753210.xyz)',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '3) MsgDock fixes Korean particle, persists local messages across reopen, and reflects pin/delete to RTDB',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolName: '테스트중학교',
          schoolId: 'TEST_MS',
          grade: 1,
          classNo: 1,
        );
        addTearDown(manager.dispose);

        final rtdbCalls = <Map<String, dynamic>>[];
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          rtdbCalls.add(<String, dynamic>{
            'method': method,
            'params': Map<String, dynamic>.from(params),
          });
          return <String, dynamic>{'ok': true};
        });

        const msgModule = BodockModuleManifest(
          id: 'mod-msgdock',
          name: 'MsgDock',
          version: '0.9.7',
          description: 'MsgDock',
          layer: BodockLayer.firstmod,
          entry: 'package:class_msg/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: msgModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Send a message to 1학년 1반
        await tester.enterText(
          find.byKey(const Key('bodock_msg_input')),
          '5교시 과학실로 이동하세요',
        );
        await tester.tap(find.byKey(const Key('bodock_msg_send_button')));
        await tester.pumpAndSettle();

        // Particle must be "1학년 1반으로", not "1학년 1반로"
        expect(
          find.textContaining('1학년 1반으로 쪽지를 실시간 전송했습니다.'),
          findsOneWidget,
        );
        expect(find.textContaining('1학년 1반로'), findsNothing);
        expect(find.text('5교시 과학실로 이동하세요'), findsOneWidget);

        // Close and reopen MsgDock -> local message must be restored from KV
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox())),
        );
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: msgModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('5교시 과학실로 이동하세요'), findsOneWidget);

        // Pin message -> calls sys-rtdb updateClassMessagePin
        await tester.tap(find.byTooltip('상단 고정'));
        await tester.pumpAndSettle();
        expect(
          rtdbCalls.any(
            (c) =>
                c['method'] == 'updateClassMessagePin' &&
                (c['params'] as Map)['pinned'] == true &&
                (c['params'] as Map)['targetClass'] == '1-1',
          ),
          isTrue,
        );

        // Delete message -> shows confirmation dialog, then calls sys-rtdb deleteClassMessage
        await tester.tap(find.byTooltip('삭제'));
        await tester.pumpAndSettle();
        expect(find.text('이 쪽지를 삭제할까요?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('bodock_msg_delete_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('5교시 과학실로 이동하세요'), findsNothing);
        expect(
          rtdbCalls.any(
            (c) =>
                c['method'] == 'deleteClassMessage' &&
                (c['params'] as Map)['targetClass'] == '1-1',
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      '4) TeacherHub supports editing and deleting class announcements',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        addTearDown(manager.dispose);

        const teacherModule = BodockModuleManifest(
          id: 'mod-teacher-hub',
          name: 'TeacherHub',
          version: '0.9.7',
          description: 'TeacherHub',
          layer: BodockLayer.firstmod,
          entry: 'package:teacher_hub/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: teacherModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final noticeInput = find.byKey(const Key('bodock_teacher_notice_input'));
        await tester.ensureVisible(noticeInput);
        await tester.enterText(noticeInput, '5교시 강당 이동');
        await tester.tap(find.byKey(const Key('bodock_teacher_notice_submit')));
        await tester.pumpAndSettle();

        expect(find.text('5교시 강당 이동'), findsOneWidget);

        // Edit announcement
        final editBtn = find.byKey(const Key('bodock_teacher_notice_edit_0'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('bodock_teacher_notice_edit_input')),
          '6교시 체육관 이동',
        );
        await tester.tap(find.byKey(const Key('bodock_teacher_notice_edit_save')));
        await tester.pumpAndSettle();

        expect(find.text('6교시 체육관 이동'), findsOneWidget);
        expect(find.text('5교시 강당 이동'), findsNothing);

        // Delete announcement
        final deleteBtn = find.byKey(const Key('bodock_teacher_notice_delete_0'));
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(find.text('6교시 체육관 이동'), findsNothing);
        expect(find.text('등록된 학급 공지가 없습니다.'), findsOneWidget);
      },
    );

    testWidgets(
      '5) TaskDock omits arbitrary D-7 when no date is entered and supports editing tasks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        addTearDown(manager.dispose);

        const taskModule = BodockModuleManifest(
          id: 'mod-taskdock',
          name: 'TaskDock',
          version: '0.9.7',
          description: 'TaskDock',
          layer: BodockLayer.firstmod,
          entry: 'package:taskdock/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: taskModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Add task without date -> should NOT show D-7
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_title_input')),
          '실험 보고서 정리',
        );
        await tester.tap(find.text('추가'));
        await tester.pumpAndSettle();

        expect(find.text('실험 보고서 정리'), findsOneWidget);
        expect(find.text('D-7'), findsNothing);

        // Edit the task via edit button
        await tester.tap(find.byTooltip('수정'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('bodock_assessment_edit_subject')),
          '과학',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_edit_title')),
          '실험 보고서 최종 제출',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_edit_dday')),
          'D-2',
        );
        await tester.tap(find.byKey(const Key('bodock_assessment_edit_save')));
        await tester.pumpAndSettle();

        expect(find.text('과학'), findsWidgets);
        expect(find.text('실험 보고서 최종 제출'), findsOneWidget);
        expect(find.text('D-2'), findsOneWidget);
        expect(find.text('D-7'), findsNothing);
      },
    );
  });
}
