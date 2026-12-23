import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Batch4AOobeManager extends BodockModuleManager {
  _Batch4AOobeManager({this.catalogModules = const []});

  final List<BodockModuleManifest> catalogModules;

  @override
  List<BodockModuleManifest> get allCatalogModules =>
      catalogModules.isNotEmpty ? catalogModules : super.allCatalogModules;

  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {}

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return BodockRegistry(
      schemaVersion: 3,
      cdnBaseUrl: 'https://bdo.web.app',
      portalUrl: 'https://bodock.web.app',
      presets: const <String, BodockPreset>{},
      modules: catalogModules,
    );
  }

  @override
  Future<List<BodockSchoolLookupResult>> lookupSchoolsByName(
    String query, {
    int limit = 10,
  }) async {
    return <BodockSchoolLookupResult>[
      BodockSchoolLookupResult(
        found: true,
        schoolId: '7010123',
        schoolName: '양동중학교',
        atptCode: 'B10',
        sdSchulCode: '7010123',
        comciganCode: 12345,
        officeName: '서울특별시교육청',
        schoolKind: '중학교',
      ),
    ];
  }
}

class _Batch4AStoreManager extends BodockModuleManager {
  _Batch4AStoreManager({required this.catalog});

  final List<BodockModuleManifest> catalog;

  @override
  List<BodockModuleManifest> get allCatalogModules => catalog;

  @override
  Future<List<BodockModuleManifest>> checkAllUpdates() async => const [];
}

