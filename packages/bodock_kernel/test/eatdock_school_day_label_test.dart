import 'package:bodock_kernel/bodock_kernel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('EatDock substituted school day label (S-2)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'labels past fallback meal (12/23) as 최근 등원일 instead of 다음 등원일 when today is 12/24',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        const eatModule = BodockModuleManifest(
          id: 'mod-eatdock',
          name: 'EatDock',
          version: '0.9.7',
          description: 'EatDock',
          layer: BodockLayer.firstmod,
          entry: 'package:eatdock/main.dart',
        );

        manager.syscalls.registerService('sys-neis', (method, params) async {
          if (method == 'getMeal') {
            return <String, dynamic>{
              'ok': true,
              'origin': 'neis',
              'ymd': '20261223',
              'requestedYmd': '20261224',
              'isExactDate': false,
              'dateLabel': '12월 23일 (수) 급식 · 휴일 대체',
              'schoolName': '테스트중학교',
              'dishes': <String>['쌀밥', '미역국'],
            };
          }
          return <String, dynamic>{'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                module: eatModule,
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
