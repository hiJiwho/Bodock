@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('R2-04: webview.sys.BDM Single Source of Truth (abStore vs Store)', () {
    testWidgets(
      'Sp10 smoking gun: 0 .sys.BDM slots in abStore + 14 prefs sysmods aligns Store & delegates cleanly',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_r41_r204_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        // Simulate Sp10 R39 clean OOBE state:
        // - prefs has 14 system modules at v2.0.0 including `second-layer`
        // - abStore (`ab_index.json`) has 0 `.sys.BDM` slots
        const legacySecondLayer = BodockModuleManifest(
          id: 'second-layer',
          name: 'WebDock 웹 컨테이너',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
          url: 'https://clouddock.web.app/connect',
        );
        final seededPrefsModules = <Map<String, dynamic>>[
          legacySecondLayer.toJson(),
          for (var i = 0; i < 13; i++)
            BodockModuleManifest(
              id: 'sys-extra-$i',
              name: 'System Extra $i',
              version: '2.0.0',
              layer: BodockLayer.sysmod,
              entry: 'logic.js',
            ).toJson(),
        ];
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_installed_modules_v1': jsonEncode(seededPrefsModules),
        });

        final abStore = BodockAbSlotStore(tempDir);
        final bridge = BodockRootBridge();
        await tester.runAsync(() async {
          await abStore.init();
          await bridge.init();
        });
        final runtime = BodockEvcRuntime(
          abStore: abStore,
          bridge: bridge,
        );
        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(
            MockClient((_) async => http.Response('{"modules":[]}', 200)),
          )
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);

        await tester.runAsync(() => manager.loadLocalState());

        // Single source of truth: abStore lacks webview -> NOT runnable
        expect(abStore.getRecord('webview'), isNull);
        expect(abStore.getRecord('second-layer'), isNull);
        expect(manager.isSystemModuleRunnable('webview'), isFalse);
        expect(manager.isSystemModuleRunnable('second-layer'), isFalse);

        // BodockModuleView for second-layer (.tbp URL) must NOT show missing webview.sys.BDM error
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                evcRuntime: runtime,
                module: legacySecondLayer,
                initialParams: const {
                  'url': 'https://clouddock.web.app/tbp/Kor2-1.tbp',
                  'title': 'Kor2-1.tbp',
                  'moduleId': 'second-layer',
                },
              ),
            ),
          ),
        );
        await _pumpBounded(tester, ticks: 8);

        expect(
          find.byKey(const ValueKey('bodock_native_webview_fallback_second-layer')),
          findsOneWidget,
        );
        expect(
          find.textContaining('webview.sys.BDM 시스템 모듈이 설치되어 있지 않습니다'),
          findsNothing,
        );

        // Once webview is registered in abStore, Single Source of Truth flips to true
        final dummyBytes = Uint8List.fromList(utf8.encode('dummy-webview-sysmod'));
        await tester.runAsync(
          () => abStore.silentAbUpdate(
            moduleId: 'webview',
            tier: BodockModKind.sys.tier,
            version: '2.0.0',
            encryptedBytes: dummyBytes,
            expectedSha256: sha256.convert(dummyBytes).toString(),
            masterKey: runtime.masterKey,
            skipIfInUse: false,
          ),
        );
        expect(runtime.resolveInstalledModuleId('webview'), 'webview');
        expect(manager.isSystemModuleRunnable('webview'), isTrue);
        expect(manager.isSystemModuleRunnable('second-layer'), isTrue);
      },
    );

    testWidgets(
      'Store Updates/System tab shows 설치 (not 최신 · 시스템) when webview is absent from abStore',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_r41_store_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        const legacySecondLayer = BodockModuleManifest(
          id: 'second-layer',
          name: 'WebDock 웹 컨테이너',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_installed_modules_v1': jsonEncode([legacySecondLayer.toJson()]),
        });

        final abStore = BodockAbSlotStore(tempDir);
        final bridge = BodockRootBridge();
        await tester.runAsync(() async {
          await abStore.init();
          await bridge.init();
        });
        final runtime = BodockEvcRuntime(
          abStore: abStore,
          bridge: bridge,
        );
        final storeRegJson = jsonEncode({
          'schemaVersion': 3,
          'modules': [
            {
              'id': 'second-layer',
              'name': 'WebDock 웹 컨테이너',
              'version': '2.0.0',
              'layer': 'sysmod',
              'entry': 'logic.js',
              'downloadUrl': 'https://bdo.753210.xyz/sysmod/webview.sys.BDM',
            },
          ],
        });
        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(
            MockClient((_) async => http.Response.bytes(utf8.encode(storeRegJson), 200, headers: {'content-type': 'application/json; charset=utf-8'})),
          )
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.loadLocalState());

        tester.view.physicalSize = const Size(1280, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BodockStoreView(manager: manager)),
          ),
        );
        await _pumpBounded(tester, ticks: 8);

        // Switch to '업데이트 · 시스템 모듈' tab
        final sysTab = find.textContaining('시스템 모듈');
        if (sysTab.evaluate().isNotEmpty) {
          await tester.tap(sysTab.first);
          await _pumpBounded(tester, ticks: 6);
        }

        expect(manager.isSystemModuleRunnable('second-layer'), isFalse);
        expect(find.widgetWithText(FilledButton, '설치'), findsWidgets);
      },
    );
  });

  group('R2-06: Third-party install dialog tab isolation & validation card', () {
    test(
      'diagnoseBdmInstallError classifies ArgumentError as invalidInput without raw prefix',
      () {
        final diag = diagnoseBdmInstallError(
          ArgumentError('유효한 http:// 또는 https:// URL을 입력해 주세요.'),
          fromThirdPartyDialog: true,
        );
        expect(diag.kind, BodockBdmErrorKind.invalidInput);
        expect(diag.cause, '유효한 http:// 또는 https:// URL을 입력해 주세요.');
        expect(diag.raw, isNot(contains('Invalid argument(s):')));
        expect(diag.steps.join('\n'), isNot(contains('네트워크 연결 상태')));
      },
    );

    testWidgets(
      'switching tabs isolates input text and invalid URL renders validation card instead of network card',
      (tester) async {
        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(
            MockClient((_) async => http.Response('{"modules":[]}', 200)),
          );
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(
                manager: manager,
                onPickLocalFile: () async => BodockPickedFile(
                  name: 'sample.web.BDM',
                  bytes: Uint8List.fromList(utf8.encode('not-a-zip')),
                ),
              ),
            ),
          ),
        );
        await _pumpBounded(tester, ticks: 6);

        await tester.tap(find.text('서드파티 설치').first);
        await _pumpBounded(tester, ticks: 6);

        final dialogTextFields = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              (w.decoration?.labelText?.contains('URL') ?? false),
        );

        // Pick a local file in file tab, then switch to URL tab
        await tester.tap(find.text('로컬 .web.BDM 파일'));
        await _pumpBounded(tester, ticks: 4);
        await tester.tap(find.text('파일 선택'));
        await _pumpBounded(tester, ticks: 4);
        expect(find.textContaining('sample.web.BDM'), findsOneWidget);

        await tester.tap(find.text('URL 설치'));
        await _pumpBounded(tester, ticks: 4);
        expect(dialogTextFields, findsOneWidget);

        final urlField = tester.widget<TextField>(dialogTextFields);
        expect(urlField.controller?.text, isEmpty);

        // Submit invalid URL -> validation card, NOT network error card
        await tester.enterText(dialogTextFields, 'not-a-valid-url');
        await _pumpBounded(tester, ticks: 2);
        await tester.tap(find.widgetWithText(FilledButton, '설치'));
        await _pumpBounded(tester, ticks: 8);

        expect(
          find.byKey(const Key('bodock_thirdparty_validation_error_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bodock_thirdparty_error_card')),
          findsNothing,
        );
        expect(find.textContaining('입력 확인:'), findsOneWidget);
        expect(find.textContaining('Invalid argument(s):'), findsNothing);
      },
    );
  });

  group('Axis 4: TBP pageDhash64, hotspot dedupe & submodal Esc guard', () {
    test('BodockTbpPageDHash rejects all-zero blank hashes while preserving unsigned 32-bit hashes', () {
      expect(
        BodockTbpPageDHash.computeFromRgba(Uint8List(0), 0, 0),
        '0000000000000000',
      );
      expect(
        BodockTbpPageDHash.hammingDistance(
          '0000000000000000',
          '0000000000000000',
        ),
        64,
      );
      // Strictly monotonic horizontal gradient (all-1 bits) remains valid (distance 0)
      expect(
        BodockTbpPageDHash.hammingDistance(
          'ffffffffffffffff',
          'ffffffffffffffff',
        ),
        0,
      );
    });

    test('BodockTbpHotspot.fromJson avoids hs_0 collisions and state deduplicates', () {
      final a = BodockTbpHotspot.fromJson(<String, dynamic>{
        'page': 1,
        'title': '영상 A',
        'url': 'https://example.com/a',
      })!;
      final b = BodockTbpHotspot.fromJson(<String, dynamic>{
        'page': 1,
        'title': '영상 B',
        'url': 'https://example.com/b',
      })!;
      expect(a.id, isNot(equals(b.id)));

      final state = BodockTbpViewerStateData.fromJson(<String, dynamic>{
        'hotspots': <Map<String, dynamic>>[
          {
            'id': 'dup_1',
            'page': 1,
            'title': '첫째',
            'url': 'https://example.com/1',
          },
          {
            'id': 'dup_1',
            'page': 1,
            'title': '둘째',
            'url': 'https://example.com/2',
          },
        ],
      });
      expect(state.hotspots.length, 1);
    });
  });

  group('Axis 5: Module Manager & .web.BDM scheme/HTML/SemVer hardening', () {
    test('installThirdPartyFromUrl rejects non-http(s) downloadUrl in manifest.json', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureModuleHttpClientForTest(
        MockClient((req) async {
          return http.Response(
            jsonEncode({
              'id': 'ext-bad-scheme',
              'name': 'Bad Scheme',
              'version': '1.0.0',
              'layer': 'secondmod',
              'downloadUrl': 'file:///tmp/should-not-read.web.BDM',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      await expectLater(
        manager.installThirdPartyFromUrl('https://example.com/manifest.json'),
        throwsA(isA<FormatException>()),
      );
      expect(manager.getInstalled('ext-bad-scheme'), isNull);
    });

    test('installModule rejects HTML response on legacy zip download', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureModuleHttpClientForTest(
        MockClient((req) async {
          return http.Response(
            '<!doctype html><html><body>login</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      const legacyMod = BodockModuleManifest(
        id: 'mod-legacy-html',
        name: 'Legacy Zip',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        entry: 'index.html',
        category: 'thirdparty',
        description: 'test',
        downloadUrl: 'https://example.com/mod-legacy-html.bodock',
      );

      await expectLater(
        manager.installModule(legacyMod),
        throwsA(isA<FormatException>()),
      );
      expect(manager.getInstalled('mod-legacy-html'), isNull);
    });
  });

  group('Axis 6: Timetable KST rollover & epoch-ms updatedAt expiry', () {
    test(
      'UTC Sun 15:00Z (KST Mon 00:00) reconciles weekday=1 and isWeekend=false',
      () async {
        final monMidnightKstAsUtc = DateTime.utc(2026, 12, 20, 15, 0);
        final thisWeekCache = <String, dynamic>{
          'grade': 1,
          'classNo': 1,
          'weekday': 5,
          'isWeekend': true,
          'weekFromYmd': '20261221',
          'weekToYmd': '20261225',
          'origin': 'comcigan',
          'days': [
            [
              {'period': 1, 'subject': '월요국어'},
            ],
            const [],
            const [],
            const [],
            [
              {'period': 1, 'subject': '금요체육'},
            ],
          ],
          'periods': [
            {'period': 1, 'subject': '금요체육'},
          ],
        };

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_timetable_v1': jsonEncode(thisWeekCache),
        });
        final manager = BodockModuleManager()
          ..nowOverride = () => monMidnightKstAsUtc;
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        final tt = manager.cachedTodayTimetable;
        expect(tt, isNotNull);
        expect(tt!['isWeekend'], isFalse);
        expect(tt['weekday'], 1);
        expect((tt['periods'] as List).first['subject'], '월요국어');
      },
    );

    test('epoch-ms updatedAt without weekFromYmd expires across Monday KST', () {
      final lastWeekEpochMs =
          DateTime.utc(2026, 12, 18, 3, 0).millisecondsSinceEpoch;
      final legacyCache = <String, dynamic>{
        'grade': 1,
        'classNo': 1,
        'updatedAt': lastWeekEpochMs,
        'periods': [
          {'period': 1, 'subject': '지난주과목'},
        ],
      };

      expect(
        BodockModuleManager.isTimetableCacheWeekStale(
          legacyCache,
          DateTime.utc(2026, 12, 20, 15, 0),
        ),
        isTrue,
      );
      expect(
        BodockModuleManager.isTimetableCacheWeekStale(
          legacyCache,
          DateTime.utc(2026, 12, 20, 14, 59),
        ),
        isFalse,
      );
    });
  });

  group('Axis 7: sys-auth logout & sys-rtdb 403 queued consistency', () {
    test('sys-auth logout clears relogin flag, token and pending queue', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.setClassroomAuthIdToken('token_before_logout');
      await manager.syscalls.ipcCall('sys-auth', 'logout', {});

      expect(manager.classroomAuthIdToken, isNull);
      expect(manager.classroomAuthNeedsRelogin, isFalse);
      expect(manager.isRtdbAuthBlocked, isFalse);
      expect(manager.pendingRtdbWriteCount, 0);
    });
  });

  group('Axis 8: Bo-dock -> Bodock safe_prefs migration edge cases', () {
    test('quarantines corrupt canonical file before migrating from split Bodock dir', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r41_axis8_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final canonical =
          '${tempDir.path}/com.launcher3/Bo-dock/shared_preferences.json';
      final split =
          '${tempDir.path}/com.launcher3/Bodock/shared_preferences.json';
      File(canonical).parent.createSync(recursive: true);
      File(split).parent.createSync(recursive: true);

      File(canonical).writeAsBytesSync(Uint8List(128), flush: true);
      final payload = jsonEncode({
        'flutter.bodock_oobe_profile_v1': jsonEncode({
          'oobeCompleted': true,
          'schoolName': '마이그레이션고',
        }),
      });
      File(split).writeAsStringSync(payload, flush: true);

      final migrated = BodockSafePrefsGuard.migrateSplitProductPrefsSync(
        canonicalPrefsPath: canonical,
        splitPrefsPath: split,
      );
      expect(migrated, isTrue);
      expect(File(canonical).readAsStringSync(), payload);

      final files =
          File(canonical).parent.listSync().map((e) => e.path).toList();
      expect(files.any((p) => p.contains('.corrupt-')), isTrue);
      expect(files.any((p) => p.endsWith('.migrate.tmp')), isFalse);
    });

    test('refuses to migrate when split prefs file is a symlink', () {
      final tempDir = Directory.systemTemp.createTempSync('bodock_r41_sym_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final canonical =
          '${tempDir.path}/com.launcher3/Bo-dock/shared_preferences.json';
      final split =
          '${tempDir.path}/com.launcher3/Bodock/shared_preferences.json';
      final target = '${tempDir.path}/outside.json';
      File(split).parent.createSync(recursive: true);
      File(target).writeAsStringSync('{"flutter.ok":true}', flush: true);
      Link(split).createSync(target);

      expect(
        BodockSafePrefsGuard.migrateSplitProductPrefsSync(
          canonicalPrefsPath: canonical,
          splitPrefsPath: split,
        ),
        isFalse,
      );
      expect(File(canonical).existsSync(), isFalse);
    });
  });
}
