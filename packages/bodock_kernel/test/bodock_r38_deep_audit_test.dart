@Timeout(Duration(seconds: 45))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ThrowingCatalogInstallManager extends BodockModuleManager {
  _ThrowingCatalogInstallManager(this.errorToThrow) : super();

  final Object errorToThrow;

  @override
  Future<BodockModuleManifest> installModule(
    BodockModuleManifest manifest, {
    bool skipIfInUse = false,
  }) async {
    throw errorToThrow;
  }
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R38-01: BodockModuleManager core services & _persistInstalled', () {
    test('concurrent loadLocalState + ensureCoreSystemServicesRegistered + third-party install loses no modules', () async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      late BodockModuleManifest installedUrlMod;
      await Future.wait<void>([
        manager.loadLocalState(),
        Future<void>.sync(() => manager.ensureCoreSystemServicesRegistered()),
        manager.installThirdPartyFromUrl('https://example.com/r38-app').then((m) {
          installedUrlMod = m;
        }),
      ]);

      // Wait a microtask turn for any chained unawaited persist to finish.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('bodock_installed_modules_v1');
      expect(raw, isNotNull);
      final persisted = BodockModuleManifest.decodeList(raw!);
      final ids = persisted.map((m) => m.id).toSet();

      expect(ids, contains(installedUrlMod.id));
      for (final coreId in const [
        'class-messaging',
        'files-core',
        'scheduler',
        'pen-tools',
        'tbp-viewer',
        'office-overlay',
        'timetable',
      ]) {
        expect(ids, contains(coreId), reason: 'Missing persisted core service $coreId');
      }
      manager.dispose();
    });

    test('loadLocalState preserves higher-version already-installed module in memory', () async {
      final oldTimetable = const BodockModuleManifest(
        id: 'timetable',
        name: '컴시간 시간표',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        entry: 'native',
        category: 'system',
      );
      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': BodockModuleManifest.encodeList([oldTimetable]),
      });

      final manager = BodockModuleManager();
      // Simulate an already-upgraded 2.5.0 module in memory.
      manager.seedStoreStateForTest(
        installedModules: [oldTimetable.copyWith(version: '2.5.0')],
      );

      await manager.loadLocalState();
      manager.ensureCoreSystemServicesRegistered();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(manager.getInstalled('timetable')?.version, '2.5.0');
      final prefs = await SharedPreferences.getInstance();
      final persisted = BodockModuleManifest.decodeList(
        prefs.getString('bodock_installed_modules_v1')!,
      );
      final persistedTt = persisted.firstWhere((m) => m.id == 'timetable');
      expect(persistedTt.version, '2.5.0');
      manager.dispose();
    });

    test('loadLocalStateForSubWindow seeds core services in memory without mutating global prefs', () async {
      final secondLayer = const BodockModuleManifest(
        id: 'second-layer',
        name: 'WebView Host',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        entry: 'native',
        category: 'system',
      );
      final initialEncoded = BodockModuleManifest.encodeList([secondLayer]);
      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': initialEncoded,
      });

      final manager = BodockModuleManager();
      await manager.loadLocalStateForSubWindow();

      expect(manager.getInstalled('timetable'), isNotNull);
      expect(manager.getInstalled('tbp-viewer'), isNotNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bodock_installed_modules_v1'), initialEncoded);
      manager.dispose();
    });

    test('restart with all 7 core services already installed emits 0 redundant notifications and keeps version stable', () async {
      final seeded = const [
        'class-messaging',
        'files-core',
        'scheduler',
        'pen-tools',
        'tbp-viewer',
        'office-overlay',
        'timetable',
      ]
          .map(
            (id) => BodockModuleManifest(
              id: id,
              name: id,
              version: '2.1.0',
              layer: BodockLayer.sysmod,
              entry: 'native',
              category: 'system',
            ),
          )
          .toList();
      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': BodockModuleManifest.encodeList(seeded),
      });

      final manager = BodockModuleManager();
      await manager.loadLocalState();

      var notifyCount = 0;
      manager.addListener(() => notifyCount++);
      final versionBefore = manager.installedModulesVersion;

      final added = manager.ensureCoreSystemServicesRegistered();
      expect(added, isFalse);
      expect(notifyCount, 0);
      expect(manager.installedModulesVersion, versionBefore);
      manager.dispose();
    });

    test('ensureCoreSystemServicesRegistered increments installedModulesVersion when seeding', () {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      final before = manager.installedModulesVersion;

      final added = manager.ensureCoreSystemServicesRegistered();
      expect(added, isTrue);
      expect(manager.installedModulesVersion, greaterThan(before));
      expect(manager.getInstalled('timetable'), isNotNull);
      manager.dispose();
    });
  });

  group('BDK-R38-03: Shared BDM install error diagnostics & third-party UI', () {
    test('diagnoseBdmInstallError classifies all 5 error categories and uses real UI labels', () {
      final plainCatalog = diagnoseBdmInstallError(
        const FormatException('평문 JSON 형식의 .web.BDM 패키지(timer)는 설치할 수 없습니다.'),
      );
      expect(plainCatalog.kind, BodockBdmErrorKind.plainJson);
      expect(plainCatalog.steps.join('\n'), contains('서드파티 설치'));
      expect(plainCatalog.steps.join('\n'), contains('서드파티 모듈 설치'));
      expect(plainCatalog.steps.join('\n'), contains('URL 설치'));
      expect(plainCatalog.steps.join('\n'), isNot(contains('외부 모듈 설치')));

      final plainDialog = diagnoseBdmInstallError(
        const FormatException('평문 JSON 형식의 .web.BDM 파일은 직접 설치할 수 없습니다.'),
        fromThirdPartyDialog: true,
      );
      expect(plainDialog.kind, BodockBdmErrorKind.plainJson);
      expect(plainDialog.steps.join('\n'), contains('[URL 설치]'));

      final zipDiag = diagnoseBdmInstallError(
        const FormatException('Invalid ZIP archive: EOCD not found or trailing data present'),
      );
      expect(zipDiag.kind, BodockBdmErrorKind.invalidZip);

      final bdecDiag = diagnoseBdmInstallError(
        const FormatException('암호화된 BDEC(.BDM) 패키지는 서드파티 아카이브로 직접 열 수 없습니다.'),
      );
      expect(bdecDiag.kind, BodockBdmErrorKind.bdecHeader);
      expect(bdecDiag.steps.join('\n'), contains('Bodock 스토어'));

      final shaDiag = diagnoseBdmInstallError(StateError('SHA-256 mismatch'));
      expect(shaDiag.kind, BodockBdmErrorKind.shaMismatch);

      final httpDiag = diagnoseBdmInstallError(
        const HttpException('패키지 다운로드 실패 (HTTP 404)'),
      );
      expect(httpDiag.kind, BodockBdmErrorKind.networkOrHttp);
    });

    testWidgets('third-party dialog renders diagnostic card for BOM plain JSON .web.BDM file picker', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      final bomPlainJson = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('{"id":"timer-web","name":"Timer","html":"<h1>Hi</h1>"}'),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onPickLocalFile: () async => BodockPickedFile(
                name: 'timer-web.web.BDM',
                bytes: bomPlainJson,
              ),
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.text('서드파티 설치').first);
      await _pumpBounded(tester);

      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await _pumpBounded(tester);

      await tester.tap(find.text('파일 선택'));
      await _pumpBounded(tester);

      await tester.tap(find.widgetWithText(FilledButton, '설치'));
      await _pumpBounded(tester, ticks: 10);

      expect(find.byKey(const Key('bodock_thirdparty_error_card')), findsOneWidget);
      expect(find.text('원인: 평문 JSON 형식의 .web.BDM 패키지입니다. ZIP 아카이브 구조가 필요합니다.'), findsOneWidget);
      expect(find.textContaining('해결 방법'), findsOneWidget);
      expect(find.textContaining('[URL 설치]'), findsOneWidget);
      expect(find.byKey(const Key('bodock_thirdparty_error_copy_button')), findsOneWidget);

      manager.dispose();
    });

    testWidgets('third-party dialog renders diagnostic card for invalid ZIP and BDEC header bytes', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      var pickRound = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(
              manager: manager,
              onPickLocalFile: () async {
                pickRound++;
                if (pickRound == 1) {
                  return BodockPickedFile(
                    name: 'broken.web.BDM',
                    bytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
                  );
                }
                return BodockPickedFile(
                  name: 'encrypted.BDM',
                  bytes: Uint8List.fromList([0x42, 0x44, 0x45, 0x43, 0, 1, 2, 3]),
                );
              },
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.text('서드파티 설치').first);
      await _pumpBounded(tester);
      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await _pumpBounded(tester);

      // 1) Invalid ZIP bytes
      await tester.tap(find.text('파일 선택'));
      await _pumpBounded(tester);
      await tester.tap(find.widgetWithText(FilledButton, '설치'));
      await _pumpBounded(tester, ticks: 8);
      expect(find.byKey(const Key('bodock_thirdparty_error_card')), findsOneWidget);
      expect(find.textContaining('유효한 ZIP 아카이브'), findsOneWidget);

      // 2) Encrypted BDEC header bytes
      await tester.tap(find.text('파일 변경'));
      await _pumpBounded(tester);
      await tester.tap(find.widgetWithText(FilledButton, '설치'));
      await _pumpBounded(tester, ticks: 8);
      expect(find.text('원인: 암호화된 BDEC(.BDM) 패키지는 서드파티 직접 설치로 열 수 없습니다.'), findsOneWidget);
      expect(find.text('1. 공식·암호화 BDEC 패키지는 Bodock 스토어 카탈로그에서 설치해 주세요.'), findsOneWidget);

      manager.dispose();
    });

    testWidgets('third-party dialog renders diagnostic card for local file path with plain JSON .web.BDM', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      final tempFile = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('bodock_r38_tp_');
        final f = File('${dir.path}${Platform.pathSeparator}plain.web.BDM');
        await f.writeAsString('{"id":"plain","name":"Plain","html":"<p>x</p>"}');
        return f;
      });
      addTearDown(() async {
        await tempFile?.parent.delete(recursive: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(manager: manager),
          ),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.text('서드파티 설치').first);
      await _pumpBounded(tester);
      await tester.tap(find.text('로컬 .web.BDM 파일'));
      await _pumpBounded(tester);

      await tester.enterText(find.byType(TextField).last, tempFile!.path);
      await _pumpBounded(tester);

      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, '설치'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await _pumpBounded(tester, ticks: 10);

      expect(find.byKey(const Key('bodock_thirdparty_error_card')), findsOneWidget);
      expect(find.text('원인: 평문 JSON 형식의 .web.BDM 패키지입니다. ZIP 아카이브 구조가 필요합니다.'), findsOneWidget);

      manager.dispose();
    });

    testWidgets('store catalog error dialog uses real UI labels and never stale 외부 모듈 설치', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = _ThrowingCatalogInstallManager(
        const FormatException('평문 JSON 형식의 .web.BDM 패키지(timer)는 설치할 수 없습니다.'),
      );
      manager.seedStoreStateForTest(registryModules: [
        const BodockModuleManifest(
          id: 'timer-r38',
          name: '타이머 테스트',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'https://example.com/timer.web.BDM',
          category: 'tool',
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockStoreView(manager: manager),
          ),
        ),
      );
      await _pumpBounded(tester, ticks: 8);
      manager.seedStoreStateForTest(registryModules: [
        const BodockModuleManifest(
          id: 'timer-r38',
          name: '타이머 테스트',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'https://example.com/timer.web.BDM',
          category: 'tool',
        ),
      ]);
      await _pumpBounded(tester, ticks: 4);

      final installBtn = find.text('설치').first;
      await tester.ensureVisible(installBtn);
      await _pumpBounded(tester);
      await tester.tap(installBtn);
      await _pumpBounded(tester, ticks: 10);

      expect(find.byKey(const Key('bodock_store_bdm_error_dialog')), findsOneWidget);
      expect(find.textContaining('[서드파티 설치] → [서드파티 모듈 설치] → [URL 설치]'), findsOneWidget);
      expect(find.textContaining('외부 모듈 설치'), findsNothing);

      manager.dispose();
    });
  });
}