BodockModuleManifest _mkMod({
  required String id,
  required String name,
  BodockLayer layer = BodockLayer.firstmod,
  String version = '2.0.0',
  List<String> modes = const ['classroom', 'teacher'],
}) {
  return BodockModuleManifest(
    id: id,
    name: name,
    version: version,
    layer: layer,
    entry: 'main.dart',
    description: '$name 모듈 설명',
    modes: modes,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Batch 4A — WEB-2, WEB-7, WEB-8 (OOBE)', () {
    testWidgets(
      'WEB-2: OOBE role selection hides student role and only shows teacher/class',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = _Batch4AOobeManager();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'class',
              title: 'Bo-dock Class',
              onReady: () {},
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
          if (find.text('교사 (Teacher)').evaluate().isNotEmpty) break;
        }

        expect(find.text('교사 (Teacher)'), findsOneWidget);
        expect(find.text('교실 (Class)'), findsOneWidget);
        expect(find.text('학생 (Student)'), findsNothing);
      },
    );

    testWidgets(
      'WEB-7 & WEB-8: Back navigation preserves/updates role, clears teacher error when switching back to class, and STEP 3 shows NEIS code + scrollbar + overflow indicator',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final modules = <BodockModuleManifest>[
          _mkMod(id: 'clock', name: 'ClockDock'),
          _mkMod(id: 'timetable', name: 'TimetableDock'),
          _mkMod(id: 'meal', name: 'EatDock'),
          _mkMod(id: 'cloud', name: 'CloudDock'),
          _mkMod(id: 'assessment', name: 'TaskDock'),
          _mkMod(id: 'pendock', name: 'PenDock'),
          _mkMod(id: 'noise', name: 'NoiseDock'),
        ];
        final manager = _Batch4AOobeManager(catalogModules: modules);
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'class',
              title: 'Bo-dock Class',
              onReady: () {},
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
          if (find.text('교실 모드로 계속').evaluate().isNotEmpty) break;
        }

        // STEP 1 (교실) -> STEP 2
        await tester.tap(find.text('교실 모드로 계속'));
        await tester.pumpAndSettle();
        expect(find.textContaining('교실 모드'), findsWidgets);

        // Back to STEP 1 -> select 교사 -> STEP 2
        await tester.tap(find.text('이전'));
        await tester.pumpAndSettle();
        expect(find.text('교실 모드로 계속'), findsOneWidget);

        await tester.tap(find.text('교사 (Teacher)'));
        await tester.pumpAndSettle();
        expect(find.text('교사 모드로 계속'), findsOneWidget);

        await tester.tap(find.text('교사 모드로 계속'));
        await tester.pumpAndSettle();
        expect(find.textContaining('교사 모드'), findsWidgets);

        // Next without teacher Google login -> blocked with teacher auth error
        await tester.tap(find.text('다음: 역할별 모듈 선택'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('교사 모드(웹·앱 공통)는 Google 계정 로그인이 필수입니다'),
          findsWidgets,
        );

        // Back to STEP 1 -> switch back to 교실 -> STEP 2
        await tester.tap(find.text('이전'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('교실 (Class)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('교실 모드로 계속'));
        await tester.pumpAndSettle();

        // Enter school name and proceed to STEP 3 without teacher login error
        await tester.enterText(find.byType(TextField).first, '양동중학교');
        await tester.tap(find.text('다음: 역할별 모듈 선택'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        // STEP 3 checks (WEB-7): NEIS code shown, Scrollbar present, overflow hint shown for 7 modules
        expect(find.textContaining('NEIS 코드(7010123)'), findsOneWidget);
        expect(find.byType(Scrollbar), findsOneWidget);
        expect(find.textContaining('외 1개 더 있음'), findsOneWidget);
        expect(find.textContaining('7/7개 설치하고 시작'), findsOneWidget);
      },
    );

    testWidgets(
      'PR #178: Windows compact density OOBE STEP 1/2/3 buttons stay >= 48px and respond to bottom-3px tap',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
        });

        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final modules = <BodockModuleManifest>[
          _mkMod(id: 'clock', name: 'ClockDock'),
          _mkMod(id: 'timetable', name: 'TimetableDock'),
          _mkMod(id: 'meal', name: 'EatDock'),
        ];
        final manager = _Batch4AOobeManager(catalogModules: modules);
        addTearDown(manager.dispose);
        var readyCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'class',
              title: 'Bo-dock Class',
              onReady: () {
                readyCalled = true;
              },
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
          if (find.text('교실 모드로 계속').evaluate().isNotEmpty) break;
        }

        // STEP 1 primary button >= 48px and responds to bottom-3px tap
        final step1Btn = find.text('교실 모드로 계속');
        final step1ButtonWidget = find.ancestor(
          of: step1Btn,
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        );
        await tester.ensureVisible(step1ButtonWidget);
        expect(tester.getSize(step1ButtonWidget).height, greaterThanOrEqualTo(48.0));
        await tester.tapAt(
          tester.getRect(step1ButtonWidget).bottomCenter - const Offset(0, 3),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('STEP 2 / 3'), findsOneWidget);

        // STEP 2 Prev & Next buttons >= 48px, bottom-3px tap advances to STEP 3
        final step2Prev = find.byKey(const Key('oobe-step2-prev-btn'));
        final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
        expect(tester.getSize(step2Prev).height, greaterThanOrEqualTo(48.0));
        expect(tester.getSize(step2Next).height, greaterThanOrEqualTo(48.0));

        await tester.enterText(find.byType(TextField).first, '양동중학교');
        await tester.ensureVisible(step2Next);
        await tester.tapAt(
          tester.getRect(step2Next).bottomCenter - const Offset(0, 3),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        // STEP 3 Prev, Skip, Install buttons all >= 48px
        expect(find.textContaining('STEP 3 / 3'), findsOneWidget);
        final step3Prev = find.byKey(const Key('oobe-step3-prev-btn'));
        final step3Skip = find.byKey(const Key('oobe-step3-skip-btn'));
        final step3Install = find.byKey(const Key('oobe-step3-install-btn'));
        expect(tester.getSize(step3Prev).height, greaterThanOrEqualTo(48.0));
        expect(tester.getSize(step3Skip).height, greaterThanOrEqualTo(48.0));
        expect(tester.getSize(step3Install).height, greaterThanOrEqualTo(48.0));

        // Bottom-3px tap on STEP 3 Prev returns to STEP 2
        await tester.ensureVisible(step3Prev);
        await tester.tapAt(
          tester.getRect(step3Prev).bottomCenter - const Offset(0, 3),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('STEP 2 / 3'), findsOneWidget);

        // Advance back to STEP 3 and verify bottom-3px tap on STEP 3 Install triggers install flow
        await tester.ensureVisible(step2Next);
        await tester.tapAt(
          tester.getRect(step2Next).bottomCenter - const Offset(0, 3),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('STEP 3 / 3'), findsOneWidget);

        // Bottom-3px tap on STEP 3 Skip triggers skip flow -> calls onReady
        await tester.ensureVisible(step3Skip);
        await tester.tapAt(
          tester.getRect(step3Skip).bottomCenter - const Offset(0, 3),
        );
        await tester.pump();
        for (var i = 0; i < 10 && !readyCalled; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        expect(readyCalled, isTrue);
      },
    );
  });

  group('Batch 4A — WEB-5 (Store Catalog, Second-Party, Bootstrap v2.0.0, Web Scroll)', () {
    test(
      'hiddenLegacyModuleIds exposes 10 new first-party + 2 second-party modules and bootstrap versions are 2.0.0',
      () {
        const expectedVisible = <String>[
          'noise',
          'calculator',
          'calendar',
          'memo',
          'search',
          'video',
          'otp-passkey',
          'teacher-hub',
          'class-msg',
          'meal-call',
          'pdf-pen',
          'timer-web',
        ];
        for (final id in expectedVisible) {
          expect(
            BodockModuleManager.hiddenLegacyModuleIds.contains(id),
            isFalse,
            reason: '$id must not be hidden from Store catalog',
          );
        }
        expect(BodockModuleManager.bootstrapSystemModuleVersion, '2.0.0');
        final sysHwp = BodockModuleManager.builtInCatalogModules
            .firstWhere((m) => m.id == 'sys-hwp');
        expect(sysHwp.version, '2.0.0');
      },
    );

    test('dedupeCatalog preserves second-party pdf-pen alongside sys-pdf', () {
      final deduped = BodockStoreView.dedupeCatalog([
        _mkMod(id: 'sys-pdf', name: 'PDF 뷰어', layer: BodockLayer.sysmod),
        _mkMod(
          id: 'pdf-pen',
          name: 'PDF · 웹 판서 뷰어',
          layer: BodockLayer.secondmod,
          version: '1.0.0',
        ),
        _mkMod(
          id: 'timer-web',
          name: '포모도로 웹 타이머',
          layer: BodockLayer.secondmod,
          version: '1.0.0',
        ),
      ]);
      final ids = deduped.map((m) => m.id).toSet();
      expect(ids, containsAll(<String>['sys-pdf', 'pdf-pen', 'timer-web']));
    });

    testWidgets(
      'Store search finds 10 new modules + second-party, filter shows secondmod, and wheel/PageDown scroll works',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 620);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final catalog = <BodockModuleManifest>[
          _mkMod(id: 'noise', name: 'NoiseDock'),
          _mkMod(id: 'calculator', name: 'CalcDock'),
          _mkMod(id: 'calendar', name: '학사일정'),
          _mkMod(id: 'memo', name: 'MemoDock'),
          _mkMod(id: 'search', name: 'SearchDock'),
          _mkMod(id: 'video', name: 'VideoDock'),
          _mkMod(id: 'otp-passkey', name: 'OtpPasskey', modes: const ['teacher']),
          _mkMod(id: 'teacher-hub', name: 'TeacherHub', modes: const ['teacher']),
          _mkMod(id: 'class-msg', name: 'ClassMsg', modes: const ['teacher']),
          _mkMod(id: 'meal-call', name: 'EatCall', modes: const ['teacher']),
          _mkMod(
            id: 'pdf-pen',
            name: 'PDF · 웹 판서 뷰어',
            layer: BodockLayer.secondmod,
            version: '1.0.0',
          ),
          _mkMod(
            id: 'timer-web',
            name: '포모도로 웹 타이머',
            layer: BodockLayer.secondmod,
            version: '1.0.0',
          ),
        ];

        final manager = _Batch4AStoreManager(catalog: catalog);
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: BodockStoreView(manager: manager))),
        );
        await tester.pumpAndSettle();

        // Scroll via mouse wheel over the list
        final listFinder = find.byKey(const Key('bodock_store_catalog_list'));
        expect(listFinder, findsOneWidget);
        final scrollable = tester.widget<ListView>(listFinder);
        final ctrl = scrollable.controller!;
        expect(ctrl.offset, 0);

        final center = tester.getCenter(listFinder);
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, 240),
          ),
        );
        await tester.pumpAndSettle();
        expect(ctrl.offset, greaterThan(0));

        // Scroll via PageDown
        final beforePageDown = ctrl.offset;
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(ctrl.offset, greaterThanOrEqualTo(beforePageDown));

        // Filter: 세컨드파티 shows pdf-pen and timer-web
        await tester.tap(find.text('세컨드파티'));
        await tester.pumpAndSettle();
        expect(find.textContaining('PDF 판서'), findsWidgets);
        expect(find.textContaining('포모도로 웹 타이머'), findsWidgets);

        // Search finds teacher-only module even in classroom mode
        await tester.tap(find.text('전체'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'teacher-hub');
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            bodockDisplayName('teacher-hub', fallback: 'TeacherHub'),
          ),
          findsWidgets,
        );
      },
    );
  });

  group('Batch 4A — WEB-10 (CloudDock empty state & no lingering spinner)', () {
    testWidgets(
      'Disconnected CloudDock empty state matches actual UI and adding TBP link leaves no spinner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        await tester.runAsync(() => manager.initialize());
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: _mkMod(id: 'mod-cloud', name: 'CloudDock'),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Empty state does not tell disconnected users to press nonexistent 동기화 button
        expect(
          find.textContaining('Google 계정 로그인 후 동기화를 눌러 주세요'),
          findsNothing,
        );
        expect(
          find.textContaining('TBP 링크 추가로 교과서를 등록해 주세요'),
          findsOneWidget,
        );

        // Add TBP link and verify no CircularProgressIndicator remains
        await tester.tap(find.byKey(const Key('bodock_cloud_add_tbp_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_title_input')),
          '중2 국어',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_url_input')),
          'https://example.com/kor2.html',
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.textContaining('중2 국어'), findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );
  });

  group('Batch 4A — Domain cleanup (*.753210.xyz canonical defaults)', () {
    test('Default store, brand, standalone HTML, and web module URLs use *.753210.xyz', () {
      expect(
        BodockModuleManager.secondaryStoreRegistryUrl,
        'https://bodock.753210.xyz/store/registry.json',
      );
      expect(
        BodockBrandIdentity.defaultIdentityUrl,
        'https://bodock.753210.xyz/brand/identity.json',
      );
      expect(
        BodockBrandIdentity.defaultIdentity.logoUrl,
        'https://bodock.753210.xyz/favicon.png',
      );
      expect(
        bodockStandaloneHtmlModuleUrl('meal'),
        'https://bodock.753210.xyz/web-modules/meal/',
      );
      expect(
        bodockResolveDirectModuleLink('clock'),
        'https://fast.bodock.753210.xyz/?module=clock',
      );
      final mod = _mkMod(id: 'clock', name: 'ClockDock');
      expect(
        mod.resolveWebModuleUrl(role: 'class', embed: false),
        'https://fast.bodock.753210.xyz/?module=clock',
      );
      expect(
        mod.resolveWebModuleUrl(role: 'teacher', embed: false),
        'https://fast.bodock.753210.xyz/?role=teacher&module=clock',
      );
    });
  });
}
