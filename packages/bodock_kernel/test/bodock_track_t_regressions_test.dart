import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Track T-1: Shared BodockMessageAck parser & Kernel MsgDock Ack UI', () {
    test('BodockMessageAck sanitizes RTDB keys and parses byClass + legacy flat payloads', () {
      expect(
        BodockMessageAck.sanitizeResponseKey('msg.1#2\$3[4]/5'),
        'msg_1_2_3_4__5',
      );
      expect(
        BodockMessageAck.responsePathForMessageId('msg-100'),
        'message_responses/msg-100.json',
      );
      expect(
        BodockMessageAck.responseNodePathForMessageId('msg-100'),
        'message_responses/msg-100',
      );

      final parsed = BodockMessageAck.parseFromRtdb(
        <String, dynamic>{
          'respondedAt': 2000,
          'classLabel': '9-9',
          'schoolCode': 'other_school',
          'byClass': <String, dynamic>{
            '1_1': <String, dynamic>{
              'classLabel': '1_1',
              'respondedAt': 1000,
              'schoolCode': '7010057',
              'response': 'confirmed',
            },
            '1-1': <String, dynamic>{
              'classLabel': '1학년 1반',
              'respondedAt': 1500,
              'schoolCode': '7010057',
              'response': 'confirmed',
              'responseText': '확인 완료',
            },
            '2-3': <String, dynamic>{
              'classLabel': '2-3',
              'respondedAt': 2000,
              'schoolCode': '7010057',
              'response': 'confirmed',
            },
            '9-9': <String, dynamic>{
              'classLabel': '9-9',
              'respondedAt': 2500,
              'schoolCode': 'other_school',
              'response': 'confirmed',
            },
          },
        },
        expectedSchoolCode: '7010057',
      );

      expect(parsed.length, 2);
      expect(parsed[0].classKey, '2-3');
      expect(parsed[0].displayLabel, '2학년 3반');
      expect(parsed[1].classKey, '1-1');
      expect(parsed[1].respondedAtMs, 1500);
      expect(parsed[1].responseText, '확인 완료');

      final legacy = BodockMessageAck.parseFromRtdb(
        <String, dynamic>{
          'acknowledgedAt': 1766280000000,
          'classKey': '3-2',
          'schoolCode': '7010057',
        },
        expectedSchoolCode: '7010057',
      );
      expect(legacy.length, 1);
      expect(legacy.first.displayLabel, '3학년 2반');

      final noLeak = BodockMessageAck.parseFromRtdb(
        <String, dynamic>{
          'respondedAt': 3000,
          'classLabel': '1-1',
          'byClass': <String, dynamic>{
            '9-9': <String, dynamic>{
              'classLabel': '9-9',
              'respondedAt': 3000,
              'schoolCode': 'other_school',
            },
          },
        },
        expectedSchoolCode: '7010057',
      );
      expect(noLeak, isEmpty);
    });

    testWidgets(
      'Kernel MsgDock keeps confirmed messages in list, renders Ack badges/chips, and refreshes on tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ackTs1 = DateTime(2026, 12, 21, 10, 15).millisecondsSinceEpoch;
        final ackTs2 = DateTime(2026, 12, 21, 10, 20).millisecondsSinceEpoch;
        final legacyTs = DateTime(2026, 12, 21, 10, 25).millisecondsSinceEpoch;

        SharedPreferences.setMockInitialValues(<String, Object>{});

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'school_708',
          schoolName: '테스트초등학교',
          teacherEmail: 'teacher@school.kr',
          teacherName: '김교사',
        ));
        await tester.runAsync(
          () => manager.syscalls.kvSet(
            'mod-class-msg',
            'local_messages_school_708',
            <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'msg-multi-1',
                'text': '점심시간 질서 안내',
                'sender': '김교사',
                'targetClass': 'ALL',
                'priority': '중요',
                'pinned': false,
                'time': '10:10',
              },
              <String, dynamic>{
                'id': 'msg-pending-2',
                'text': '4교시 과학실 이동',
                'sender': '김교사',
                'targetClass': '2-3',
                'priority': '일반',
                'pinned': false,
                'time': '10:12',
              },
              <String, dynamic>{
                'id': 'msg-legacy-3',
                'text': '종례 시간 변경',
                'sender': '김교사',
                'targetClass': '3-1',
                'priority': '일반',
                'pinned': false,
                'time': '10:14',
              },
            ],
          ),
        );

        var pendingNowConfirmed = false;
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (method == 'get') {
            final path = (params['path'] ?? '').toString();
            if (path == 'message_responses/msg-multi-1') {
              return <String, dynamic>{
                'ok': true,
                'data': <String, dynamic>{
                  'respondedAt': ackTs2,
                  'byClass': <String, dynamic>{
                    '2-3': <String, dynamic>{
                      'classLabel': '2-3',
                      'respondedAt': ackTs1,
                      'schoolCode': 'school_708',
                      'response': 'confirmed',
                    },
                    '2-4': <String, dynamic>{
                      'classLabel': '2-4',
                      'respondedAt': ackTs2,
                      'schoolCode': 'school_708',
                      'response': 'confirmed',
                      'responseText': '확인했습니다',
                    },
                    '9-9': <String, dynamic>{
                      'classLabel': '9-9',
                      'respondedAt': ackTs2,
                      'schoolCode': 'other_school',
                      'response': 'confirmed',
                    },
                  },
                },
              };
            }
            if (path == 'message_responses/msg-pending-2') {
              if (!pendingNowConfirmed) {
                return <String, dynamic>{'ok': true, 'data': null};
              }
              return <String, dynamic>{
                'ok': true,
                'data': <String, dynamic>{
                  'respondedAt': ackTs2,
                  'byClass': <String, dynamic>{
                    '2-3': <String, dynamic>{
                      'classLabel': '2-3',
                      'respondedAt': ackTs2,
                      'schoolCode': 'school_708',
                      'response': 'confirmed',
                    },
                  },
                },
              };
            }
            if (path == 'message_responses/msg-legacy-3') {
              return <String, dynamic>{
                'ok': true,
                'data': <String, dynamic>{
                  'acknowledgedAt': legacyTs,
                  'classKey': '3-1',
                  'schoolCode': 'school_708',
                },
              };
            }
          }
          return <String, dynamic>{'ok': true, 'data': null};
        });

        final msgManifest = BodockModuleManifest.fromJson(<String, dynamic>{
          'id': 'class-msg',
          'name': 'MsgDock',
          'version': '1.0.0',
          'tier': 'first',
          'format': 'flutter.BDM',
          'entry': 'logic.js',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: msgManifest,
                initialParams: const <String, dynamic>{
                  'ackPollIntervalMs': 0,
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // All 3 sent messages remain visible (confirmed messages do NOT disappear)
        expect(find.text('전송된 쪽지 (3)'), findsOneWidget);
        expect(find.byKey(const Key('kernel_msg_ack_msg-multi-1')), findsOneWidget);
        expect(find.byKey(const Key('kernel_msg_ack_msg-pending-2')), findsOneWidget);
        expect(find.byKey(const Key('kernel_msg_ack_msg-legacy-3')), findsOneWidget);

        expect(find.text('확인 2개 교실'), findsOneWidget);
        expect(find.text('확인 대기'), findsOneWidget);
        expect(find.text('확인 1개 교실'), findsOneWidget);
        expect(find.textContaining('2학년 3반'), findsWidgets);
        expect(find.textContaining('2학년 4반'), findsOneWidget);
        expect(find.textContaining('3학년 1반'), findsOneWidget);
        expect(find.textContaining('9학년 9반'), findsNothing);

        // Simulate classroom confirming msg-pending-2 and tapping refresh button
        pendingNowConfirmed = true;
        final refreshBtn = find.byKey(const Key('kernel_msg_ack_refresh_btn'));
        expect(refreshBtn, findsOneWidget);
        await tester.ensureVisible(refreshBtn);
        await tester.tap(refreshBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('전송된 쪽지 (3)'), findsOneWidget);
        expect(find.text('확인 대기'), findsNothing);
        expect(find.text('확인 1개 교실'), findsNWidgets(2));
      },
    );
  });

  group('Track T-2: TBP Viewer GO button, Enter jump, totalPages & cooldown bypass', () {
    test('BodockTbpDhashEngine parses totalPages and bypasses 350ms cooldown on direct targetPage', () async {
      final hashes = <String>[];
      final engine = BodockTbpDhashEngine(
        onDhashChanged: hashes.add,
        isWebOverride: true,
      );
      addTearDown(engine.dispose);

      engine.onDhashMessage(
        jsonEncode(<String, dynamic>{
          'type': 'dhashResult',
          'hash': 'ebook_p162',
          'page': 162,
          'totalPages': 180,
        }),
      );
      expect(engine.lastDetectedPage, 162);
      expect(engine.lastTotalPages, 180);

      // First step nav sets _lastNavTime
      final stepOk = await engine.navigatePage(isNext: true);
      expect(stepOk, isTrue);

      // Immediate second step nav within 350ms is throttled
      final throttled = await engine.navigatePage(isNext: true);
      expect(throttled, isFalse);

      // Immediate explicit targetPage jump bypasses 350ms cooldown (backward & forward)
      final backJump = await engine.navigatePage(isNext: false, targetPage: 100);
      expect(backJump, isTrue);
      expect(engine.currentDhash, 'web_page_100');

      final fwdJump = await engine.navigatePage(isNext: true, targetPage: 165);
      expect(fwdJump, isTrue);
      expect(engine.currentDhash, 'web_page_165');
    });

    testWidgets(
      'BodockTbpViewerDialog GO button and Enter jump identically (forward, backward, and out-of-range)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final engine = BodockTbpDhashEngine(onDhashChanged: (_) {});
        addTearDown(engine.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '국어 2-1',
                url: 'https://example.com/kor2-1',
                onOpenExternal: () async {},
                dhashEngine: engine,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_tbp_page_label')), findsOneWidget);
        expect(find.text('1 쪽'), findsOneWidget);

        // 1. Forward jump via GO button: 1 -> 162
        final input = find.byKey(const Key('bodock_tbp_page_input'));
        final goBtn = find.byKey(const Key('bodock_tbp_page_go_button'));
        await tester.enterText(input, '162');
        await tester.tap(goBtn);
        await tester.pumpAndSettle();
        expect(find.text('162 쪽'), findsOneWidget);

        // 2. Forward jump via GO button: 162 -> 165
        await tester.enterText(input, '165');
        await tester.tap(goBtn);
        await tester.pumpAndSettle();
        expect(find.text('165 쪽'), findsOneWidget);

        // 3. Backward jump via GO button: 165 -> 100
        await tester.enterText(input, '100');
        await tester.tap(goBtn);
        await tester.pumpAndSettle();
        expect(find.text('100 쪽'), findsOneWidget);

        // 4. Forward jump via Enter (onSubmitted): 100 -> 140
        await tester.enterText(input, '140');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();
        expect(find.text('140 쪽'), findsOneWidget);

        // 5. Out-of-range input when totalPages=180 shows range guidance & stays on 140
        engine.onDhashMessage(
          jsonEncode(<String, dynamic>{
            'type': 'dhashResult',
            'hash': 'ebook_p140',
            'page': 140,
            'totalPages': 180,
          }),
        );
        await tester.enterText(input, '200');
        await tester.tap(goBtn);
        await tester.pump();
        expect(find.text('1~180 사이의 쪽수를 입력해 주세요.'), findsOneWidget);
        expect(find.text('140 쪽'), findsOneWidget);

        // 6. Zero input shows lower-bound guidance
        await tester.enterText(input, '0');
        await tester.tap(goBtn);
        await tester.pump();
        expect(find.text('1 이상의 쪽수를 입력해 주세요.'), findsOneWidget);

        // Dispose engine & widget tree cleanly so no burst/polling timers remain pending
        engine.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      },
    );
  });

  group('Track T-3: OOBE STEP 2->3 school unregistered feedback & teacher skip', () {
    testWidgets(
      'Teacher logged in with no school shows inline error banner + SnackBar and allows skipping to STEP 3',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.saveOobeProfile(
          role: 'teacher',
          schoolId: '',
          teacherEmail: 'hi.project2024@gmail.com',
          teacherName: 'project 2024',
        ));

        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'teacher',
              title: 'Bo-dock Tools',
              onReady: () {},
              skipRemoteBootstrap: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Advance from STEP 1 to STEP 2
        final step1Next = find.text('교사 모드로 계속');
        expect(step1Next, findsOneWidget);
        await tester.ensureVisible(step1Next);
        await tester.tap(step1Next);
        await tester.pumpAndSettle();

        final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
        expect(step2Next, findsOneWidget);

        // Click "다음: 역할별 모듈 선택" with NO school registered
        await tester.ensureVisible(step2Next);
        await tester.tap(step2Next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // Must show prominent inline error banner + skip button + SnackBar (never silent no-op)
        expect(find.byKey(const Key('oobe-step2-school-error-banner')), findsOneWidget);
        final skipBtn = find.byKey(const Key('oobe-step2-skip-school-btn'));
        expect(skipBtn, findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);

        // Tapping "학교 나중에 등록" advances cleanly to STEP 3
        await tester.ensureVisible(skipBtn);
        await tester.tap(skipBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('oobe-step2-next-btn')), findsNothing);
        expect(find.textContaining('STEP 3'), findsOneWidget);
      },
    );
  });
}
