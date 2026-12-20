import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockNativeWindowLauncher.disposeForTest();
    debugDefaultTargetPlatformOverride = null;
  });

  tearDown(() {
    BodockNativeWindowLauncher.disposeForTest();
    debugDefaultTargetPlatformOverride = null;
  });

  BodockModuleManager createOfflineManager() {
    return BodockModuleManager(
      registryUrl: 'http://127.0.0.1:1/registry.json',
      fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
      sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
    );
  }

  group('Store openById unification, deduplication & Windows fallback', () {
    testWidgets(
      'Store "열기" button passes normalized ID resolved via manager.findModuleById',
      (tester) async {
        final manager = createOfflineManager();
        const installedClock = BodockModuleManifest(
          id: 'mod-clock',
          name: 'ClockDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: '실시간 시계',
          roles: ['class', 'teacher'],
        );
        manager.seedStoreStateForTest(
          registryModules: const [installedClock],
          installedModules: const [installedClock],
        );

        BodockModuleManifest? opened;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(
                manager: manager,
                onOpenModule: (mod) async {
                  opened = mod;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'clock');
        await tester.pumpAndSettle();

        final openBtn = find.byKey(const Key('bodock_store_open_mod-clock'));
        expect(openBtn, findsOneWidget);

        await tester.ensureVisible(openBtn);
        await tester.tap(openBtn);
        await tester.pumpAndSettle();

        expect(opened, isNotNull);
        expect(
          opened!.id,
          equals('clock'),
          reason: 'Store "열기" must normalize mod-clock -> clock',
        );
        expect(
          manager.findModuleById('clock')?.version,
          equals('2.0.0'),
          reason: 'manager.findModuleById must resolve normalized alias to installed manifest',
        );
      },
    );

    testWidgets(
      'Duplicate timetable (system + first) entries deduplicate to a single unambiguous card',
      (tester) async {
        final manager = createOfflineManager();
        const timetableSystem = BodockModuleManifest(
          id: 'timetable',
          name: '컴시간 시간표',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          tier: BodockTier.system,
          entry: 'logic.js',
          category: 'classroom',
          description: '시스템 시간표 서비스',
          roles: ['class', 'teacher'],
        );
        const timetableFirstSameId = BodockModuleManifest(
          id: 'timetable',
          name: 'TimetableDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          tier: BodockTier.first,
          entry: 'logic.js',
          category: 'classroom',
          description: '퍼스트파티 시간표',
          roles: ['class', 'teacher'],
        );
        const timetableLegacyFirst = BodockModuleManifest(
          id: 'mod-timetable',
          name: 'TimetableDock',
          version: '0.7.3.0',
          layer: BodockLayer.firstmod,
          tier: BodockTier.first,
          entry: 'logic.js',
          category: 'classroom',
          description: '레거시 시간표',
          roles: ['class', 'teacher'],
        );

        // Unit verification: deterministic precedence independent of list order.
        final dedupedA = BodockStoreView.dedupeCatalog(
          const [timetableFirstSameId, timetableSystem, timetableLegacyFirst],
          manager: manager,
        );
        final dedupedB = BodockStoreView.dedupeCatalog(
          const [timetableLegacyFirst, timetableSystem, timetableFirstSameId],
          manager: manager,
        );
        expect(dedupedA, hasLength(1));
        expect(dedupedB, hasLength(1));
        expect(dedupedA.single.layer, equals(BodockLayer.sysmod));
        expect(dedupedB.single.layer, equals(BodockLayer.sysmod));
        expect(dedupedA.single.id, equals('timetable'));

        // Installed preference: if firstmod is installed and sysmod is not, installed wins.
        final installedFirstManager = createOfflineManager();
        installedFirstManager.seedStoreStateForTest(
          installedModules: const [timetableFirstSameId],
        );
        final dedupedInstalled = BodockStoreView.dedupeCatalog(
          const [timetableSystem, timetableFirstSameId],
          manager: installedFirstManager,
        );
        expect(dedupedInstalled, hasLength(1));
        expect(dedupedInstalled.single.layer, equals(BodockLayer.firstmod));

        // Widget verification: Store renders only ONE timetable card when catalog has duplicates.
        manager.seedStoreStateForTest(
          registryModules: const [
            timetableSystem,
            timetableFirstSameId,
            timetableLegacyFirst,
          ],
          installedModules: const [timetableSystem],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(manager: manager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filter via search box to isolate timetable cards.
        await tester.enterText(find.byType(TextField), 'timetable');
        await tester.pumpAndSettle();

        expect(
          find.byType(Card),
          findsOneWidget,
          reason: 'Duplicate timetable (system + first) entries must render as a single card',
        );
      },
    );

    testWidgets(
      'Native window launch failure (launched == false) triggers in-app fallback window and SnackBar',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        BodockNativeWindowLauncher.executablePathOverride = 'C:\\bodock\\bodock_class.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          String executable,
          List<String> arguments, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          throw const ProcessException(
            'bodock_class.exe',
            <String>[],
            'Simulated native sub-window launch failure',
            5,
          );
        };

        final manager = createOfflineManager();
        const clockMod = BodockModuleManifest(
          id: 'mod-clock',
          name: 'ClockDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: '실시간 시계',
          roles: ['class', 'teacher'],
        );
        manager.seedStoreStateForTest(
          registryModules: const [clockMod],
          installedModules: const [clockMod],
        );

        var openStoreCalled = false;
        Future<bool>? launchFuture;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('trigger_open_by_id'),
                    onPressed: () {
                      launchFuture = BodockModuleLauncher.openById(
                        ctx,
                        manager,
                        'mod-clock',
                        onOpenStore: () => openStoreCalled = true,
                      );
                    },
                    child: const Text('열기'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('trigger_open_by_id')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(openStoreCalled, isFalse);
        expect(
          find.byType(BodockModuleWindow),
          findsOneWidget,
          reason: 'Failed native launch must fall back to in-app BodockModuleWindow',
        );
        expect(
          find.byType(SnackBar),
          findsOneWidget,
          reason: 'Failed native launch must display a user-visible fallback SnackBar',
        );
        expect(find.textContaining('인앱 창으로 열었습니다'), findsOneWidget);

        // Close fallback dialog so openById future completes cleanly.
        await tester.tap(find.byKey(const Key('bodock_integrated_close_button')));
        await tester.pumpAndSettle();

        expect(await launchFuture, isTrue);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'BodockModuleLauncher.openById returns false and shows SnackBar for unknown module ID',
      (tester) async {
        final manager = createOfflineManager();
        var storeOpened = false;
        bool? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  key: const Key('trigger_unknown_open'),
                  onPressed: () async {
                    result = await BodockModuleLauncher.openById(
                      ctx,
                      manager,
                      'nonexistent-module-xyz',
                      onOpenStore: () => storeOpened = true,
                    );
                  },
                  child: const Text('Unknown'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('trigger_unknown_open')));
        await tester.pumpAndSettle();

        expect(result, isFalse);
        expect(storeOpened, isTrue);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.textContaining('nonexistent-module-xyz'), findsOneWidget);
      },
    );
  });
}
