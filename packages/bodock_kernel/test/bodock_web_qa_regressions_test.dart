import 'dart:convert';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Defect 2-B: TimetableDock daily view before-school / non-class badges',
      () {
    testWidgets(
        'Monday 00:07 shows 등교 전 in header and zero 진행 중 badges on period cards',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const timetableMod = BodockModuleManifest(
        id: 'mod-timetable',
        name: 'TimetableDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      manager.syscalls.registerService('sys-comcigan', (method, params) async {
        return <String, dynamic>{
          'ok': true,
          'periods': const <Map<String, dynamic>>[
            {'period': 1, 'subject': '공통국어2', 'teacher': '김교사'},
            {'period': 2, 'subject': '공통수학2', 'teacher': '이교사'},
          ],
        };
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: timetableMod,
              initialParams: const <String, dynamic>{
                'nowIso': '2026-12-21T00:07:00',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('등교 전'), findsWidgets);
      expect(find.textContaining('진행 중'), findsNothing);
    });
  });

  group('Defect 3: Native UI for 5 web classroom modules (no raw JSON / stubs)',
      () {
    test('bodockIsNativeIntegratedModule returns true for all 5 modules', () {
      for (final id in const <String>[
        'noise',
        'mod-noise',
        'mod-noisedock',
        'calendar',
        'mod-calendar',
        'memo',
        'mod-memo',
        'search',
        'mod-search',
        'video',
        'mod-video',
      ]) {
        expect(
          bodockIsNativeIntegratedModule(id),
          isTrue,
          reason: '$id should route to native integrated UI',
        );
      }
    });

    test('BodockYouTubeUrlParser parses standard/short/shorts/embed/live URLs',
        () {
      expect(
        BodockYouTubeUrlParser.parse(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        )?.videoId,
        'dQw4w9WgXcQ',
      );
      expect(
        BodockYouTubeUrlParser.parse('https://youtu.be/dQw4w9WgXcQ')?.videoId,
        'dQw4w9WgXcQ',
      );
      expect(
        BodockYouTubeUrlParser.parse(
          'https://www.youtube.com/shorts/dQw4w9WgXcQ',
        )?.videoId,
        'dQw4w9WgXcQ',
      );
      expect(
        BodockYouTubeUrlParser.parse(
          'https://www.youtube.com/embed/dQw4w9WgXcQ',
        )?.videoId,
        'dQw4w9WgXcQ',
      );
      expect(BodockYouTubeUrlParser.parse('not a url'), isNull);
    });

    testWidgets('NoiseDock renders decibel gauge & threshold presets, no JSON',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const mod = BodockModuleManifest(
        id: 'noise',
        name: 'NoiseDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(body: BodockModuleView(manager: manager, module: mod)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_noise_meter_panel')), findsOneWidget);
      expect(find.byKey(const Key('bodock_noise_preset_quiet')), findsOneWidget);
      expect(find.byKey(const Key('bodock_noise_preset_normal')), findsOneWidget);
      expect(find.byKey(const Key('bodock_noise_preset_present')), findsOneWidget);
      expect(find.textContaining('{"ok":'), findsNothing);

      await tester.tap(find.byKey(const Key('bodock_noise_preset_quiet')));
      await tester.pumpAndSettle();
      expect(find.textContaining('경고 기준 45 dB'), findsOneWidget);
    });

    testWidgets('Calendar renders monthly academic calendar UI, no raw JSON',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      manager.syscalls.registerService('sys-neis', (method, params) async {
        return <String, dynamic>{
          'schoolName': '서울고등학교',
          'origin': 'neis',
          'events': const <Map<String, dynamic>>[
            {
              'ymd': '20261221',
              'date': '2026-12-21',
              'dDay': 'D-Day',
              'title': '기말고사',
              'content': '전 학년 지필평가',
              'eventType': '학사일정',
            },
          ],
        };
      });

      const mod = BodockModuleManifest(
        id: 'calendar',
        name: '학사일정',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: mod,
              initialParams: const <String, dynamic>{
                'nowIso': '2026-12-21T09:00:00',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('bodock_academic_calendar_panel')),
        findsOneWidget,
      );
      expect(find.text('2026년 12월'), findsOneWidget);
      expect(find.text('기말고사'), findsOneWidget);
      expect(find.textContaining('SchoolSchedule'), findsNothing);
      expect(find.textContaining('{"'), findsNothing);
    });

    testWidgets('MemoDock renders memo pad UI and creates notes, no raw JSON',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const mod = BodockModuleManifest(
        id: 'memo',
        name: 'MemoDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(body: BodockModuleView(manager: manager, module: mod)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_memo_panel')), findsOneWidget);
      expect(find.byKey(const Key('bodock_memo_empty_state')), findsOneWidget);
      expect(find.textContaining('{"'), findsNothing);

      await tester.tap(find.byKey(const Key('bodock_memo_add_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('bodock_memo_editor_title')),
        '수학 준비물',
      );
      await tester.enterText(
        find.byKey(const Key('bodock_memo_editor_body')),
        '자, 컴퍼스 지참',
      );
      await tester.tap(find.byKey(const Key('bodock_memo_editor_save')));
      await tester.pumpAndSettle();

      expect(find.text('수학 준비물'), findsOneWidget);
      expect(find.text('자, 컴퍼스 지참'), findsOneWidget);
    });

    testWidgets('SearchDock renders unified search UI, no raw settings JSON',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const mod = BodockModuleManifest(
        id: 'search',
        name: 'SearchDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(body: BodockModuleView(manager: manager, module: mod)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_search_panel')), findsOneWidget);
      expect(find.byKey(const Key('bodock_search_input')), findsOneWidget);
      expect(find.text('Google'), findsOneWidget);
      expect(find.text('Naver'), findsOneWidget);
      expect(find.textContaining('{"'), findsNothing);
    });

    testWidgets('VideoDock renders URL input & player, never youtube.com?embed=1',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const mod = BodockModuleManifest(
        id: 'video',
        name: 'VideoDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(body: BodockModuleView(manager: manager, module: mod)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_video_player_panel')), findsOneWidget);
      expect(find.byKey(const Key('bodock_video_url_input')), findsOneWidget);
      expect(find.textContaining('youtube.com?embed=1'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('bodock_video_url_input')),
        'https://youtu.be/dQw4w9WgXcQ',
      );
      await tester.tap(find.byKey(const Key('bodock_video_play_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_video_active_fallback')), findsOneWidget);
      expect(find.textContaining('dQw4w9WgXcQ'), findsWidgets);
    });
  });

  group('Defect 4-A: TimetableDock weekly nav buttons never overlap', () {
    for (final width in const <double>[360, 420, 520, 1280]) {
      testWidgets('no overlap at width ${width.toInt()}px', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        const timetableMod = BodockModuleManifest(
          id: 'mod-timetable',
          name: 'TimetableDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: bodockThemeData(),
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: timetableMod,
                initialParams: const <String, dynamic>{
                  'nowIso': '2026-12-23T09:00:00',
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to weekly view if daily view is active
        final weeklyBtn = find.text('주간');
        if (weeklyBtn.evaluate().isNotEmpty) {
          await tester.tap(weeklyBtn.first);
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byKey(const Key('bodock_timetable_next_week')));
        await tester.pumpAndSettle();

        final prevRect =
            tester.getRect(find.byKey(const Key('bodock_timetable_prev_week')));
        final labelRect =
            tester.getRect(find.byKey(const Key('bodock_timetable_week_label')));
        final nextRect =
            tester.getRect(find.byKey(const Key('bodock_timetable_next_week')));
        final thisWeekRect = tester.getRect(
          find.byKey(const Key('bodock_timetable_this_week_button')),
        );

        expect(prevRect.overlaps(labelRect), isFalse);
        expect(labelRect.overlaps(nextRect), isFalse);
        expect(nextRect.overlaps(thisWeekRect), isFalse);
        expect(prevRect.overlaps(thisWeekRect), isFalse);
        expect(labelRect.overlaps(thisWeekRect), isFalse);
      });
    }
  });

  group('Defect 5: EatDock empty dinner state & monthly calendar kcal label',
      () {
    testWidgets(
        'Dinner toggle with empty dinner hides stale lunch nutrition, allergen, and fetch time',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final todayMeal = <String, dynamic>{
        'schoolName': '서울고등학교',
        'ymd': '20261221',
        'dateLabel': '12월 21일 (월)',
        'origin': 'neis',
        'updatedAt': '2026-12-21T00:00:00',
        'calories': '850.5 kcal',
        'nutrition': '탄수화물(g) : 110 / 단백질(g) : 32',
        'dishes': const <String>['현미밥', '된장국(5.6)', '불고기(5.6.16)'],
        'dinnerDishes': const <String>[],
      };
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cache_today_meal_v1': jsonEncode(todayMeal),
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await tester.runAsync(() async {
        await manager.loadLocalState();
        await manager.saveOobeProfile(
          role: 'class',
          schoolName: '서울고등학교',
          schoolId: '7010083',
          grade: 1,
          classNo: 1,
        );
      });
      manager.syscalls.registerService('sys-neis', (method, params) async {
        return todayMeal;
      });

      const mealMod = BodockModuleManifest(
        id: 'mod-meal',
        name: 'EatDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
        ui: BodockUiSpec(widgetFile: 'buildWidget', appFile: 'buildRoot'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: mealMod,
              initialParams: const <String, dynamic>{
                'nowIso': '2026-12-21T12:00:00',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Lunch tab displays nutrition toggle, allergen toggle, and fetch time
      expect(find.byKey(const Key('bodock_meal_nutrition_toggle')), findsOneWidget);
      expect(find.byKey(const Key('bodock_meal_allergen_toggle')), findsOneWidget);
      expect(find.byKey(const Key('bodock_meal_updated_at')), findsOneWidget);

      // Switch to Dinner tab (empty)
      await tester.tap(find.byKey(const Key('bodock_meal_dinner_tab')));
      await tester.pumpAndSettle();

      expect(find.text('등록된 석식 식단이 없습니다.'), findsOneWidget);
      expect(find.byKey(const Key('bodock_meal_nutrition_toggle')), findsNothing);
      expect(find.byKey(const Key('bodock_meal_allergen_toggle')), findsNothing);
      expect(find.byKey(const Key('bodock_meal_updated_at')), findsNothing);
      expect(find.textContaining('탄수화물'), findsNothing);
      expect(find.textContaining('00:00 조회'), findsNothing);
    });

    testWidgets(
        'Monthly meal calendar renders full kcal instead of clipping to k',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: Scaffold(
            body: BodockMonthlyMealCalendarDialog(
              initialDate: DateTime(2026, 12, 1),
              today: DateTime(2026, 12, 1),
              schoolName: '서울고등학교',
              onFetchMonth: (year, month) async => <String, dynamic>{
                'year': year,
                'month': month,
                'schoolName': '서울고등학교',
                'meals': <String, dynamic>{
                  '20261210': <String, dynamic>{
                    'ymd': '20261210',
                    'calories': '1290.9 kcal',
                    'dishes': const <String>['현미밥', '미역국'],
                  },
                },
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1290.9 kcal'), findsOneWidget);
      expect(find.text('1290.9 k'), findsNothing);
    });
  });
}
