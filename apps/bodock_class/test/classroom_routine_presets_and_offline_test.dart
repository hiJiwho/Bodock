import 'package:bodock_class/models/classroom_routine_preset.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/services/workspace_persistence_service.dart';
import 'package:bodock_class/widgets/routine_preset_sheet.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineWidgetManager extends BodockModuleManager {
  _OfflineWidgetManager({
    this.mealOverride,
  });

  Map<String, dynamic>? mealOverride;

  @override
  Map<String, dynamic>? get cachedTodayMeal => mealOverride;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Track G-1: ClassroomRoutinePreset model, filtering, reflow & persistence', () {
    test('provides 5 built-in presets with zero Codock or TBP entries', () {
      const presets = ClassroomRoutinePreset.builtInPresets;
      expect(presets.length, equals(5));
      expect(
        presets.map((p) => p.name).toList(),
        equals(<String>['아침조회', '수업중', '모둠활동', '쉬는시간', '정리/종례']),
      );
      for (final preset in presets) {
        for (final item in [...preset.items, ...preset.hotseatItems]) {
          final raw =
              '${item.title} ${item.url ?? ''} ${item.packageName ?? ''} ${item.requiredModuleId ?? ''}'
                  .toLowerCase();
          expect(raw.contains('codock'), isFalse);
          expect(raw.contains('tbp'), isFalse);
        }
      }
    });

    test('skips uninstalled modules cleanly and counts skipped modules accurately', () {
      final morning = ClassroomRoutinePreset.builtInPresets.first;
      // Only clock and meal are installed (timetable, calendar, memo are missing).
      final plan = morning.resolveForGrid(
        targetCountX: 15,
        targetCountY: 9,
        hasVerticalHotseat: false,
        hotseatCount: 6,
        installedModuleIds: const <String>{'clock', 'meal'},
      );

      expect(plan.appliedItemCount, equals(2));
      expect(plan.skippedModuleCount, equals(3));
      expect(
        plan.skippedModuleIds,
        containsAll(<String>['timetable', 'calendar', 'memo']),
      );
    });

    test('reflows preset cleanly onto narrow 9x15 mobile grid without out-of-bounds spans', () {
      final lesson = ClassroomRoutinePreset.builtInPresets[1]; // 수업중
      final plan = lesson.resolveForGrid(
        targetCountX: 9,
        targetCountY: 15,
        hasVerticalHotseat: false,
        hotseatCount: 5,
        installedModuleIds: null,
      );

      final items = (plan.restoreMap['items'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(items, isNotEmpty);
      for (final item in items) {
        final cx = (item['cellX'] as num).toInt();
        final cy = (item['cellY'] as num).toInt();
        final sx = (item['spanX'] as num).toInt();
        final sy = (item['spanY'] as num).toInt();
        expect(cx, greaterThanOrEqualTo(0));
        expect(cy, greaterThanOrEqualTo(0));
        expect(cx + sx, lessThanOrEqualTo(9));
        expect(cy + sy, lessThanOrEqualTo(15));
      }
    });

    test('applies preset, saves backup, and restores previous layout on undo', () async {
      final engine = LauncherEngineClient();
      await engine.connect();
      final initial = await engine.initGrid(countX: 15, countY: 9, cellWidth: 80, cellHeight: 80, hotseatCount: 6, hasVerticalHotseat: false);
      expect(initial, isNotNull);

      // Save backup before applying preset.
      await WorkspacePersistenceService.saveUndoBackup(
        initial,
        isLandscape: true,
      );

      final morning = ClassroomRoutinePreset.builtInPresets.first;
      final plan = morning.resolveForGrid(
        targetCountX: 15,
        targetCountY: 9,
        hasVerticalHotseat: false,
        hotseatCount: 6,
        installedModuleIds: const <String>{'clock', 'timetable', 'meal'},
      );
      final applied = await engine.restoreSavedLayout(
        plan.restoreMap,
        allowAutoInjectSystemApps: false,
      );
      expect(applied, isNotNull);
      expect(applied!.items.length, equals(3));

      // Undo restores original layout from backup.
      final backup = await WorkspacePersistenceService.loadUndoBackup(
        isLandscape: true,
      );
      expect(backup, isNotNull);
      final undone = await engine.restoreSavedLayout(
        backup!,
        allowAutoInjectSystemApps: false,
      );
      expect(undone, isNotNull);
      expect(undone!.items.length, equals(initial.items.length));
    });

    test('saves, renames, and deletes custom user presets in SharedPreferences', () async {
      final state = EngineWorkspaceState(
        countX: 15,
        countY: 9,
        cellWidth: 80,
        cellHeight: 80,
        screenOrder: const <int>[0],
        items: const <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'ClockDock · 디지털 시계',
            itemType: AospFavorites.itemTypeCustomAppWidget,
            cellX: 0,
            cellY: 0,
            spanX: 4,
            spanY: 3,
            url: 'widget://bodock_big_clock',
          ),
        ],
        hotseatItems: const <LauncherItem>[],
        backend: EngineBackend.standaloneFallback,
      );

      final custom = ClassroomRoutinePreset.fromWorkspaceState(
        id: 'custom_math_1',
        name: '수학 수업',
        state: state,
      );
      await WorkspacePersistenceService.saveCustomPreset(custom);
      var loaded = await WorkspacePersistenceService.loadCustomPresets();
      expect(loaded.length, equals(1));
      expect(loaded.first.name, equals('수학 수업'));

      await WorkspacePersistenceService.renameCustomPreset(
        'custom_math_1',
        '과학 실험 수업',
      );
      loaded = await WorkspacePersistenceService.loadCustomPresets();
      expect(loaded.first.name, equals('과학 실험 수업'));

      await WorkspacePersistenceService.deleteCustomPreset('custom_math_1');
      loaded = await WorkspacePersistenceService.loadCustomPresets();
      expect(loaded, isEmpty);
    });
  });

  group('Track G-1: RoutinePresetSheet responsive UI (360px & wide)', () {
    testWidgets('renders without overflow on 360px mobile and triggers apply/undo', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      String? appliedId;
      var undoTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoutinePresetSheet(
              builtInPresets: ClassroomRoutinePreset.builtInPresets,
              customPresets: const <ClassroomRoutinePreset>[],
              installedModuleIds: const <String>{'clock', 'meal'},
              isTeacherMode: false,
              canUndo: true,
              onApplyPreset: (p) async => appliedId = p.id,
              onSaveCurrentAsPreset: (_) async {},
              onRenameCustomPreset: (_, _) async {},
              onDeleteCustomPreset: (_) async {},
              onUndoLastApply: () async => undoTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('수업 루틴 프리셋'), findsOneWidget);
      expect(find.text('아침조회'), findsOneWidget);
      expect(find.textContaining('미설치 모듈'), findsWidgets);

      await tester.tap(find.byKey(const Key('routine_preset_undo_button')));
      await tester.pumpAndSettle();
      expect(undoTapped, isTrue);
      expect(appliedId, isNull);
    });
  });

  group('Track G-3: WebWidgetCard cache timestamp & offline no-stub guard', () {
    testWidgets(
      'shows cache timestamp label when offline with cached meal, and no-cache retry without sample dishes when cache is empty',
      (tester) async {
        final manager = _OfflineWidgetManager(
          mealOverride: <String, dynamic>{
            'ymd': '20261221',
            'dishes': const <String>['보리밥', '미역국', '불고기'],
            'calories': '710 Kcal',
            'origin': 'neis',
            'fromCache': true,
            'updatedAt': DateTime(2026, 12, 21, 8, 45).toIso8601String(),
          },
        );
        addTearDown(manager.dispose);
        manager.connectivity.setStatusForTest(BodockConnectivityStatus.offline);

        const item = LauncherItem(
          id: 99,
          title: 'EatDock · 오늘 급식',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          spanX: 4,
          spanY: 4,
          url: 'widget://bodock_meal_today',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 260,
                child: WebWidgetCard(
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  manager: manager,
                  now: DateTime(2026, 12, 21, 9, 0),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('보리밥'), findsOneWidget);
        expect(find.text('캐시 데이터 · 08:45 기준'), findsOneWidget);

        // Now clear meal cache while offline -> must NOT show hardcoded '현미밥',
        // must show offline no-cache message + retry button.
        manager.mealOverride = null;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 260,
                child: WebWidgetCard(
                  key: const ValueKey('offline_empty_meal'),
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  manager: manager,
                  now: DateTime(2026, 12, 21, 9, 0),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('현미밥'), findsNothing);
        expect(
          find.text(BodockConnectivityService.offlineNoCacheLabel),
          findsOneWidget,
        );
        var retryTapped = false;
        expect(
          find.byKey(const Key('bodock_widget_offline_retry_button')),
          findsOneWidget,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 260,
                child: WebWidgetCard(
                  key: const ValueKey('offline_empty_meal_retry'),
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  onRefresh: () => retryTapped = true,
                  manager: manager,
                  now: DateTime(2026, 12, 21, 9, 0),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('bodock_widget_offline_retry_button')),
        );
        await tester.pump();
        expect(retryTapped, isTrue);
      },
    );

    test('guards corrupt preset JSON and retains store hotseat when 0 optional modules installed', () {
      final corrupt = ClassroomRoutinePreset.fromJson(<String, dynamic>{
        'id': 'corrupt_1',
        'name': '손상 프리셋',
        'countX': 0,
        'countY': -3,
        'screenOrder': ['bad', null],
        'items': const [],
        'hotseat': const [],
      });
      expect(corrupt.countX, greaterThanOrEqualTo(1));
      expect(corrupt.countY, greaterThanOrEqualTo(1));
      expect(corrupt.screenOrder, equals(const [0]));

      final groupPreset = ClassroomRoutinePreset.builtInPresets
          .firstWhere((p) => p.id == 'routine_group');
      final plan = groupPreset.resolveForGrid(
        targetCountX: 15,
        targetCountY: 9,
        hasVerticalHotseat: false,
        hotseatCount: 6,
        installedModuleIds: const <String>{},
        isTeacherMode: false,
      );
      final hotseat = (plan.restoreMap['hotseat'] as List).cast<Map>();
      expect(
        hotseat.any((h) => h['url'] == 'bodock://store'),
        isTrue,
      );
    });
  });
}
