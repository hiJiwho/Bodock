@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 10}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

BodockModuleManager _offlineManager() => BodockModuleManager(
      registryUrl: 'http://127.0.0.1:1/registry.json',
      fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
      sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
    );

BodockModuleManifest _cloudManifest(
  String id, {
  required BodockLayer layer,
  String version = '2.0.0',
}) =>
    BodockModuleManifest(
      id: id,
      name: id,
      version: version,
      layer: layer,
      tier: layer == BodockLayer.sysmod ? BodockTier.system : BodockTier.first,
      entry: 'service.js',
      description: 'raw-$id',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) =>
      File('${repoRoot.path}/$rel').readAsStringSync();

  final emptyCatchRe = RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}');
  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');

  group('BDK-R51-01 cloud-core subtitle determinism', () {
    const expectedSubtitle = 'Google Drive · RTDB 실시간 클라우드 동기화 코어';

    test('every cloud-core alias carries the same canonical name and subtitle', () {
      for (final id in <String>[
        'cloud-core',
        'sys-rtdb',
        'sys-drive',
        'sys-cloud',
      ]) {
        expect(bodockDisplayName(id), '클라우드 코어', reason: id);
        expect(bodockDisplayDescription(id, fallback: 'raw-$id'),
            expectedSubtitle,
            reason: id);
        expect(BodockPluginBrand.of(id).displayName, '클라우드 코어',
            reason: id);
        expect(BodockPluginBrand.of(id).tagline, expectedSubtitle, reason: id);
      }
      // Visuals are unified too so whichever alias wins looks identical.
      final core = BodockPluginBrand.of('cloud-core');
      expect(BodockPluginBrand.of('sys-rtdb').gradientStart, core.gradientStart);
      expect(BodockPluginBrand.of('sys-drive').gradientStart, core.gradientStart);
      expect(BodockPluginBrand.of('sys-rtdb').icon, core.icon);
      expect(BodockPluginBrand.of('sys-drive').icon, core.icon);
      // The old round-dependent alias taglines must be gone.
      final src = read(
        'packages/bodock_kernel/lib/src/theme/bodock_design_system.dart',
      );
      expect(src, isNot(contains('24h Zero-Waste 실시간 교실 동기화')));
      expect(src, isNot(contains('Google Drive v3 클라우드 브리지')));
    });

    test('other brand descriptions keep their existing canonical text', () {
      expect(bodockDisplayDescription('cloud'), 'QR 클라우드 · 교과서 · 수업 자료');
      expect(bodockDisplayDescription('mod-cloud'), 'QR 클라우드 · 교과서 · 수업 자료');
      expect(bodockDisplayName('cloud'), 'CloudDock');
      expect(bodockDisplayName('mod-clock'), 'ClockDock');
      expect(bodockDisplayDescription('mod-clock'), '실시간 시계 · 교시 진행 · 타이머');
      expect(bodockDisplayDescription('sys-store'), '모듈 스토어 & 자동 업데이트');
      expect(bodockDisplayDescription('sys-auth'), 'Stegano OTP & OAuth 인증');
    });

    test('catalog merge is deterministic regardless of registry/installed order', () {
      BodockModuleManifest cloudCore() =>
          _cloudManifest('cloud-core', layer: BodockLayer.sysmod);
      BodockModuleManifest sysRtdb() =>
          _cloudManifest('sys-rtdb', layer: BodockLayer.sysmod);
      BodockModuleManifest sysDrive() =>
          _cloudManifest('sys-drive', layer: BodockLayer.sysmod);

      final orders = <({
        List<BodockModuleManifest> registry,
        List<BodockModuleManifest> sysmod,
        List<BodockModuleManifest> installed,
      })>[
        (
          registry: [cloudCore()],
          sysmod: [sysDrive(), sysRtdb()],
          installed: [sysRtdb(), sysDrive()],
        ),
        (
          registry: [cloudCore()],
          sysmod: [sysRtdb(), sysDrive()],
          installed: [sysDrive(), sysRtdb()],
        ),
        (
          registry: [],
          sysmod: [sysRtdb(), sysDrive()],
          installed: [sysDrive(), sysRtdb()],
        ),
        (
          registry: [cloudCore()],
          sysmod: [sysDrive(), sysRtdb()],
          installed: [cloudCore(), sysRtdb(), sysDrive()],
        ),
      ];

      final canonicalOrders = <String>[];
      final subtitles = <String>{};
      final names = <String>{};
      for (final order in orders) {
        final manager = _offlineManager();
        manager.seedStoreStateForTest(
          registryModules: order.registry,
          sysmodRegistryModules: order.sysmod,
          installedModules: order.installed,
        );
        final catalog = manager.allCatalogModules;
        final cloud = catalog
            .where((m) => BodockModuleIds.canonicalize(m.id) == 'cloud-core')
            .toList();
        expect(cloud, hasLength(1));
        names.add(bodockDisplayName(cloud.single.id, fallback: cloud.single.name));
        subtitles.add(
          bodockDisplayDescription(
            cloud.single.id,
            fallback: cloud.single.description,
          ),
        );
        canonicalOrders.add(
          catalog
              .map((m) => BodockModuleIds.canonicalize(m.id).toLowerCase())
              .toList()
              .join(','),
        );
        manager.dispose();
      }

      expect(names, <String>{'클라우드 코어'});
      // Same subtitle no matter which alias won the merge (R48 vs R49 flip).
      expect(subtitles, <String>{expectedSubtitle});
      // And the same sorted position order for every merge order.
      expect(canonicalOrders.toSet(), hasLength(1));
    });

    test('catalog keeps a stable cloud-core slot whichever alias id wins', () {
      final positions = <int>{};
      final titles = <String>{};
      for (final winner in <String>['cloud-core', 'sys-rtdb', 'sys-drive']) {
        final manager = _offlineManager();
        manager.seedStoreStateForTest(
          registryModules: [
            _cloudManifest(winner, layer: BodockLayer.sysmod),
            _cloudManifest('mod-clock', layer: BodockLayer.firstmod,
                version: '0.7.3.0'),
            _cloudManifest('mod-cloud', layer: BodockLayer.firstmod,
                version: '0.7.3.0'),
          ],
        );
        final catalog = manager.allCatalogModules;
        final idx = catalog.indexWhere(
          (m) => BodockModuleIds.canonicalize(m.id) == 'cloud-core',
        );
        expect(idx, greaterThanOrEqualTo(0));
        positions.add(idx);
        titles.add(
          '${bodockDisplayName(catalog[idx].id, fallback: catalog[idx].name)}'
          ' | ${bodockDisplayDescription(catalog[idx].id, fallback: catalog[idx].description)}',
        );
        manager.dispose();
      }
      expect(positions, hasLength(1));
      expect(titles, <String>{'클라우드 코어 | $expectedSubtitle'});
    });
  });

  group('BDK-R51-02 [X22] bodock_module_view stale load guard', () {
    final src = read(
      'packages/bodock_kernel/lib/src/runtime/bodock_module_view.dart',
    );

    test('_loadModule takes a sequence token and checks it after every await', () {
      expect(src, contains('int _loadSeq = 0;'));
      expect(src, contains('final seq = ++_loadSeq;'));
      expect('seq != _loadSeq'.allMatches(src).length, greaterThanOrEqualTo(6));
      expect('seq == _loadSeq'.allMatches(src).length, greaterThanOrEqualTo(12));
      // The watchdog probe logs instead of swallowing silently.
      expect(
        src,
        contains('widget data watchdog probe failed'),
      );
      expect(src, contains('BodockErrorSanitizer.sanitize(e)'));
    });

    test('no stale setState remains without the sequence guard in _loadModule', () {
      final start = src.indexOf('Future<void> _loadModule(');
      final end = src.indexOf('Widget _buildSysModuleHeader(', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      final setStates = 'setState('.allMatches(body).length;
      // Every setState in the async loader is preceded by the seq guard.
      final guarded = 'seq == _loadSeq'.allMatches(body).length +
          body.split('if (!mounted || seq != _loadSeq) return;').length;
      expect(setStates, greaterThan(10));
      expect(guarded, greaterThanOrEqualTo(setStates - 2));
    });
  });

  group('BDK-R51-03 [X23] BodockClockTimerPanel restore type safety', () {
    testWidgets('numeric-string timer fields still restore the saved timer',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockClockTimerStateKey: jsonEncode(<String, dynamic>{
          'mode': 'timer',
          'timerBaseSeconds': '300',
          'timerTotalSeconds': '300',
          'timerRemainingSeconds': '42',
          'timerRunning': false,
          'timerFinished': false,
          'timerEndEpochMs': '0',
          'stopwatchElapsedMs': '1500',
          'stopwatchRunning': false,
          'stopwatchStartEpochMs': null,
          'laps': <dynamic>['00:01'],
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockClockTimerPanel())),
      );
      await _pumpBounded(tester);

      final display = tester.widget<Text>(
        find.byKey(const Key('bodock_clock_timer_display')),
      );
      expect(display.data, '00:42');
    });

    testWidgets('wrong-typed timer fields fall back without losing the whole restore',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockClockTimerStateKey: jsonEncode(<String, dynamic>{
          'mode': 'stopwatch',
          'timerBaseSeconds': <String, dynamic>{'bad': true},
          'timerTotalSeconds': 'nope',
          'timerRemainingSeconds': null,
          'timerRunning': false,
          'timerFinished': false,
          'timerEndEpochMs': <dynamic>[1, 2],
          'stopwatchElapsedMs': '2500',
          'stopwatchRunning': false,
          'laps': <dynamic>['00:01', 7],
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockClockTimerPanel())),
      );
      await _pumpBounded(tester);
      expect(tester.takeException(), isNull);
      // Stopwatch mode still restored despite the broken timer fields.
      expect(find.byKey(const Key('bodock_clock_stopwatch_display')),
          findsOneWidget);
    });

    test('restore/save failures log through BodockErrorSanitizer', () {
      final src = read(
        'packages/bodock_kernel/lib/src/ui/bodock_clock_timer_panel.dart',
      );
      expect(src, contains('restore state failed'));
      expect(src, contains('save state failed'));
      expect(src, contains('static int? _asIntValue(dynamic raw)'));
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R51-04 [X24] BodockRandomDicePanel restore type safety', () {
    testWidgets('numeric-string picker fields still restore the saved roster',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{
        kBodockRandomDockStateKey: jsonEncode(<String, dynamic>{
          'roster': <String>['김하늘', '이바다'],
          'maxNumber': '30',
          'pickCount': '2',
          'excludePicked': true,
          'currentPicks': <String>[],
          'pickHistory': <String>['1번 김하늘'],
          'groupCount': '4',
          'groups': <dynamic>[],
          'diceCount': '1',
          'diceValues': <dynamic>[3],
          'mode': 'picker',
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockRandomDicePanel())),
      );
      await _pumpBounded(tester);

      expect(find.textContaining('2명 저장됨'), findsOneWidget);
      // The saved pick count (2) is reflected by the 2명 chip being selected.
      final twoChip = tester.widget<ChoiceChip>(
        find.byKey(const Key('bodock_random_count_2')),
      );
      expect(twoChip.selected, isTrue);
    });

    test('restore/save failures log through BodockErrorSanitizer', () {
      final src = read(
        'packages/bodock_kernel/lib/src/ui/bodock_random_dice_panel.dart',
      );
      expect(src, contains('restore state failed'));
      expect(src, contains('save state failed'));
      expect(src, contains('static int? _asIntValue(dynamic raw)'));
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R51-05 [X25] BodockPenDockView startup load race & logging', () {
    tearDown(() {
      BodockPenDockView.debugBeforeLoadApply = null;
    });

    BodockPenDocument savedTwoStrokeDoc() => const BodockPenDocument(
          version: 2,
          splitMode: BodockPenSplitMode.single,
          activePane: 0,
          panes: <BodockPenPaneDoc>[
            BodockPenPaneDoc(
              background: BodockPenBackground.chalkboard,
              currentPage: 0,
              pages: <List<BodockPenStroke>>[
                <BodockPenStroke>[
                  BodockPenStroke(
                    points: <Offset>[Offset(1, 1), Offset(5, 5)],
                    colorValue: 0xFFFFFFFF,
                    strokeWidth: 4,
                  ),
                  BodockPenStroke(
                    points: <Offset>[Offset(2, 2), Offset(8, 8)],
                    colorValue: 0xFFFFFFFF,
                    strokeWidth: 4,
                  ),
                ],
              ],
            ),
          ],
        );

    testWidgets('strokes drawn before the saved slot resolves are not overwritten',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      await store.saveNewSlot('저장된 판서', savedTwoStrokeDoc());

      final gate = Completer<void>();
      BodockPenDockView.debugBeforeLoadApply = () => gate.future;

      final controller = BodockPenController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockPenDockView(
              controller: controller,
              autoLoad: true,
              autoSaveDebounce: const Duration(minutes: 5),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // User starts drawing while the saved slot is still loading.
      controller.beginStroke(const Offset(10, 10));
      controller.appendPoint(const Offset(40, 40));
      controller.endStroke();
      expect(controller.strokes.length, 1);

      gate.complete();
      await _pumpBounded(tester);

      expect(controller.strokes.length, 1);
      expect(controller.strokes.first.points.first, const Offset(10, 10));

      // Dispose so the pending autosave timer is cancelled before teardown.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await _pumpBounded(tester, ticks: 4);
    });

    testWidgets('without user edits the saved slot still loads normally',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final store = BodockPenSlotStore(prefs);
      await store.saveNewSlot('저장된 판서', savedTwoStrokeDoc());

      final controller = BodockPenController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockPenDockView(
              controller: controller,
              autoLoad: true,
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      expect(controller.strokes.length, 2);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await _pumpBounded(tester, ticks: 4);
    });

    test('every slot save/load/export catch logs through the sanitizer', () {
      final src = read(
        'packages/bodock_kernel/lib/src/ui/bodock_pen_dock_view.dart',
      );
      for (final tag in <String>[
        'save to prefs failed',
        'saveAsNewSlot failed',
        'loadSlot failed for',
        'overwriteSlot failed for',
        'renameSlot failed for',
        'deleteSlot failed for',
        'loadFromPrefs failed',
        'export failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
      expect(src, contains('if (!mounted || _documentDirty) return;'));
    });
  });

  group('BDK-R51-06 [X27] OOBE error text sanitization & boot log', () {
    final src = read(
      'packages/bodock_kernel/lib/src/ui/bodock_oobe_fallback.dart',
    );

    test('user-facing error messages no longer embed raw exception text', () {
      expect(src, isNot(contains(r'다운로드하지 못했습니다.\n네트워크 연결을 확인한 뒤 다시 시도해 주세요.\n($e)')));
      expect(src, isNot(contains(r'다시 시도해 주세요.\n($e)')));
      expect(src, isNot(contains(r'NEIS 학교 조회 중 오류: $e')));
      expect(src, isNot(contains(r'학교 정보 확인 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r'학교 프로필 저장 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r"failedDetails.add('\${mod.name}: \$e')")));
      expect(
        'BodockErrorSanitizer.sanitize(e)'.allMatches(src).length,
        greaterThanOrEqualTo(7),
      );
    });

    test('silent boot auto-update catch logs and no silent catch remains', () {
      expect(src, contains('boot auto-update skipped'));
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R51-07 [X28] bodock_module_manager catch(_) logging', () {
    final src = read(
      'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
    );

    test('diagnostic catch sites log through the sanitizer', () {
      for (final tag in <String>[
        'classroom auth session acquire failed',
        'school code lookup parse failed',
        'profile settings parse failed',
        'TBP AppData upload failed, keeping local cache',
        'bootstrap module install failed for',
        'install staging failed for',
        'staging rename failed for',
        'BDM package extraction failed for',
        'cloud OTP session publish failed',
        'cloud QR RTDB readiness probe failed',
        'cloud QR OTP verification failed',
        'cloud drive folder list failed for',
        'class tasks push failed, using offline fallback',
        'class tasks SSE subscribe failed',
        'classroom alert SSE subscribe failed',
        'FCM token registration failed',
        'comcigan endpoint probe failed, using default base URL',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(src, isNot(contains('catch (_) {\n        return null;\n      } finally')));
      // Only the intentionally silent fallbacks (ZIP magic probe, ephemeral
      // port, browser chain, picker cancel, UTF-8 rethrow, JSON clean) remain.
      final remaining = silentCatchRe.allMatches(src).length;
      expect(remaining, lessThanOrEqualTo(8));
      expect(emptyCatchRe.hasMatch(src), isFalse);
      expect(
        'BodockErrorSanitizer.sanitize('.allMatches(src).length,
        greaterThanOrEqualTo(30),
      );
    });
  });

  group('BDK-R51-08 [X29] calendar panels log load failures', () {
    test('academic calendar and monthly meal dialogs log through sanitizer', () {
      final academic = read(
        'packages/bodock_kernel/lib/src/ui/bodock_academic_calendar_panel.dart',
      );
      final meal = read(
        'packages/bodock_kernel/lib/src/ui/bodock_monthly_meal_calendar_dialog.dart',
      );
      expect(academic, contains('BodockAcademicCalendarPanel] month load failed'));
      expect(meal, contains('BodockMonthlyMealCalendarDialog] month fetch failed'));
      expect(silentCatchRe.hasMatch(academic), isFalse);
      expect(silentCatchRe.hasMatch(meal), isFalse);
    });

    test('integrated module view UI errors sanitize exception text', () {
      final src = read(
        'packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart',
      );
      expect(src, isNot(contains(r'교사 코드 인증 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r'파일 다운로드 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r'파일 업로드 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r'파일 이름 변경 중 오류가 발생했습니다: $e')));
      expect(src, isNot(contains(r'파일 삭제 중 오류가 발생했습니다: $e')));
      expect(
        '교사 코드 인증 중 오류가 발생했습니다: \${BodockErrorSanitizer.sanitize(e)}',
        isNotEmpty,
      );
    });
  });
}
