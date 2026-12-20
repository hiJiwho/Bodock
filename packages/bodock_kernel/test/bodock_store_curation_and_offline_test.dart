import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManifest _mod({
  required String id,
  required String name,
  String description = '',
  String category = 'tools',
  BodockLayer layer = BodockLayer.firstmod,
  bool hasWidget = false,
}) {
  return BodockModuleManifest.fromJson(<String, dynamic>{
    'id': id,
    'name': name,
    'version': '1.0.0',
    'layer': layer.name,
    'category': category,
    'description': description,
    'hasWidget': hasWidget,
    'roles': const <String>['classroom', 'teacher', 'student'],
    'modes': const <String>['classroom', 'teacher'],
  });
}

class _StoreTestManager extends BodockModuleManager {
  _StoreTestManager(this._catalog) : super() {
    seedStoreStateForTest(registryModules: _catalog);
  }

  final List<BodockModuleManifest> _catalog;

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return BodockRegistry(
      portalUrl: 'https://bodock.753210.xyz',
      cdnBaseUrl: 'https://bodock.web.app/store',
      presets: const <String, BodockPreset>{},
      modules: _catalog,
      schemaVersion: 3,
    );
  }



}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Track G-2: BodockStoreCuration tag matching, ranking & Codock guard', () {
    final sampleCatalog = <BodockModuleManifest>[
      _mod(
        id: 'timer-web',
        name: '포모도로 웹 타이머',
        description: 'HTML 기반 집중 타이머',
        layer: BodockLayer.secondmod,
      ),
      _mod(
        id: 'pomodoro-timer',
        name: '포모도로 교실 타이머',
        description: '집중과 휴식을 반복하는 교실 타이머',
        category: 'classroom',
        layer: BodockLayer.thirdmod,
        hasWidget: true,
      ),
      _mod(
        id: 'class-routine-timer',
        name: '수업 루틴 타이머',
        description: '도입·전개·정리 단계별 수업 타이머',
        category: 'classroom',
        layer: BodockLayer.thirdmod,
        hasWidget: true,
      ),
      _mod(
        id: 'clock',
        name: 'ClockDock',
        description: '디지털 시계, 교시 진행률, 스톱워치',
        layer: BodockLayer.firstmod,
        hasWidget: true,
      ),
      _mod(
        id: 'random',
        name: 'RandomDock · 랜덤 뽑기 & 모둠 편성',
        description: '발표자 뽑기, 주사위, 모둠 추첨',
        layer: BodockLayer.firstmod,
        hasWidget: true,
      ),
      _mod(
        id: 'team-scoreboard',
        name: '모둠 점수판 & 보상 보드',
        description: '모둠별 점수 집계 및 보상',
        category: 'classroom',
        layer: BodockLayer.thirdmod,
        hasWidget: true,
      ),
      _mod(
        id: 'noise',
        name: 'NoiseDock · 교실 소음 측정기',
        description: '실시간 데시벨 소음계',
        layer: BodockLayer.firstmod,
      ),
      _mod(
        id: 'meal',
        name: 'EatDock',
        description: 'NEIS 오늘의 급식과 알레르기 안내',
        layer: BodockLayer.firstmod,
        hasWidget: true,
      ),
      _mod(
        id: 'codock-builder',
        name: 'Codock Studio',
        description: 'Codock editor',
        layer: BodockLayer.thirdmod,
      ),
    ];

    test('matches purpose tags and excludes Codock strictly', () {
      final timerHits = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        query: '타이머',
      ).map((m) => m.id).toList();
      expect(
        timerHits,
        containsAll(<String>[
          'timer-web',
          'pomodoro-timer',
          'class-routine-timer',
          'clock',
        ]),
      );

      final pickerHits = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        query: '뽑기',
      ).map((m) => m.id).toList();
      expect(pickerHits, contains('random'));

      final allClean = BodockStoreCuration.filterAndRank(sampleCatalog);
      expect(allClean.any((m) => m.id.contains('codock')), isFalse);
    });

    test('ranks exact/prefix name match ahead of tag and description match', () {
      final ranked = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        query: '모둠',
      ).map((m) => m.id).toList();
      // '모둠 점수판 & 보상 보드' starts with '모둠' (prefix match 700)
      // while 'RandomDock · 랜덤 뽑기 & 모둠 편성' has substring match (500).
      expect(ranked.first, equals('team-scoreboard'));
      expect(ranked, contains('random'));

      final timerRanked = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        query: '타이머',
      ).map((m) => m.id).toList();
      // Modules with '타이머' in name rank ahead of 'clock' (tag/desc match only).
      expect(
        timerRanked.indexOf('pomodoro-timer'),
        lessThan(timerRanked.indexOf('clock')),
      );
      expect(
        timerRanked.indexOf('timer-web'),
        lessThan(timerRanked.indexOf('clock')),
      );
    });

    test('combines selectedTagId and query with AND semantics', () {
      final combined = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        selectedTagId: 'group',
        query: '뽑기',
      ).map((m) => m.id).toList();
      expect(combined, equals(<String>['random']));

      final empty = BodockStoreCuration.filterAndRank(
        sampleCatalog,
        selectedTagId: 'meal',
        query: '소음계',
      );
      expect(empty, isEmpty);
    });
  });

  group('Track G-2 & G-3: BodockStoreView widget & offline behavior', () {
    testWidgets(
      'renders purpose tags, filters cleanly, resets empty state, and shows/clears offline banner on 360px screen',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final manager = _StoreTestManager(<BodockModuleManifest>[
          _mod(
            id: 'pomodoro-timer',
            name: '포모도로 교실 타이머',
            description: '집중 타이머',
            layer: BodockLayer.thirdmod,
            hasWidget: true,
          ),
          _mod(
            id: 'random',
            name: 'RandomDock · 랜덤 뽑기',
            description: '발표자 랜덤 뽑기',
            layer: BodockLayer.firstmod,
            hasWidget: true,
          ),
          _mod(
            id: 'meal',
            name: 'EatDock',
            description: '오늘의 급식',
            layer: BodockLayer.firstmod,
            hasWidget: true,
          ),
        ]);
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BodockStoreView(manager: manager)),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('bodock_store_purpose_tags_row')), findsOneWidget);
        expect(find.byKey(const Key('bodock_store_result_count')), findsOneWidget);

        // Tap '타이머' purpose tag chip -> only pomodoro-timer remains.
        await tester.tap(find.byKey(const Key('bodock_store_tag_chip_timer')));
        await tester.pumpAndSettle();
        expect(find.textContaining('포모도로 교실 타이머'), findsWidgets);
        expect(find.textContaining('EatDock'), findsNothing);

        // Enter non-matching search query -> empty state + reset button.
        await tester.enterText(find.byType(TextField), '존재하지않는모듈XYZ');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_store_reset_filters_button')),
          findsOneWidget,
        );

        // Tap reset -> restores full catalog.
        await tester.tap(find.byKey(const Key('bodock_store_reset_filters_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('EatDock'), findsWidgets);

        // Toggle offline -> banner appears; recover online -> banner clears.
        manager.connectivity.setStatusForTest(BodockConnectivityStatus.offline);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('bodock_store_offline_banner')), findsOneWidget);
        expect(
          find.textContaining(BodockConnectivityService.offlineBannerLabel),
          findsOneWidget,
        );

        manager.connectivity.setStatusForTest(BodockConnectivityStatus.online);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('bodock_store_offline_banner')), findsNothing);
      },
    );
  });

  group('Track G-3: BodockConnectivityService unit tests', () {
    test('ignores 401/403 auth errors, flips offline after threshold, and fires recovery callback', () {
      var recoveredCount = 0;
      final svc = BodockConnectivityService(
        enablePeriodicProbe: false,
        failureThreshold: 2,
      );
      addTearDown(svc.dispose);
      svc.addOnRecoveredListener(() => recoveredCount++);

      // Auth errors must not mark offline.
      svc.reportFailure(source: 'rtdb', statusCode: 401);
      svc.reportFailure(source: 'rtdb', statusCode: 403);
      expect(svc.isOffline, isFalse);

      // Single transient network failure stays below threshold.
      svc.reportFailure(source: 'neis', error: 'SocketException');
      expect(svc.isOffline, isFalse);

      // Second consecutive network failure flips offline.
      svc.reportFailure(source: 'neis', error: 'TimeoutException');
      expect(svc.isOffline, isTrue);

      // Success recovers online and fires recovery callback once.
      svc.reportSuccess(source: 'neis');
      expect(svc.isOffline, isFalse);
      expect(svc.isOnline, isTrue);
      expect(recoveredCount, equals(1));
    });

    test('formats cache timestamp labels as HH:MM', () {
      final dt = DateTime(2026, 12, 21, 9, 5);
      expect(
        BodockConnectivityService.formatCacheLabel(dt),
        equals('캐시 데이터 · 09:05 기준'),
      );
      expect(
        BodockConnectivityService.formatCacheLabel(null),
        equals('캐시 데이터'),
      );
      final tsMs = DateTime(2026, 12, 21, 14, 30).millisecondsSinceEpoch;
      final extracted = BodockConnectivityService.extractCacheTimestamp(
        <String, dynamic>{'ts': tsMs},
      );
      expect(extracted, isNotNull);
      expect(
        BodockConnectivityService.formatCacheLabel(extracted),
        equals('캐시 데이터 · 14:30 기준'),
      );
    });

    test('avoids false-positive substring tags and excludes Codock variants', () {
      final timetableMod = BodockModuleManifest(
        id: 'timetable',
        name: '시간표',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        category: 'classroom',
        description: '교실 시간표 및 교사(teacher) 대시보드(dashboard) 열기(open)',
        entry: 'index.html',
      );
      final tagIds = BodockStoreCuration.tagsForModule(timetableMod)
          .map((t) => t.id)
          .toSet();
      expect(tagIds, contains('timetable'));
      expect(tagIds, isNot(contains('clock')));
      expect(tagIds, isNot(contains('meal')));
      expect(tagIds, isNot(contains('noise')));
      expect(tagIds, isNot(contains('board')));

      final codockVariant = BodockModuleManifest(
        id: 'editor-suite',
        name: '코독 문서 편집기',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        category: 'docs',
        description: 'Co-Dock 연동',
        entry: 'index.html',
      );
      expect(BodockStoreCuration.isExcludedCodockModule(codockVariant), isTrue);
    });
  });
}
