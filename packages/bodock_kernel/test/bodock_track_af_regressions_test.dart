import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  tearDown(() {
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('AF-1: TBP close button & Esc never close parent CloudDock sub-window', () {
    testWidgets(
      'clicking TBP 닫기 button closes ONLY TBP and keeps CloudDock sub-window alive even with delayed Esc',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          BodockModuleSubWindowApp(
            args: const BodockSubWindowArgs(
              moduleId: 'mod-clouddock',
              title: 'CloudDock',
            ),
            manager: manager,
            onCloseOverride: () {
              subWindowClosedCount++;
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final ctx = tester.element(find.byType(Scaffold).first);
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: '국어 2-1',
              url: 'https://example.com/tbp/kor2-1',
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_close_button')), findsOneWidget);

        // Tap TBP 닫기 button.
        await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        // Simulate a delayed Escape event arriving within the 350ms post-close
        // cooldown window (e.g. WebView2 focus return quirk on Windows).
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(subWindowClosedCount, 0);

        // Let cooldown finish cleanly with zero leaked tokens.
        await tester.pump(const Duration(milliseconds: 400));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        await tester.pump(const Duration(milliseconds: 1800));
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      'consecutive open/close via 닫기 and Esc keeps sub-window alive with zero token leaks',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          BodockModuleSubWindowApp(
            args: const BodockSubWindowArgs(
              moduleId: 'mod-clouddock',
              title: 'CloudDock',
            ),
            manager: manager,
            onCloseOverride: () {
              subWindowClosedCount++;
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final ctx = tester.element(find.byType(Scaffold).first);
        for (var i = 0; i < 4; i++) {
          unawaited(
            showDialog<void>(
              context: ctx,
              builder: (_) => BodockTbpViewerDialog(
                title: '교과서 $i',
                url: 'https://example.com/tbp/$i',
                onOpenExternal: () async {},
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

          if (i.isEven) {
            await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 450));
          expect(find.byType(BodockTbpViewerDialog), findsNothing);
          expect(subWindowClosedCount, 0);
        }

        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        await tester.pump(const Duration(milliseconds: 2000));
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
      },
    );

    testWidgets(
      'BodockModalOverlayRegistry overlapping release generation counter keeps cooldown intact',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        final reg = BodockModalOverlayRegistry();
        final t1 = reg.acquire();
        final t2 = reg.acquire();
        expect(reg.activeCount.value, 2);

        reg.release(t1, cooldown: const Duration(milliseconds: 350));
        expect(reg.isEscapeBlocked, isTrue);
        await tester.pump(const Duration(milliseconds: 200));

        // Release second token with fresh 350ms cooldown.
        reg.release(t2, cooldown: const Duration(milliseconds: 350));
        expect(reg.activeCount.value, 0);
        expect(reg.isEscapeBlocked, isTrue);

        // 200ms after t2 release (400ms after t1): must STILL be blocked!
        await tester.pump(const Duration(milliseconds: 200));
        expect(reg.isEscapeBlocked, isTrue);

        // Past t2's 350ms cooldown: now unblocked.
        await tester.pump(const Duration(milliseconds: 200));
        expect(reg.isEscapeBlocked, isFalse);
        reg.resetForTest();
      },
    );
  });

  group('AF-2: TBP white blank screen watchdog, 1x auto-reload & manual retry overlay', () {
    test('content readiness parser distinguishes blank vs ready payloads', () {
      expect(BodockTbpDhashEngine.parseContentReadinessResult(null), isFalse);
      expect(BodockTbpDhashEngine.parseContentReadinessResult(''), isFalse);
      expect(
        BodockTbpDhashEngine.parseContentReadinessResult(
          '{"ready":false,"reason":"blank","readyState":"complete"}',
        ),
        isFalse,
      );
      expect(
        BodockTbpDhashEngine.parseContentReadinessResult(
          '{"ready":true,"reason":"img","readyState":"complete"}',
        ),
        isTrue,
      );
      expect(
        BodockTbpDhashEngine.parseContentReadinessResult(
          '"{\\"ready\\":true,\\"reason\\":\\"canvas\\"}"',
        ),
        isTrue,
      );
      expect(
        BodockTbpDhashEngine.buildContentReadinessProbeJs(),
        contains('naturalWidth'),
      );
    });

    testWidgets(
      'white blank screen triggers 1x auto-reload, then displays manual 다시 시도 overlay, and manual retry recovers',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var simulateReady = false;
        var loadCount = 0;

        final controller = BodockNativeWebViewController();
        addTearDown(controller.dispose);
        controller.headlessJsEvaluator = (script) async {
          if (script.contains('naturalWidth')) {
            return simulateReady
                ? '{"ready":true,"reason":"text","readyState":"complete"}'
                : '{"ready":false,"reason":"blank","readyState":"complete"}';
          }
          return '{"acted":true}';
        };
        controller.addListener(() {
          if (controller.currentUrl != null) {
            loadCount++;
          }
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '국어 2-1',
                url: 'https://example.com/tbp/reopen2',
                onOpenExternal: () async {},
                webViewController: controller,
                blankScreenWatchdogTimeout: const Duration(milliseconds: 250),
                blankScreenPollInterval: const Duration(milliseconds: 80),
                forceBlankScreenWatchdogForTest: true,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Loading overlay should be visible while white blank screen persists.
        expect(find.byKey(const Key('bodock_tbp_loading_overlay')), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_blank_retry_overlay')), findsNothing);

        // 1st watchdog timeout -> automatic reload 1x (still no error overlay yet).
        final loadsBeforeAuto = loadCount;
        await tester.pump(const Duration(milliseconds: 260));
        expect(loadCount, greaterThan(loadsBeforeAuto));
        expect(find.byKey(const Key('bodock_tbp_blank_retry_overlay')), findsNothing);

        // 2nd watchdog timeout while still blank -> manual 다시 시도 overlay MUST appear.
        await tester.pump(const Duration(milliseconds: 280));
        expect(
          find.byKey(const Key('bodock_tbp_blank_retry_overlay')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('bodock_tbp_retry_button')), findsOneWidget);

        // Now page becomes ready on manual retry click!
        simulateReady = true;
        final loadsBeforeManual = loadCount;
        await tester.tap(find.byKey(const Key('bodock_tbp_retry_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(loadCount, greaterThan(loadsBeforeManual));
        expect(find.byKey(const Key('bodock_tbp_blank_retry_overlay')), findsNothing);
        expect(find.byKey(const Key('bodock_tbp_loading_overlay')), findsNothing);
      },
    );
  });

  group('AF-3: TBP GO button & reverse jump (120 -> 100) verification', () {
    test(
      'Node JS harness: ebook reverse jump 120->100 falls back to #page_go_ebook or Ui.switchScene when Ebk.goPage no-ops',
      () async {
        final nodeCheck = await Process.run('node', <String>['--version']);
        if (nodeCheck.exitCode != 0) {
          return; // Skip if node is unavailable in environment.
        }

        final engine = BodockTbpDhashEngine(onDhashChanged: (_) {});
        final capturedScripts = <String>[];
        final ctrl = BodockNativeWebViewController();
        ctrl.headlessJsEvaluator = (script) async {
          capturedScripts.add(script);
          return '{"acted":true}';
        };
        engine.attachController(ctrl);

        await engine.navigatePage(
          isNext: false,
          pageTurnMode: BodockTbpPageTurnMode.arrow,
          targetPage: 100,
        );
        expect(capturedScripts, isNotEmpty);
        final navScript = capturedScripts.last;
        engine.dispose(runJsCleanup: false);
        ctrl.dispose();

        // Case 1: In ebook scene at pno=120, Ebk.goPage(100, 'ebook') silently
        // no-ops, and no DOM input exists -> pass 3 (allowHomeUi) falls back to
        // Ui.switchScene('ebook', { pno: 100 }) and moves to 100!
        final harness = '''
const window = {
  Ui: {
    scene: 'ebook',
    now: { ebook_pno: 120 },
    switchSceneCalls: [],
    switchScene(scene, opts) {
      this.switchSceneCalls.push({ scene, opts });
      if (opts && opts.pno) this.now.ebook_pno = opts.pno;
    }
  },
  Ebk: {
    pno: 120,
    pno2mcode: { ebook: Array.from({ length: 181 }, (_, i) => i === 0 ? 1 : 1000 + i) },
    goPageCalls: [],
    goPage(p, mode) {
      this.goPageCalls.push({ p, mode });
      // Simulate silent no-op bug on reverse jump 120 -> 100
      return false;
    }
  },
  HTMLInputElement: { prototype: {} },
};
const document = {
  querySelectorAll() { return []; },
  activeElement: null,
};
const result = $navScript;
console.log(JSON.stringify({
  result: JSON.parse(result),
  goPageCalls: window.Ebk.goPageCalls,
  switchSceneCalls: window.Ui.switchSceneCalls,
  finalPno: window.Ui.now.ebook_pno
}));
''';
        final proc = await Process.run('node', <String>['-e', harness]);
        expect(proc.exitCode, 0, reason: proc.stderr.toString());
        final out = jsonDecode(proc.stdout.toString().trim()) as Map<String, dynamic>;
        expect((out['result'] as Map)['acted'], isTrue);
        expect(out['goPageCalls'], isNotEmpty);
        expect(out['switchSceneCalls'], isNotEmpty);
        expect(out['finalPno'], 100);
      },
    );

    testWidgets(
      'GO button and Enter share verified jump path and show failure toast when jump fails',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var failNextJump = false;
        final jumpTargets = <String>[];

        final controller = BodockNativeWebViewController();
        addTearDown(controller.dispose);
        controller.headlessJsEvaluator = (script) async {
          if (script.contains('targetPage')) {
            jumpTargets.add(script);
            return failNextJump ? '{"acted":false}' : '{"acted":true}';
          }
          return '{"acted":true}';
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '국어 2-1',
                url: 'https://example.com/tbp/kor2-1',
                onOpenExternal: () async {},
                webViewController: controller,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // 1. Enter 120 via keyboard submit
        await tester.enterText(find.byKey(const Key('bodock_tbp_page_input')), '120');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('120 쪽'), findsOneWidget);

        // 2. Enter 100 and tap GO button -> moves backward to 100
        await tester.enterText(find.byKey(const Key('bodock_tbp_page_input')), '100');
        await tester.tap(find.byKey(const Key('bodock_tbp_page_go_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('100 쪽'), findsOneWidget);

        // 3. Failed jump shows failure toast and preserves typed value
        failNextJump = true;
        await tester.enterText(find.byKey(const Key('bodock_tbp_page_input')), '88');
        await tester.tap(find.byKey(const Key('bodock_tbp_page_go_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('88쪽으로 이동하지 못했습니다'), findsOneWidget);
        expect(find.text('100 쪽'), findsOneWidget);
      },
    );
  });
}
