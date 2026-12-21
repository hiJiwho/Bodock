import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('TimetableDock (Web & Windows) grid, loading, empty state & close X', () {
    testWidgets(
      'renders weekly grid with Comcigan/NEIS data, toggles daily view, and has non-overlapping clickable X button',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.configureComciganForTest(
          cachedTodayTimetable: <String, dynamic>{
            'schoolName': '테스트고등학교',
            'origin': 'comcigan',
            'days': <List<Map<String, dynamic>>>[
              [
                {'subject': '국어', 'teacher': '김교사'},
                {'subject': '수학', 'teacher': '이교사'},
              ],
              [
                {'ITRT_CNTNT': '영어', 'teacher': '박교사'},
                {'subject': '물리', 'teacher': '최교사'},
              ],
              [
                {'subject': '한국사'},
              ],
              [
                {'subject': '정보'},
              ],
              [
                {'subject': '체육'},
              ],
            ],
            'periods': [
              {'subject': '국어', 'teacher': '김교사'},
              {'subject': '수학', 'teacher': '이교사'},
            ],
          },
        );

        var closed = false;
        const manifest = BodockModuleManifest(
          id: 'mod-timetable',
          name: 'TimetableDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 700,
                child: BodockModuleView(
                  manager: manager,
                  module: manifest,
                  initialParams: const {'nowIso': '2026-12-18T14:00:00'},
                  onClose: () => closed = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Weekly grid renders weekdays and subjects (including NEIS ITRT_CNTNT)
        final weeklyGrid = find.byKey(const Key('bodock_timetable_weekly_grid'));
        expect(weeklyGrid, findsOneWidget);
        expect(find.descendant(of: weeklyGrid, matching: find.text('월')), findsOneWidget);
        expect(find.descendant(of: weeklyGrid, matching: find.text('금')), findsOneWidget);
        expect(find.descendant(of: weeklyGrid, matching: find.textContaining('국어')), findsOneWidget);
        expect(find.descendant(of: weeklyGrid, matching: find.textContaining('영어')), findsOneWidget);
        expect(find.text('컴시간 연동'), findsOneWidget);
        expect(find.textContaining('준비 중'), findsNothing);
        expect(find.textContaining('{"ok":'), findsNothing);

        // Toggle to daily view
        await tester.tap(find.byKey(const Key('bodock_timetable_daily_tab')));
        await tester.pumpAndSettle();
        expect(find.textContaining('오늘 시간표'), findsOneWidget);
        expect(find.textContaining('국어'), findsOneWidget);

        // Unified BodockCustomTitleBar renders close button and no back button
        expect(find.byKey(const Key('bodock_titlebar')), findsOneWidget);
        expect(find.byKey(const Key('bodock_integrated_back_button')), findsNothing);
        final closeFinder = find.byKey(const Key('bodock_titlebar_close'));
        expect(closeFinder, findsOneWidget);

        await tester.tap(closeFinder);
        await tester.pump();
        expect(closed, isTrue);
      },
    );

    testWidgets(
      'renders explicit empty state when school is unconfigured and loading state while refreshing',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final completer = Completer<Map<String, dynamic>>();
        manager.syscalls.registerService('sys-neis', (method, params) {
          if (method == 'getTimetable') return completer.future;
          return <String, dynamic>{'dishes': const <String>[]};
        });

        const manifest = BodockModuleManifest(
          id: 'timetable',
          name: 'TimetableDock',
          version: '1.0.0',
          layer: BodockLayer.sysmod,
          entry: 'main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: manifest,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Unconfigured empty state
        expect(
          find.byKey(const Key('bodock_timetable_empty_state')),
          findsOneWidget,
        );
        expect(find.textContaining('학교·학년·반이 설정되지 않았습니다'), findsOneWidget);

        // Trigger refresh -> loading state appears while async IPC is in-flight
        await tester.tap(
          find.byKey(const Key('bodock_timetable_refresh_button')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('bodock_timetable_loading_state')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Complete refresh -> returns to empty state cleanly without crashing
        completer.complete(<String, dynamic>{'periods': const <dynamic>[]});
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_timetable_loading_state')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('bodock_timetable_empty_state')),
          findsOneWidget,
        );
      },
    );
  });

  group('Native routing for EatDock, MealCallDock, TeacherDock & Boardest (with EVC runtime)', () {
    late Directory tmpDir;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_p1_test_');
      final store = BodockAbSlotStore(tmpDir);
      await store.init();
      evcRuntime = BodockEvcRuntime(
        abStore: store,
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
      'EatDock routes natively even with EVC runtime, renders NEIS dishes, allergens, and today/tomorrow tabs',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '테스트고등학교',
            'ymd': '20261218',
            'isExactDate': true,
            'dateLabel': '12월 18일 (금) 급식',
            'calories': '810.5 Kcal',
            'dishes': [
              '현미밥',
              '쇠고기미역국 (5.6.16)',
              '계란말이 (1)',
            ],
          }),
          'bodock_cache_tomorrow_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '테스트고등학교',
            'ymd': '20261219',
            'isExactDate': true,
            'dateLabel': '12월 19일 (토) 급식',
            'calories': '740.0 Kcal',
            'dishes': ['카레라이스 (2.5.6)'],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        const mealManifest = BodockModuleManifest(
          id: 'mod-meal',
          name: 'EatDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: mealManifest,
                evcRuntime: evcRuntime,
                initialParams: const {'nowIso': '2026-12-18T09:00:00'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('오늘의 급식 (NEIS)'), findsOneWidget);
        expect(find.text('810.5 Kcal'), findsOneWidget);
        expect(find.text('쇠고기미역국'), findsOneWidget);
        expect(find.text('난류(1)'), findsOneWidget);
        expect(find.text('난류'), findsOneWidget);
        expect(find.textContaining('준비 중'), findsNothing);
        expect(find.textContaining('.BDM 패키지가 설치되어 있지 않습니다'), findsNothing);
        expect(find.textContaining('{"ok":'), findsNothing);

        // Switch to tomorrow tab
        await tester.tap(find.byKey(const Key('bodock_meal_tomorrow_tab')));
        await tester.pumpAndSettle();
        expect(find.text('내일의 급식 (NEIS)'), findsOneWidget);
        expect(find.text('카레라이스'), findsOneWidget);
      },
    );

    testWidgets(
      'MealCallDock routes natively with EVC runtime, sends call and records history without raw JSON',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        var rtdbCalled = false;
        manager.syscalls.registerService('sys-rtdb', (method, params) {
          if (method == 'sendMealCall') {
            rtdbCalled = true;
            return <String, dynamic>{'ok': true};
          }
          return <String, dynamic>{'ok': true};
        });

        const mealCallManifest = BodockModuleManifest(
          id: 'mod-mealcall-teacher',
          name: 'MealCallDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: mealCallManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('실시간 급식 호출 (MealCallDock)'), findsOneWidget);
        expect(find.textContaining('준비 중'), findsNothing);
        expect(find.textContaining('.BDM 패키지가 설치되어 있지 않습니다'), findsNothing);
        expect(find.textContaining('{"ok":'), findsNothing);

        await tester.tap(find.byKey(const Key('bodock_mealcall_send_button')));
        await tester.pumpAndSettle();

        expect(rtdbCalled, isTrue);
        expect(find.text('1학년 1반 급식 호출'), findsOneWidget);
      },
    );

    testWidgets(
      'TeacherDock routes natively with EVC runtime, shows class hub and saves notices',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        const teacherManifest = BodockModuleManifest(
          id: 'mod-teacher',
          name: 'TeacherDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: teacherManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('교사 허브 · 학급 현황'), findsOneWidget);
        expect(find.text('교사 · 학급 공지 등록'), findsOneWidget);
        expect(find.textContaining('준비 중'), findsNothing);
        expect(find.textContaining('.BDM 패키지가 설치되어 있지 않습니다'), findsNothing);
        expect(find.textContaining('{"ok":'), findsNothing);

        final noticeInput = find.byKey(const Key('bodock_teacher_notice_input'));
        final noticeSubmit = find.byKey(const Key('bodock_teacher_notice_submit'));
        await tester.ensureVisible(noticeInput);
        await tester.enterText(noticeInput, '5교시 강당 집결');
        await tester.ensureVisible(noticeSubmit);
        await tester.tap(noticeSubmit);
        await tester.pumpAndSettle();

        expect(find.text('5교시 강당 집결'), findsOneWidget);
      },
    );

    testWidgets(
      'Boardest / PenDock routes natively to BodockPenDockView canvas with EVC runtime',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        const boardestManifest = BodockModuleManifest(
          id: 'boardest',
          name: 'Boardest',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: boardestManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BodockPenDockView), findsOneWidget);
        expect(find.textContaining('준비 중'), findsNothing);
        expect(find.textContaining('.BDM 패키지가 설치되어 있지 않습니다'), findsNothing);
      },
    );
  });

  group('Windows backslash (\\\\) IPC permission normalization across all 5 modules', () {
    test(
      'normalizes single and double backslash channels for TaskDock, MealCallDock, TeacherDock, EatDock, and TimetableDock',
      () async {
        final bridge = BodockRootBridge();
        bridge.registerIpc('assessment.list', (_) => '{"ok":true,"mod":"task"}');
        bridge.registerIpc('meal-call.sendMealCall', (_) => '{"ok":true,"mod":"mealcall"}');
        bridge.registerIpc('teacher.getProfile', (_) => '{"ok":true,"mod":"teacher"}');
        bridge.registerIpc('eatdock.getMeal', (_) => '{"ok":true,"mod":"eat"}');
        bridge.registerIpc('timetabledock.getTimetable', (_) => '{"ok":true,"mod":"timetable"}');

        final cases = <(String channel, String callerId, String expectedMod)>[
          (r'assessment\\list', 'assessment', 'task'),
          (r'meal-call\\sendMealCall', 'meal-call', 'mealcall'),
          (r'teacher\\getProfile', 'teacher', 'teacher'),
          (r'eatdock\\getMeal', 'meal', 'eat'),
          (r'timetabledock\\getTimetable', 'timetable', 'timetable'),
        ];

        for (final (channel, callerId, expectedMod) in cases) {
          final raw = await bridge.callIpc(
            channel,
            '{}',
            BodockTier.first,
            callerId,
          );
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          expect(decoded['ok'], isTrue, reason: 'channel=$channel');
          expect(decoded['mod'], expectedMod, reason: 'channel=$channel');
        }

        // service + method with Windows trailing/leading backslashes
        final serviceRes = await bridge.invokeBridge(
          'ipc.call',
          jsonEncode({
            'service': r'meal-call\',
            'method': r'\sendMealCall',
            'params': {'grade': 2, 'classNo': 3},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'meal-call',
        );
        expect(jsonDecode(serviceRes)['mod'], 'mealcall');

        // External tiers must still be blocked from teacher-hub & class-messaging
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.second, r'teacher\getProfile'),
          isFalse,
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.third, r'meal-call\\sendMealCall'),
          isFalse,
        );
      },
    );

    test(
      'strictly rejects bare \\\\, \\, empty, and Windows drive paths for all 5 first-party modules',
      () {
        final bridge = BodockRootBridge();
        const modules = [
          'assessment',
          'meal-call',
          'teacher',
          'meal',
          'timetable',
        ];
        const invalidChannels = [
          r'\\',
          r'\',
          '',
          '   ',
          r'C:\Windows\System32\cmd.exe',
        ];

        for (final mod in modules) {
          for (final bad in invalidChannels) {
            expect(
              () => bridge.callIpc(bad, '{}', BodockTier.first, mod),
              throwsA(isA<BodockPermissionException>()),
              reason: 'module=$mod bad=$bad',
            );
          }
        }
      },
    );
  });
}
