import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('MsgDock native routing & raw JSON regression', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_msgdock_test_');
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
      'mod-msgdock-teacher routes natively even with EVC runtime and never exposes raw JSON',
      (tester) async {
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          return <String, dynamic>{'ok': true, 'status': 200};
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

        expect(find.text('학급 · 전용실 쪽지 (MsgDock)'), findsOneWidget);
        expect(find.byKey(const Key('bodock_msg_empty_state')), findsOneWidget);
        expect(find.textContaining('{"ok":'), findsNothing);
        expect(find.textContaining('"messages":[]'), findsNothing);
        expect(find.textContaining('"items":[]'), findsNothing);

        // Sending a message renders a clean message card without raw JSON.
        await tester.enterText(
          find.byKey(const Key('bodock_msg_input')),
          '3교시 과학실로 이동하세요',
        );
        await tester.tap(find.byKey(const Key('bodock_msg_send_button')));
        await tester.pumpAndSettle();

        expect(find.text('3교시 과학실로 이동하세요'), findsOneWidget);
        expect(find.byKey(const Key('bodock_msg_empty_state')), findsNothing);
        expect(find.textContaining('{"ok":'), findsNothing);
      },
    );

    testWidgets(
      'canonical class-msg id routes natively to MsgDock UI',
      (tester) async {
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const classMsgManifest = BodockModuleManifest(
          id: 'class-msg',
          name: 'ClassMsg · 학급 메시지',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'package:class_msg/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: classMsgManifest,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('학급 · 전용실 쪽지 (MsgDock)'), findsOneWidget);
        expect(find.textContaining('{"ok":'), findsNothing);
      },
    );
  });

  group('EatDock meal fetch timestamp & cache badge', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_meal_meta_test_');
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

    const mealManifest = BodockModuleManifest(
      id: 'mod-meal',
      name: 'EatDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );

    testWidgets(
      'shows NEIS 연동 badge and HH:mm 조회 timestamp for live meal payload',
      (tester) async {
        final fetched = DateTime(2026, 12, 19, 8, 35);
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '양동중학교',
            'dateLabel': '12월 19일 (토) 급식',
            'calories': '790.0 Kcal',
            'origin': 'neis',
            'updatedAt': fetched.millisecondsSinceEpoch,
            'dishes': ['현미밥', '미역국 (5.6)'],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: mealManifest,
                evcRuntime: evcRuntime,
                initialParams: const {'nowIso': '2026-12-19T10:00:00'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_meal_origin_badge')), findsOneWidget);
        expect(find.text('NEIS 연동'), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_updated_at')), findsOneWidget);
        expect(find.text('08:35 조회'), findsOneWidget);
      },
    );

    testWidgets(
      'shows 오프라인 캐시 badge when meal payload is marked fromCache',
      (tester) async {
        final fetched = DateTime(2026, 12, 19, 7, 5);
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '양동중학교',
            'dateLabel': '12월 19일 (토) 급식',
            'calories': '790.0 Kcal',
            'origin': 'neis',
            'fromCache': true,
            'updatedAt': fetched.millisecondsSinceEpoch,
            'dishes': ['현미밥', '미역국 (5.6)'],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: mealManifest,
                evcRuntime: evcRuntime,
                initialParams: const {'nowIso': '2026-12-19T10:00:00'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_meal_origin_badge')), findsOneWidget);
        expect(find.text('캐시 데이터 · 07:05 기준'), findsOneWidget);
        expect(find.text('07:05 조회'), findsOneWidget);
      },
    );

    testWidgets(
      'shows 기본 식단 badge and omits timestamp when fallback meal has no updatedAt',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '양동중학교',
            'dateLabel': '12월 19일 (토) 급식',
            'calories': '785.4 Kcal',
            'origin': 'fallback',
            'dishes': ['현미밥'],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: mealManifest,
                evcRuntime: evcRuntime,
                initialParams: const {'nowIso': '2026-12-19T10:00:00'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_meal_origin_badge')), findsOneWidget);
        expect(find.text('기본 식단'), findsOneWidget);
        expect(find.byKey(const Key('bodock_meal_updated_at')), findsNothing);
      },
    );
  });
}
