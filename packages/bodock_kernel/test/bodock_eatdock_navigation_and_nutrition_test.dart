import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mealManifest = BodockModuleManifest(
    id: 'mod-meal',
    name: 'EatDock',
    version: '1.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  testWidgets(
      'EatDock navigates past tomorrow (모레) and yesterday (어제), enforces ±7d range bounds, and toggles NEIS nutrition info',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // Monday 2026-12-21 so offsets -1 (Sun->Fri -3), +1 (Tue), +2 (Wed), etc. are deterministic.
    // Use Wednesday 2026-12-23 so -1 = Tue, +1 = Thu, +2 = Fri!
    const nowIso = '2026-12-23T09:00:00';

    SharedPreferences.setMockInitialValues(<String, Object>{
      'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
        'ymd': '20261223',
        'requestedYmd': '20261223',
        'isExactDate': true,
        'schoolName': '양동중학교',
        'dateLabel': '12월 23일 (수) 급식',
        'calories': '790.0 Kcal',
        'ntrInfo':
            '탄수화물(g) : 112.5<br/>단백질(g) : 34.2<br/>지방(g) : 18.7<br/>나트륨(mg) : 810.0',
        'origin': 'neis',
        'dishes': ['현미밥', '미역국 (5.6)'],
      }),
      'bodock_cache_tomorrow_meal_v1': jsonEncode(<String, dynamic>{
        'ymd': '20261224',
        'requestedYmd': '20261224',
        'isExactDate': true,
        'schoolName': '양동중학교',
        'dateLabel': '12월 24일 (목) 급식',
        'calories': '805.0 Kcal',
        'origin': 'neis',
        'dishes': ['잡곡밥', '김치찌개 (9.10)'],
      }),
    });

    final fetchedOffsets = <int>[];
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);
    await tester.runAsync(() => manager.loadLocalState());

    manager.syscalls.registerService('sys-neis', (method, params) async {
      if (method == 'getMeal') {
        final offset = (params['offsetDays'] as num?)?.toInt() ?? 0;
        fetchedOffsets.add(offset);
        final dt = DateTime(2026, 12, 23).add(Duration(days: offset));
        final ymd =
            '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}';
        return <String, dynamic>{
          'ymd': ymd,
          'requestedYmd': ymd,
          'isExactDate': true,
          'schoolName': '양동중학교',
          'dateLabel': '${dt.month}월 ${dt.day}일 급식',
          'calories': '760.0 Kcal',
          'ntrInfo':
              '탄수화물(g) : 105.0<br/>단백질(g) : 30.0<br/>지방(g) : 17.5<br/>나트륨(mg) : 750.0',
          'origin': 'neis',
          'dishes': ['오프셋$offset 특식'],
        };
      }
      return <String, dynamic>{'ok': true};
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockModuleView(
            manager: manager,
            module: mealManifest,
            initialParams: const {'nowIso': nowIso},
          ),
        ),
      ),
    );

    // Today meal + nutrition toggle
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('현미밥'), findsOneWidget);
    expect(find.byKey(const Key('bodock_meal_nutrition_section')), findsNothing);

    await tester.tap(find.byKey(const Key('bodock_meal_nutrition_toggle')));
    await tester.pump();
    expect(
      find.byKey(const Key('bodock_meal_nutrition_section')),
      findsOneWidget,
    );
    expect(find.textContaining('탄수화물(g): 112.5'), findsOneWidget);
    expect(find.textContaining('단백질(g): 34.2'), findsOneWidget);
    expect(find.textContaining('지방(g): 18.7'), findsOneWidget);
    expect(find.textContaining('나트륨(mg): 810.0'), findsOneWidget);

    // Move to tomorrow (+1) then day after tomorrow (+2, 모레)
    await tester.tap(find.byKey(const Key('bodock_meal_next_day')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('잡곡밥'), findsOneWidget);

    await tester.tap(find.byKey(const Key('bodock_meal_next_day')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(fetchedOffsets, contains(2));
    expect(find.text('오프셋2 특식'), findsOneWidget);
    expect(find.byKey(const Key('bodock_meal_offset_label')), findsOneWidget);
    expect(find.text('모레'), findsOneWidget);
    expect(find.text('모레의 급식 (NEIS)'), findsOneWidget);

    // Keep tapping '>' until disabled at +7 bound (Fri +2 -> Mon +5 -> Tue +6 -> Wed +7 -> Thu +8 blocked)
    for (var i = 0; i < 6; i++) {
      final btn = tester.widget<IconButton>(
        find.byKey(const Key('bodock_meal_next_day')),
      );
      if (btn.onPressed == null) break;
      await tester.tap(find.byKey(const Key('bodock_meal_next_day')));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final nextBtnAtLimit = tester.widget<IconButton>(
      find.byKey(const Key('bodock_meal_next_day')),
    );
    expect(nextBtnAtLimit.onPressed, isNull);
    expect(find.byKey(const Key('bodock_meal_range_notice')), findsOneWidget);

    // Jump back to today and go to yesterday (-1, 어제)
    await tester.tap(find.byKey(const Key('bodock_meal_today_tab')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('bodock_meal_prev_day')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(fetchedOffsets, contains(-1));
    expect(find.text('오프셋-1 특식'), findsOneWidget);
    expect(find.text('어제'), findsOneWidget);
    expect(find.text('어제의 급식 (NEIS)'), findsOneWidget);
  });
}
