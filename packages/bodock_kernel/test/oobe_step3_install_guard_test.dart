import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManifest _mkMod({required String id, required String name}) {
  return BodockModuleManifest(
    id: id,
    name: name,
    version: '2.0.0',
    layer: BodockLayer.firstmod,
    entry: 'main.dart',
    description: '$name 모듈 설명',
    modes: const ['classroom', 'teacher'],
  );
}

class _SpyOobeModuleManager extends BodockModuleManager {
  _SpyOobeModuleManager({
    required this.catalogModules,
    this.failOnModuleId,
    this.installGate,
  });

  final List<BodockModuleManifest> catalogModules;
  final String? failOnModuleId;
  final Completer<void>? installGate;
  final List<String> installedOrder = <String>[];

  @override
  List<BodockModuleManifest> get allCatalogModules => catalogModules;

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
      const BodockSchoolLookupResult(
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

  @override
  Future<BodockModuleManifest> installModule(
    BodockModuleManifest module, {
    bool skipIfInUse = false,
  }) async {
    installedOrder.add(module.id);
    if (installGate != null && !installGate!.isCompleted) {
      await installGate!.future;
    }
    if (failOnModuleId != null && module.id == failOnModuleId) {
      throw StateError('checksum mismatch for ${module.id}');
    }
    return module;
  }
}

void main() {
  Future<void> advanceToStep3(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      if (find.text('교실 모드로 계속').evaluate().isNotEmpty) break;
    }
    final step1Btn = find.text('교실 모드로 계속');
    final step1ButtonWidget = find.ancestor(
      of: step1Btn,
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    await tester.ensureVisible(step1ButtonWidget);
    await tester.tap(step1ButtonWidget);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '양동중학교');
    final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
    await tester.ensureVisible(step2Next);
    await tester.tap(step2Next);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('STEP 3 / 3'), findsOneWidget);
  }

  testWidgets('double-tapping oobe-step3-install-btn runs installModule once per target', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final modules = <BodockModuleManifest>[
      _mkMod(id: 'clock', name: 'ClockDock'),
      _mkMod(id: 'timetable', name: 'TimetableDock'),
      _mkMod(id: 'meal', name: 'EatDock'),
    ];
    final gate = Completer<void>();
    final mgr = _SpyOobeModuleManager(
      catalogModules: modules,
      installGate: gate,
    );
    addTearDown(mgr.dispose);
    var readyCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: BodockOobeFallback(
          manager: mgr,
          presetId: 'class',
          title: 'Bo-dock',
          onReady: () => readyCalls++,
        ),
      ),
    );

    await advanceToStep3(tester);

    final installBtn = find.byKey(const Key('oobe-step3-install-btn'));
    await tester.ensureVisible(installBtn);

    // Tap twice rapidly before the first install finishes.
    await tester.tap(installBtn);
    await tester.tap(installBtn, warnIfMissed: false);
    await tester.pump();

    gate.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();

    expect(mgr.installedOrder.length, modules.length);
    expect(mgr.installedOrder.toSet().length, modules.length);
    expect(readyCalls, 1);
  });

  testWidgets('partial module install failure surfaces failed module name and error message', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final modules = <BodockModuleManifest>[
      _mkMod(id: 'clock', name: 'ClockDock'),
      _mkMod(id: 'meal', name: 'EatDock'),
    ];
    final mgr = _SpyOobeModuleManager(
      catalogModules: modules,
      failOnModuleId: 'meal',
    );
    addTearDown(mgr.dispose);
    var readyCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: BodockOobeFallback(
          manager: mgr,
          presetId: 'class',
          title: 'Bo-dock',
          onReady: () => readyCalls++,
        ),
      ),
    );

    await advanceToStep3(tester);

    final installBtn = find.byKey(const Key('oobe-step3-install-btn'));
    await tester.ensureVisible(installBtn);
    await tester.tap(installBtn);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();

    expect(readyCalls, 0);
    expect(find.textContaining('일부 모듈 설치에 실패했습니다'), findsOneWidget);
    expect(find.textContaining('EatDock'), findsWidgets);
    expect(find.textContaining('checksum mismatch for meal'), findsOneWidget);
  });
}
