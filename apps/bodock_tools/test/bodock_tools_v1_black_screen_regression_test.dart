import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_tools/main.dart' as tools_app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _V1ToolsTestManager extends BodockModuleManager {
  _V1ToolsTestManager({List<BodockModuleManifest>? catalog})
      : _catalog = catalog ?? _build16TeacherModules();

  final List<BodockModuleManifest> _catalog;
  final List<String> installedIds = <String>[];

  static List<BodockModuleManifest> _build16TeacherModules() {
    return List<BodockModuleManifest>.generate(16, (index) {
      final num = index + 1;
      return BodockModuleManifest(
        id: 'mod-teacher-v1-$num',
        name: '교사 모듈 $num',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'main.js',
        tier: BodockTier.first,
        description: 'V-1 회귀 테스트용 교사 공식 모듈 $num',
        developer: 'Bo-dock',
        category: 'classroom',
        roles: const <String>['teacher'],
        permissions: const <String>[],
      );
    });
  }

  @override
  List<BodockModuleManifest> get allCatalogModules => _catalog;

  @override
  bool get hasAllRequiredSystemModules => true;

  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {}

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return BodockRegistry(
      portalUrl: 'https://bodock.753210.xyz',
      cdnBaseUrl: 'https://bdo.web.app',
      presets: const <String, BodockPreset>{},
      modules: _catalog,
    );
  }

  @override
  Future<BodockModuleManifest> installModule(
    BodockModuleManifest manifest, {
    bool skipIfInUse = false,
  }) async {
    installedIds.add(manifest.id);
    return manifest;
  }

  @override
  Future<int> silentSyncAndForceUpdateAll({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    return 0;
  }

  @override
  Future<void> ensureCloudSessionStarted() async {}

  @override
  Future<Map<String, dynamic>> fetchTeacherTimetable({
    String? teacherNameOverride,
    int offset = 0,
  }) async {
    return <String, dynamic>{
      'weekly': <String, List<Map<String, dynamic>>>{
        '1': <Map<String, dynamic>>[],
        '2': <Map<String, dynamic>>[],
        '3': <Map<String, dynamic>>[],
        '4': <Map<String, dynamic>>[],
        '5': <Map<String, dynamic>>[],
      },
      'today': <Map<String, dynamic>>[],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'V-1: OOBE STEP 2 school skip -> STEP 3 16/16 install -> BodockToolsHome desktop (1280x720) renders without layout crash or black screen',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = _V1ToolsTestManager();
      addTearDown(manager.dispose);

      await tester.runAsync(
        () => manager.saveOobeProfile(
          role: 'teacher',
          schoolId: '',
          schoolName: '',
          teacherEmail: 'teacher@school.kr',
          teacherName: '김교사',
        ),
      );

      var readyTriggered = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: StatefulBuilder(
            builder: (context, setState) {
              if (!readyTriggered) {
                return BodockOobeFallback(
                  manager: manager,
                  presetId: 'teacher',
                  title: 'Bo-dock Tools',
                  skipRemoteBootstrap: true,
                  onReady: () => setState(() => readyTriggered = true),
                );
              }
              return tools_app.BodockToolsHome(
                debugManager: manager,
                debugStartReady: true,
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // STEP 1 -> STEP 2
      final step1Next = find.text('교사 모드로 계속');
      expect(step1Next, findsOneWidget);
      await tester.ensureVisible(step1Next);
      await tester.tap(step1Next);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      // STEP 2 -> school empty -> skip button
      final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
      expect(step2Next, findsOneWidget);
      await tester.ensureVisible(step2Next);
      await tester.tap(step2Next);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final skipBtn = find.byKey(const Key('oobe-step2-skip-school-btn'));
      expect(skipBtn, findsOneWidget);
      await tester.ensureVisible(skipBtn);
      await tester.tap(skipBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      // STEP 3/3 shows friendly skipped label & 16/16 install CTA
      expect(find.textContaining('학교 미등록 (나중에 등록)'), findsOneWidget);
      expect(find.textContaining('NEIS 코드()'), findsNothing);
      final installBtn = find.byKey(const Key('oobe-step3-install-btn'));
      expect(installBtn, findsOneWidget);
      expect(find.textContaining('16/16'), findsWidgets);

      // Install 16/16 modules and enter desktop dashboard
      await tester.ensureVisible(installBtn);
      await tester.tap(installBtn);
      for (var i = 0; i < 12 && !readyTriggered; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(readyTriggered, isTrue);
      expect(manager.installedIds.length, 16);
      expect(manager.oobeCompleted, isTrue);
      expect(manager.schoolId, isEmpty);
      expect(tester.takeException(), isNull);

      // Dashboard chrome & empty-school badge rendered cleanly (no black screen)
      expect(find.text('Bo-dock Tools'), findsWidgets);
      expect(find.text('교사 대시보드'), findsWidgets);
      expect(find.textContaining('학교 미설정'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'V-1: Restart with saved empty-school OOBE profile renders maximized desktop (1920x1080) & compact desktop (800x720) without exception',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final writer = _V1ToolsTestManager();
      addTearDown(writer.dispose);
      await tester.runAsync(
        () => writer.saveOobeProfile(
          role: 'teacher',
          schoolId: '',
          schoolName: '',
          teacherEmail: 'teacher@school.kr',
          teacherName: '김교사',
        ),
      );

      final restarted = _V1ToolsTestManager();
      addTearDown(restarted.dispose);
      await tester.runAsync(() => restarted.loadLocalState());
      expect(restarted.oobeCompleted, isTrue);
      expect(restarted.schoolId, isEmpty);
      expect(restarted.schoolName, isEmpty);

      // Maximized Surface / Desktop viewport (extended NavigationRail)
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: bodockThemeData(),
          home: tools_app.BodockToolsHome(
            debugManager: restarted,
            debugStartReady: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(tester.takeException(), isNull);
      expect(find.text('Bo-dock Tools'), findsWidgets);
      expect(find.text('교사 대시보드'), findsWidgets);
      expect(find.text('모듈 허브'), findsWidgets);
      expect(find.text('스토어'), findsWidgets);
      expect(find.textContaining('학교 미설정'), findsWidgets);

      // Resize to narrow desktop (collapsed NavigationRail, 720 <= w < 1080)
      tester.view.physicalSize = const Size(800, 720);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull);

      // Resize to mobile (< 720)
      tester.view.physicalSize = const Size(480, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
