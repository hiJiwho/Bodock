import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TaskDock (assessment) & MealCallDock (meal-call) IPC normalization', () {
    test('allows TaskDock (first tier) assessment/taskdock channels with slash/backslash normalization', () async {
      final bridge = BodockRootBridge();
      bridge.registerIpc('assessment.list', (_) => '{"ok":true,"items":["수학 수행"]}');
      bridge.registerIpc('taskdock.sync', (_) => '{"ok":true,"synced":true}');

      // Dot-separated and backslash-separated channels both normalize & dispatch cleanly.
      final res1 = await bridge.callIpc(
        'assessment.list',
        '{}',
        BodockTier.first,
        'assessment',
      );
      expect(jsonDecode(res1)['ok'], isTrue);

      final res2 = await bridge.callIpc(
        r'assessment\list',
        '{}',
        BodockTier.first,
        'assessment',
      );
      expect(jsonDecode(res2)['ok'], isTrue);

      final res3 = await bridge.invokeBridge(
        'ipc.call',
        jsonEncode({'channel': r'taskdock\sync', 'payload': {}}),
        callerTier: BodockTier.first,
        callerModuleId: 'assessment',
      );
      expect(jsonDecode(res3)['synced'], isTrue);

      expect(BodockModuleIds.canonicalize('taskdock'), 'assessment');
    });

    test('allows MealCallDock (first tier) meal-call/class-messaging channels with normalization', () async {
      final bridge = BodockRootBridge();
      bridge.registerIpc('meal-call.latest', (_) => '{"ok":true,"grade":3,"classNo":2}');
      bridge.registerIpc('class-messaging.latest', (_) => '{"ok":true,"count":1}');

      final res1 = await bridge.callIpc(
        r'meal-call\latest',
        '{}',
        BodockTier.first,
        'meal-call',
      );
      expect(jsonDecode(res1)['grade'], 3);

      final res2 = await bridge.invokeBridge(
        'ipc.call',
        jsonEncode({'channel': r'class-messaging\latest', 'payload': {}}),
        callerTier: BodockTier.first,
        callerModuleId: 'meal-call',
      );
      expect(jsonDecode(res2)['count'], 1);
    });


    test('allows first-tier IPC methods (getMessages/sendMessage/setMessages/sendMealCall/etc.) & service+method routing', () async {
      final fallbackCalls = <String>[];
      final bridge = BodockRootBridge(
        onFallbackIpc: (channel, payloadJson) async {
          fallbackCalls.add(channel);
          if (channel == 'class-messaging.getMessages') {
            return jsonEncode({'ok': true, 'messages': ['수행평가 공지'], 'items': ['수행평가 공지']});
          }
          return jsonEncode({'ok': true, 'channel': channel});
        },
      );

      // Exact payload shape emitted by assessment.flutter.BDM on Web
      final assessmentRes = await bridge.invokeBridge(
        'ipc.call',
        jsonEncode({
          'service': 'class-messaging',
          'method': 'getMessages',
          'params': {'schoolCode': 'TEST'},
        }),
        callerTier: BodockTier.first,
        callerModuleId: 'assessment',
      );
      final assessmentDecoded = jsonDecode(assessmentRes) as Map<String, dynamic>;
      expect(assessmentDecoded['ok'], isTrue);
      expect(assessmentDecoded['messages'], contains('수행평가 공지'));
      expect(fallbackCalls, contains('class-messaging.getMessages'));

      // Bare method names used across first-party modules must also be permitted for tier=first
      for (final cap in const [
        'getMessages',
        'sendMessage',
        'setMessages',
        'sendClassMessage',
        'sendMealCall',
        'getMeal',
        'getMonthMeals',
        'getSchedule',
        'getTimetable',
        'getCurrentSlot',
        'getProfile',
        'getState',
        'listFiles',
        'listDir',
        'getSession',
        'setSession',
      ]) {
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.first, cap),
          isTrue,
          reason: 'Expected tier=first to allow $cap',
        );
      }

      // External tiers (second/third) remain strictly blocked from messaging/auth/cloud/files
      for (final cap in const [
        'getMessages',
        'sendMessage',
        'setMessages',
        'sendMealCall',
        'class-messaging.getMessages',
        'cloud-core.listFiles',
        'auth.getSession',
      ]) {
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.second, cap),
          isFalse,
          reason: 'Expected tier=second to block $cap',
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.third, cap),
          isFalse,
          reason: 'Expected tier=third to block $cap',
        );
      }
    });

    test('continues to reject bare backslash and Windows drive paths', () async {
      final bridge = BodockRootBridge();

      expect(
        () => bridge.callIpc(r'\\', '{}', BodockTier.first, 'assessment'),
        throwsA(isA<BodockPermissionException>()),
      );
      expect(
        () => bridge.callIpc(r'\', '{}', BodockTier.first, 'meal-call'),
        throwsA(isA<BodockPermissionException>()),
      );
      expect(
        () => bridge.callIpc(
          r'C:\Users\teacher\secret.txt',
          '{}',
          BodockTier.first,
          'assessment',
        ),
        throwsA(isA<BodockPermissionException>()),
      );
    });
  });

  group('Native Dart TimetableDock & removal of "준비 중입니다" stubs', () {
    testWidgets('TimetableDock renders weekly/daily toggle natively without external browser dependency', (tester) async {
      final manager = BodockModuleManager();
      const timetableManifest = BodockModuleManifest(
        id: 'timetable',
        name: 'TimetableDock',
        version: '1.0.0',
        layer: BodockLayer.sysmod,
        entry: 'main.dart',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: timetableManifest,
              initialParams: const {'nowIso': '2026-12-18T09:00:00'},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('bodock_timetable_weekly_tab')), findsOneWidget);
      expect(find.byKey(const Key('bodock_timetable_daily_tab')), findsOneWidget);
      expect(find.text('브라우저에서 열기'), findsNothing);
      expect(find.textContaining('준비 중입니다'), findsNothing);

      await tester.tap(find.byKey(const Key('bodock_timetable_daily_tab')));
      await tester.pump();
      expect(find.textContaining('오늘 시간표'), findsOneWidget);
    });


    testWidgets('TaskDock renders empty state ("수행평가 없음" + 추가) without debug JSON chip and adds items', (tester) async {
      final manager = BodockModuleManager();
      const assessmentManifest = BodockModuleManifest(
        id: 'assessment',
        name: 'TaskDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'main.dart',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: assessmentManifest,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_assessment_empty_state')), findsOneWidget);
      expect(find.text('수행평가 없음'), findsOneWidget);
      expect(find.byKey(const Key('bodock_assessment_empty_add_button')), findsOneWidget);
      // No raw IPC debug JSON chip leaked into release UI
      expect(find.textContaining('{"ok":'), findsNothing);

      // Add a new assessment item and verify empty state transitions to item row
      await tester.enterText(
        find.byKey(const Key('bodock_assessment_title_input')),
        '영어 발표 수행평가',
      );
      await tester.tap(find.text('추가'));
      await tester.pumpAndSettle();

      expect(find.text('영어'), findsWidgets);
      expect(find.text('발표 수행평가'), findsOneWidget);
      expect(find.byKey(const Key('bodock_assessment_empty_state')), findsNothing);
    });

    testWidgets('TeacherDock and unknown modules do not show "준비 중입니다" stub text', (tester) async {
      final manager = BodockModuleManager();
      const teacherManifest = BodockModuleManifest(
        id: 'teacherdock',
        name: 'TeacherDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'main.dart',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: teacherManifest,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('교사 허브'), findsOneWidget);
      expect(find.textContaining('준비 중입니다'), findsNothing);

      const unknownManifest = BodockModuleManifest(
        id: 'custom-uninstalled',
        name: 'CustomDock',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        entry: 'main.dart',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: unknownManifest,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('모듈이 설치되지 않았습니다'), findsOneWidget);
      expect(find.textContaining('준비 중입니다'), findsNothing);
    });
  });
}
