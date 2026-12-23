import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('EatDock substituted school day label (S-2)', () {
    testWidgets(
      'labels past fallback meal (12/23) as 최근 등원일 instead of 다음 등원일 when today is 12/24',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'ymd': '20261223',
            'requestedYmd': '20261224',
            'isExactDate': false,
            'dateLabel': '12월 23일 (수) 급식 · 휴일 대체',
            'origin': 'neis',
            'dishes': <String>['쌀밥', '미역국'],
          }),
        });

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.initialize());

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
              body: BodockIntegratedModuleView(
                module: mealManifest,
                manager: manager,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-24T09:00:00',
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('최근 등원일 급식 · 12월 23일 (수)'), findsOneWidget);
        expect(find.textContaining('다음 등원일 급식 · 12월 23일 (수)'), findsNothing);
      },
    );
  });
}
