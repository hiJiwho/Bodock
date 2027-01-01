import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManager _createOfflineManager({
  String registryUrl = 'http://127.0.0.1:1/registry.json',
}) {
  return BodockModuleManager(
    registryUrl: registryUrl,
    fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
    sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Issue #1: CloudDock/DriveManager/FilesDock & duplicate versions', () {
    test('hiddenLegacyModuleIds hides DriveManager and FilesDock aliases', () {
      const legacyCloudAliases = [
        'drive-manager',
        'mod-drive-manager',
        'files',
        'mod-files',
        'filesdock',
        'mod-filesdock',
      ];
      for (final id in legacyCloudAliases) {
        expect(
          BodockModuleManager.hiddenLegacyModuleIds.contains(id),
          isTrue,
          reason: '$id must be hidden so only CloudDock is exposed',
        );
      }

      final manager = _createOfflineManager();
      const cloud = BodockModuleManifest(
        id: 'cloud',
        name: 'CloudDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '교실 클라우드 드라이브 및 파일 관리',
        roles: ['class', 'teacher'],
      );
      const driveManager = BodockModuleManifest(
        id: 'drive-manager',
        name: 'DriveManager · 교사용 드라이브',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'teacher',
        description: '교사용 드라이브',
        roles: ['class', 'teacher'],
      );
      const filesDock = BodockModuleManifest(
        id: 'mod-filesdock',
        name: 'FilesDock · 파일 탐색기',
        version: '0.7.3.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '파일 탐색기',
        roles: ['class', 'teacher'],
      );
      const filesCanonical = BodockModuleManifest(
        id: 'files',
        name: 'FilesDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '파일 탐색기',
        roles: ['class', 'teacher'],
      );

      manager.seedStoreStateForTest(
        registryModules: const [cloud, driveManager, filesDock, filesCanonical],
        installedModules: const [cloud, driveManager, filesDock, filesCanonical],
      );

      final catalogIds = manager.allCatalogModules.map((m) => m.id).toList();
      expect(catalogIds, contains('cloud'));
      expect(catalogIds, isNot(contains('drive-manager')));
      expect(catalogIds, isNot(contains('files')));
      expect(catalogIds, isNot(contains('mod-filesdock')));

      final installedIds =
          manager.installedAppsForCurrentRole.map((m) => m.id).toList();
      expect(installedIds, equals(['cloud']));

      final deduped = BodockStoreView.dedupeCatalog(
        const [cloud, driveManager, filesDock, filesCanonical],
        manager: manager,
      );
      expect(deduped.map((m) => m.id).toList(), equals(['cloud']));
    });

    test('registry.json and store/registry.json preserve 38-module store mirror with pending oobe',
        () {
      const officialMirrorIds = [
        'class-routine-timer',
        'drive-manager',
        'files',
        'pdf-pen',
        'pomodoro-timer',
        'timer-web',
      ];
      String? firstRaw;
      for (final rel in [
        '../../hosting/bodock/registry.json',
        '../../hosting/bodock/store/registry.json',
      ]) {
        final file = File(rel);
        expect(file.existsSync(), isTrue, reason: '$rel should exist');
        final raw = file.readAsStringSync();
        firstRaw ??= raw;
        expect(raw, equals(firstRaw), reason: 'root and store mirror must match');
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final modules = (data['modules'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final idList = modules.map((m) => m['id'].toString()).toList();
        final ids = idList.toSet();
        expect(idList.length, equals(38));
        expect(ids.length, equals(38));
        expect(ids, contains('cloud'));
        for (final id in officialMirrorIds) {
          expect(ids, contains(id));
        }
        final oobe = modules.firstWhere((m) => m['id'] == 'oobe');
        expect(oobe['pending'], isTrue);
        expect(oobe['url'], equals(''));
      }
    });

    test(
        'allCatalogModules and dedupeCatalog merge mod-clock 0.7.3.0 & clock 2.0.0 into single 2.0.0 entry',
        () {
      final manager = _createOfflineManager();
      const legacyClock = BodockModuleManifest(
        id: 'mod-clock',
        name: 'ClockDock',
        version: '0.7.3.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '시계 모듈',
        roles: ['class', 'teacher'],
      );
      const v2Clock = BodockModuleManifest(
        id: 'clock',
        name: 'ClockDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '시계 모듈',
        roles: ['class', 'teacher'],
      );

      manager.seedStoreStateForTest(
        registryModules: const [v2Clock],
        installedModules: const [legacyClock],
      );

      final clockEntries = manager.allCatalogModules
          .where((m) => BodockModuleIds.canonicalize(m.id) == 'clock')
          .toList();
      expect(clockEntries, hasLength(1));
      expect(clockEntries.single.id, equals('clock'));
      expect(clockEntries.single.version, equals('2.0.0'));

      final deduped = BodockStoreView.dedupeCatalog(
        const [legacyClock, v2Clock],
        manager: manager,
      );
      expect(deduped, hasLength(1));
      expect(deduped.single.version, equals('2.0.0'));
    });

    testWidgets(
        'Store card shows concise update button and never flags downgrade v2.0.0 -> v0.7.3.0',
        (tester) async {
      // Case A: Installed 0.7.3.0, Remote 2.0.0 -> single upgrade card, concise '업데이트' button
      final upgradeManager = _createOfflineManager();
      const legacyClock = BodockModuleManifest(
        id: 'mod-clock',
        name: 'ClockDock',
        version: '0.7.3.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '시계 모듈',
        roles: ['class', 'teacher'],
      );
      const v2Clock = BodockModuleManifest(
        id: 'clock',
        name: 'ClockDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'classroom',
        description: '시계 모듈',
        roles: ['class', 'teacher'],
      );
      upgradeManager.seedStoreStateForTest(
        registryModules: const [v2Clock, legacyClock],
        installedModules: const [legacyClock],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BodockStoreView(manager: upgradeManager)),
        ),
      );
      await tester.pumpAndSettle();

      final upgradeScrollable = find.descendant(
        of: find.byKey(const Key('bodock_store_catalog_list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('ClockDock  (v0.7.3.0 → v2.0.0)'),
        200,
        scrollable: upgradeScrollable.first,
      );
      await tester.pumpAndSettle();

      expect(find.text('ClockDock  (v0.7.3.0 → v2.0.0)'), findsOneWidget);
      expect(find.text('업데이트'), findsOneWidget);
      expect(find.text('업데이트 (v0.7.3.0 → v2.0.0)'), findsNothing);

      // Case B: Installed 2.0.0, Remote 0.7.3.0 -> NO downgrade badge or update button
      final downgradeManager = _createOfflineManager();
      downgradeManager.seedStoreStateForTest(
        registryModules: const [legacyClock],
        installedModules: const [v2Clock],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BodockStoreView(manager: downgradeManager)),
        ),
      );
      await tester.pumpAndSettle();

      final downgradeScrollable = find.descendant(
        of: find.byKey(const Key('bodock_store_catalog_list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('ClockDock  (v2.0.0)'),
        200,
        scrollable: downgradeScrollable.first,
      );
      await tester.pumpAndSettle();

      expect(find.text('ClockDock  (v2.0.0)'), findsOneWidget);
      expect(find.textContaining('v2.0.0 → v0.7.3.0'), findsNothing);
      expect(find.text('업데이트'), findsNothing);
    });
  });

  group('Issue #2: Korean localization of system module names', () {
    test('BodockPluginBrand system modules have Korean displayNames', () {
      final hangul = RegExp(r'[가-힣]');
      const systemBrandIds = [
        'sys-tbp',
        'sys-ppt-overlay',
        'sys-hwp',
        'second-layer',
        'sys-auth',
        'sys-rtdb',
        'sys-drive',
        'sys-neis',
        'sys-school',
      ];
      for (final id in systemBrandIds) {
        final brand = BodockPluginBrand.registry[id];
        expect(brand, isNotNull, reason: 'Brand $id missing');
        expect(
          hangul.hasMatch(brand!.displayName),
          isTrue,
          reason: '$id displayName "${brand.displayName}" should be in Korean',
        );
      }
    });

    test('registry.json system-tier module names are localized to Korean', () {
      final hangul = RegExp(r'[가-힣]');
      final file = File('../../hosting/bodock/registry.json');
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final modules =
          (data['modules'] as List<dynamic>).cast<Map<String, dynamic>>();
      final sysMods = modules.where((m) => m['tier'] == 'system').toList();
      expect(sysMods, isNotEmpty);
      for (final m in sysMods) {
        expect(
          hangul.hasMatch(m['name'].toString()),
          isTrue,
          reason: 'System module ${m['id']} name "${m['name']}" must be Korean',
        );
      }
    });
  });

  group('Issue #3: OOBE STEP n / 3 progress and deduplicated module counts', () {
    testWidgets(
        'OOBE shows dynamic STEP n / 3 and deduplicates canonical + role-filtered modules',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await tester.runAsync(() => HttpServer.bind(InternetAddress.loopbackIPv4, 0));
      addTearDown(() => tester.runAsync(() => server!.close(force: true)));

      final sysModList = [
        for (final sysId in BodockModuleManager.requiredSystemModuleIds)
          BodockModuleManifest(
            id: sysId,
            name: sysId,
            version: '2.0.0',
            layer: BodockLayer.sysmod,
            tier: BodockTier.system,
            entry: 'logic.js',
            category: 'system',
            description: '시스템 모듈',
          ).toJson(),
      ];
      final storeModList = [
        {
          'id': 'clock',
          'name': 'ClockDock',
          'tier': 'first',
          'version': '2.0.0',
          'modes': ['classroom', 'teacher'],
          'description': '실시간 시계',
        },
        {
          'id': 'timetable',
          'name': 'TimetableDock',
          'tier': 'first',
          'version': '2.0.0',
          'modes': ['classroom', 'teacher'],
          'description': '학급 시간표',
        },
        {
          'id': 'teacher-hub',
          'name': '교사 통합 허브',
          'tier': 'first',
          'version': '2.0.0',
          'modes': ['teacher'],
          'description': '교사 전용 통합 도구',
        },
        {
          'id': 'drive-manager',
          'name': 'DriveManager',
          'tier': 'first',
          'version': '2.0.0',
          'modes': ['teacher'],
          'description': '레거시 드라이브',
        },
      ];

      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path.contains('sysmod')) {
          req.response.write(jsonEncode({'modules': sysModList}));
        } else {
          req.response.write(jsonEncode({'schemaVersion': 3, 'modules': storeModList}));
        }
        await req.response.close();
      });

      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': jsonEncode(sysModList),
        'bodock_oobe_profile_v1': jsonEncode({
          'role': 'class',
          'oobeCompleted': false,
          'schoolId': 'test-school',
          'schoolName': '테스트학교',
          'atptCode': 'B10',
          'sdSchulCode': '7010001',
        }),
      });

      final baseUrl = 'http://127.0.0.1:${server.port}';
      final manager = BodockModuleManager(
        registryUrl: '$baseUrl/registry.json',
        fallbackRegistryUrl: '$baseUrl/registry.json',
        sysmodRegistryUrl: '$baseUrl/sysmod.json',
      );
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: BodockOobeFallback(
            manager: manager,
            presetId: 'class',
            title: 'Bodock Class',
            onReady: () {},
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('Bodock 초기 설정 · STEP 1 / 3').evaluate().isNotEmpty) {
          break;
        }
      }

      // Restore test HTTP overrides once local sysmod/store registries are loaded.
      HttpOverrides.global = prevOverrides;

      // STEP 1 / 3: Role selection
      expect(find.text('Bodock 초기 설정 · STEP 1 / 3'), findsOneWidget);

      // Advance to STEP 2 / 3: School registration
      await tester.tap(find.textContaining('모드로 계속'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Bodock 초기 설정 · STEP 2 / 3'), findsOneWidget);

      await tester.ensureVisible(find.text('다음: 역할별 모듈 선택'));
      await tester.tap(find.text('다음: 역할별 모듈 선택'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Bodock 초기 설정 · STEP 3 / 3'), findsOneWidget);
      // Teacher-only module must NOT appear in classroom OOBE
      expect(find.textContaining('교사 통합 허브'), findsNothing);
      // Legacy DriveManager must NOT appear
      expect(find.textContaining('DriveManager'), findsNothing);
      // ClockDock must appear only once (no mod-clock duplicate)
      expect(find.textContaining('ClockDock'), findsOneWidget);
      // CTA uses clear count wording without raw (16/16) duplication
      expect(find.textContaining('개 설치하고 시작'), findsOneWidget);
      expect(find.textContaining('(16/16)'), findsNothing);
      // Drain background refreshSchoolWidgets timers cleanly
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 20));
      }
    });
  });

  group('Issue #4: modes vs roles filtering for classroom launcher/drawer', () {
    test('fromJson derives roles from modes when roles is omitted (v3 schema)',
        () {
      final teacherOnly = BodockModuleManifest.fromJson({
        'id': 'teacher-hub',
        'name': '교사 통합 허브',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['teacher'],
      });
      expect(teacherOnly.roles, equals(['teacher']));
      expect(teacherOnly.supportsRole('class'), isFalse);
      expect(teacherOnly.supportsRole('classroom'), isFalse);
      expect(teacherOnly.supportsRole('student'), isFalse);
      expect(teacherOnly.supportsRole('teacher'), isTrue);

      final studentOnly = BodockModuleManifest.fromJson({
        'id': 'student-planner',
        'name': '학생 플래너',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['student'],
      });
      expect(studentOnly.roles, equals(['student']));
      expect(studentOnly.supportsRole('class'), isFalse);
      expect(studentOnly.supportsRole('teacher'), isFalse);
      expect(studentOnly.supportsRole('student'), isTrue);

      final classroomAndTeacher = BodockModuleManifest.fromJson({
        'id': 'clock',
        'name': 'ClockDock',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['classroom', 'teacher'],
      });
      expect(classroomAndTeacher.supportsRole('class'), isTrue);
      expect(classroomAndTeacher.supportsRole('teacher'), isTrue);
      expect(classroomAndTeacher.supportsRole('student'), isFalse);
    });

    test(
        'direct constructor with teacher-only modes blocks classroom role even with default roles',
        () {
      const teacherOnly = BodockModuleManifest(
        id: 'meal-call',
        name: '급식 호출',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        entry: 'logic.js',
        category: 'teacher',
        description: '교사 전용 급식 호출',
        modes: ['teacher'],
      );
      expect(teacherOnly.supportsRole('class'), isFalse);
      expect(teacherOnly.supportsMode('classroom'), isFalse);
      expect(teacherOnly.supportsRole('teacher'), isTrue);
    });

    test(
        'installedAppsForCurrentRole excludes teacher-only and student-only modules in class role',
        () {
      final manager = _createOfflineManager();
      final teacherOnly = BodockModuleManifest.fromJson({
        'id': 'class-msg',
        'name': '교실 쪽지',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['teacher'],
      });
      final studentOnly = BodockModuleManifest.fromJson({
        'id': 'study-notes',
        'name': '학생 노트',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['student'],
      });
      final shared = BodockModuleManifest.fromJson({
        'id': 'clock',
        'name': 'ClockDock',
        'tier': 'first',
        'version': '2.0.0',
        'modes': ['classroom', 'teacher'],
      });

      manager.seedStoreStateForTest(
        installedModules: [teacherOnly, studentOnly, shared],
      );

      final classApps =
          manager.installedAppsForCurrentRole.map((m) => m.id).toList();
      expect(classApps, equals(['clock']));
    });
  });

  group('Store mirror registry URL integrity', () {
    const rawPrefix =
        'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/';
    const brokenMirrorFragment = 'bodock.753210.xyz' '/store';

    test(
        'both registry.json mirrors use raw GitHub URLs and never reference broken mirror path',
        () {
      const paths = [
        '../../hosting/bodock/registry.json',
        '../../hosting/bodock/store/registry.json',
      ];
      final rawContents = <String>[];

      for (final rel in paths) {
        final file = File(rel);
        expect(file.existsSync(), isTrue, reason: '$rel should exist');
        final content = file.readAsStringSync();
        rawContents.add(content);

        final data = jsonDecode(content) as Map<String, dynamic>;
        final bootstrapUrl = data['bootstrapUrl']?.toString() ?? '';
        expect(
          bootstrapUrl,
          isNot(contains(brokenMirrorFragment)),
          reason: '$rel bootstrapUrl must not point to broken mirror',
        );
        expect(
          bootstrapUrl,
          startsWith(rawPrefix),
          reason: '$rel bootstrapUrl must start with $rawPrefix',
        );

        final modules = (data['modules'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(modules, isNotEmpty, reason: '$rel must contain modules');
        for (final mod in modules) {
          final id = mod['id']?.toString() ?? '<unknown>';
          final url = mod['url']?.toString() ?? '';
          final isPendingNative = mod['pending'] == true && id == 'oobe';
          expect(
            url,
            isNot(contains(brokenMirrorFragment)),
            reason: '$rel module "$id" url must not point to broken mirror',
          );
          if (isPendingNative) {
            expect(
              url,
              isEmpty,
              reason: '$rel Flutter-native pending module "$id" should not point to a 404 sysmod archive',
            );
          } else {
            expect(
              url,
              startsWith(rawPrefix),
              reason: '$rel module "$id" url must start with $rawPrefix',
            );
          }
        }
      }

      expect(
        rawContents[0],
        equals(rawContents[1]),
        reason: 'hosting/bodock/registry.json and hosting/bodock/store/registry.json must be identical',
      );
    });
  });

  group('Defect #3: DriveManager variants hidden while preserving install/routing', () {
    test(
      'all DriveManager ID variants are hidden from catalog/installedAppsForCurrentRole while CloudDock stays visible and install/lookup remain intact',
      () {
        final manager = _createOfflineManager();
        const cloud = BodockModuleManifest(
          id: 'cloud',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          tier: BodockTier.first,
          entry: 'logic.js',
          category: 'classroom',
          description: '교실 클라우드 드라이브 및 파일 관리',
          roles: ['class', 'teacher'],
        );

        const variantIds = <String>[
          'drive-manager',
          'mod-drive-manager',
          'drivemanager',
          'mod-drivemanager',
          'drive_manager',
          'mod_drive_manager',
          'DriveManager',
          'DRIVE-MANAGER',
          ' drive-manager ',
        ];

        final legacyManifests = [
          for (final id in variantIds)
            BodockModuleManifest(
              id: id,
              name: 'DriveManager',
              version: '2.0.0',
              layer: BodockLayer.firstmod,
              tier: BodockTier.first,
              entry: 'logic.js',
              category: 'teacher',
              description: '교사용 드라이브',
              roles: ['class', 'teacher'],
            ),
        ];

        manager.seedStoreStateForTest(
          registryModules: [cloud, ...legacyManifests],
          installedModules: [cloud, ...legacyManifests],
        );

        final catalogIds = manager.allCatalogModules.map((m) => m.id).toSet();
        final visibleInstalledIds =
            manager.installedAppsForCurrentRole.map((m) => m.id).toList();
        final storeDedupedIds = BodockStoreView.dedupeCatalog(
          [cloud, ...legacyManifests],
          manager: manager,
        ).map((m) => m.id).toList();

        expect(catalogIds, contains('cloud'));
        expect(visibleInstalledIds, equals(['cloud']));
        expect(storeDedupedIds, equals(['cloud']));
        for (final id in variantIds) {
          expect(catalogIds, isNot(contains(id)));
          expect(BodockModuleManager.isHiddenModuleId(id), isTrue);
        }

        // Installation record and lookup/routing remain intact.
        final rawInstalledIds = manager.installedModules.map((m) => m.id).toSet();
        expect(rawInstalledIds, contains('cloud'));
        for (final id in variantIds) {
          expect(rawInstalledIds, contains(id));
          expect(manager.findModuleById(id), isNotNull);
        }
        expect(BodockModuleIds.canonicalize('drive-manager'), 'cloud');
        expect(BodockModuleIds.canonicalize('drivemanager'), 'cloud');
        expect(BodockModuleIds.canonicalize('mod-drivemanager'), 'cloud');
        expect(BodockModuleIds.canonicalize('drive_manager'), 'cloud');
      },
    );
  });
}
