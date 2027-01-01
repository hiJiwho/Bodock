import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpUntilSubWindowMounted(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (find.byKey(const Key('bodock_sub_window_content')).evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
}

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Directory _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/firebase.json').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  return Directory.current;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
    BodockModalOverlayRegistry.instance.resetForTest();
    BodockModalOverlayRegistry.clockNow = DateTime.now;
  });

  tearDown(() {
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
    BodockModalOverlayRegistry.instance.resetForTest();
    BodockModalOverlayRegistry.clockNow = DateTime.now;
  });

  group('AH-1: TBP Esc / 닫기 / WebView Esc bridge preserves CloudDock sub-window', () {
    testWidgets(
      'WebView JS bodock_tbp_escape closes ONLY TBP dialog and keeps CloudDock sub-window open',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final webController = BodockNativeWebViewController();
        addTearDown(webController.dispose);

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
        await _pumpUntilSubWindowMounted(tester);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        final callerToken = BodockModalOverlayRegistry.instance.acquire();
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
              webViewController: webController,
              onOpenExternal: () async {},
            ),
          ).whenComplete(() {
            BodockModalOverlayRegistry.instance.release(
              callerToken,
              deferThroughCurrentFrame: true,
            );
          }),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 2);

        // Simulate p14_61: user clicks WebView body and presses Esc once -> JS bridge fires.
        webController.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        // Even if Windows delivers a follow-up delayed Esc 500ms later (past old 350ms cooldown),
        // the 800ms cooldown still blocks sub-window close.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        // Cooldown/blackout expires cleanly with zero leaked tokens.
        // Note: the blocked Esc at ~520ms extended blackout by 400ms; total 2s+ from t0.
        await tester.pump(const Duration(milliseconds: 1600));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      'Esc key down + KeyRepeatEvent spam closes ONLY TBP dialog and never cascades to CloudDock sub-window',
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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://example.com/tbp/kor2-1',
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        // Simulate p14_73: immediate Esc press + held key repeat events.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 20));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        // Even after cooldown expires, a stray KeyRepeatEvent alone never closes the sub-window.
        await tester.pump(const Duration(milliseconds: 900));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      'TBP 닫기 button skips unawaited DOM blur JS during teardown and keeps CloudDock sub-window open',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final webController = BodockNativeWebViewController();
        final evaluatedScripts = <String>[];
        webController.headlessJsEvaluator = (script) async {
          evaluatedScripts.add(script);
          return 'ok';
        };
        addTearDown(webController.dispose);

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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://example.com/tbp/kor2-1',
              webViewController: webController,
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        evaluatedScripts.clear();

        // Simulate p14_78: click top 닫기 button.
        await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // Verify no unawaited document.activeElement.blur() JS was fired during teardown.
        final blurCalls = evaluatedScripts
            .where((s) => s.contains('activeElement.blur'))
            .toList();
        expect(blurCalls, isEmpty);

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      'Repeated 5x open/close alternating JS Esc, Keyboard Esc, and 닫기 keeps CloudDock sub-window alive',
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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        for (var i = 0; i < 5; i++) {
          final wc = BodockNativeWebViewController();
          unawaited(
            showDialog<void>(
              context: ctx,
              builder: (_) => BodockTbpViewerDialog(
                title: 'Kor2-1 #$i',
                url: 'https://example.com/tbp/$i',
                webViewController: wc,
                onOpenExternal: () async {},
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

          if (i % 3 == 0) {
            wc.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
          } else if (i % 3 == 1) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          } else {
            await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          wc.dispose();

          expect(find.byType(BodockTbpViewerDialog), findsNothing);
          expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
          expect(subWindowClosedCount, 0);
        }

        await tester.pump(const Duration(milliseconds: 2500));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
        expect(subWindowClosedCount, 0);
      },
    );

    test('BodockModalOverlayRegistry default cooldown is 1500ms for slow Windows teardown', () {
      expect(
        BodockModalOverlayRegistry.defaultReleaseCooldown,
        const Duration(milliseconds: 1500),
      );
    });

    testWidgets(
      '1-4-E #1: blackoutEscape(2s) stays blocked at 1.9s even after release at 300ms and clears at 2.1s',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        final reg = BodockModalOverlayRegistry();
        final token = reg.acquire();
        reg.blackoutEscape(duration: const Duration(seconds: 2));

        await tester.pump(const Duration(milliseconds: 300));
        reg.release(token, deferThroughCurrentFrame: true);

        await tester.pump(const Duration(milliseconds: 1600)); // 1.9s total
        expect(reg.isEscapeBlocked, isTrue);

        await tester.pump(const Duration(milliseconds: 200)); // 2.1s total
        expect(reg.isEscapeBlocked, isFalse);
      },
    );

    testWidgets(
      '1-4-E #2: Esc synthetic KeyDown 1.0s after close with delayed WebView dispose keeps sub-window open',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final disposeGate = Completer<void>();
        final webController = _DelayedDisposeWebViewController(disposeGate.future);
        addTearDown(() {
          if (!disposeGate.isCompleted) disposeGate.complete();
          webController.dispose();
        });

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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://example.com/tbp/kor2-1',
              webViewController: webController,
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        webController.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(BodockTbpViewerDialog), findsNothing);

        // 1.0s later (while WebView2 dispose is still pending), send a synthetic Esc.
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        disposeGate.complete();
        await tester.pump(const Duration(milliseconds: 2500));
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
      },
    );

    testWidgets(
      '1-4-E #3: noteBlockedEscape extends blackout by 400ms on each consecutive blocked Escape event',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        final reg = BodockModalOverlayRegistry();
        reg.blackoutEscape(duration: const Duration(milliseconds: 400));

        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 250));
          expect(reg.isEscapeBlocked, isTrue);
          reg.noteBlockedEscape();
        }

        // 350ms after the last blocked Esc: still blocked.
        await tester.pump(const Duration(milliseconds: 350));
        expect(reg.isEscapeBlocked, isTrue);

        // 50ms later (400ms after last blocked Esc): cleared.
        await tester.pump(const Duration(milliseconds: 50));
        expect(reg.isEscapeBlocked, isFalse);
      },
    );

    testWidgets(
      '1-4-E #4: 닫기 button pops BodockTbpViewerDialog immediately before delayed WebView dispose completes',
      (tester) async {
        BodockModalOverlayRegistry.clockNow = () => tester.binding.clock.now();
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final disposeGate = Completer<void>();
        final webController = _DelayedDisposeWebViewController(disposeGate.future);
        addTearDown(() {
          if (!disposeGate.isCompleted) disposeGate.complete();
          webController.dispose();
        });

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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://example.com/tbp/kor2-1',
              webViewController: webController,
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Dialog is already popped while disposePlatformWebView is still pending!
        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(webController.disposeStarted, isTrue);
        expect(webController.disposeCompleted, isFalse);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        disposeGate.complete();
        await tester.pump(const Duration(milliseconds: 2500));
        expect(webController.disposeCompleted, isTrue);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      'Title-bar Flutter focus Esc consumes KeyDown/Repeat/KeyUp, arms blackout, and keeps CloudDock sub-window open',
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
        await _pumpUntilSubWindowMounted(tester);

        final ctx = tester.element(find.byKey(const Key('bodock_sub_window_content')));
        unawaited(
          showDialog<void>(
            context: ctx,
            builder: (_) => BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://example.com/tbp/kor2-1',
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        // Click the viewer title bar / URL SelectableText so Flutter owns focus inside Dialog.
        await tester.tap(find.text('Kor2-1.tbp'));
        await tester.pump();

        // Press Esc across all phases (KeyDown -> KeyRepeat -> KeyUp).
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isTrue);
        await tester.pump(const Duration(milliseconds: 20));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 20));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        // Delayed follow-up Esc 1.0s later must still be blocked by blackout.
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(const Key('bodock_sub_window_content')), findsOneWidget);
        expect(subWindowClosedCount, 0);

        // After blackout expires, sub-window remains alive and no tokens leaked.
        await tester.pump(const Duration(milliseconds: 2500));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
      },
    );

    testWidgets(
      'PR #178: WebView2 Escape bridge registers on document creation (before onPageFinished) and closes TBP on 1st Esc',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final webCtrl = BodockNativeWebViewController();
        addTearDown(webCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_tbp_early_esc'),
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (_) => BodockTbpViewerDialog(
                          title: '초기 Esc 브리지 테스트',
                          url: 'https://example.com/tbp-early-esc',
                          webViewController: webCtrl,
                          onOpenExternal: () async {},
                        ),
                      );
                    },
                    child: const Text('열기'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open_tbp_early_esc')));
        // Pump once without waiting for onPageFinished
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);

        // Escape bridge must already be registered as a document-created script
        expect(webCtrl.registeredDocumentScripts, isNotEmpty);
        final regScript = webCtrl.registeredDocumentScripts.first;
        expect(regScript, contains('bodock_tbp_escape'));
        expect(regScript, contains('MutationObserver'));
        expect(regScript, contains("addEventListener('load'"));
        expect(regScript, contains("addEventListener('keyup'"));

        // 1st Esc via JS bridge before onPageFinished closes TBP immediately
        webCtrl.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(find.byKey(const Key('open_tbp_early_esc')), findsOneWidget);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isTrue);
      },
    );

    test(
      'PR #178: BodockNativeWebView registers addScriptToExecuteOnDocumentCreated before navigation and dHash iframe load binds immediately',
      () {
        final repoRoot = _findRepoRoot();
        final wvSrc = File(
          '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
        ).readAsStringSync();
        final addIdx = wvSrc.indexOf('addScriptToExecuteOnDocumentCreated');
        final loadUrlIdx = wvSrc.indexOf('await _controller.loadUrl(');
        expect(addIdx, greaterThan(0));
        expect(loadUrlIdx, greaterThan(addIdx));

        final dhashJs = BodockTbpDhashEngine.buildHashJsScript();
        expect(dhashJs, contains("frameEl.addEventListener('load'"));
        expect(
          dhashJs,
          contains('bindDocEvents(frameEl.contentDocument, frameEl.contentWindow, 0, 0)'),
        );
      },
    );
  });

  group('AH-2: CloudDock QR & kernel/hosting *.753210.xyz unification', () {
    test('cloudConnectPairUrl, preview QR, and portal URL all use clouddock.753210.xyz/connect', () {
      final pairUrl = BodockDomains.cloudConnectPairUrl(
        sessionId: 'bst_test123',
        challenge: 'chal456',
        schoolName: 'DemoSchool',
        deviceLabel: 'Room1',
        schoolId: 'demo_ALL',
        timestampMs: 1735000000000,
      );
      expect(pairUrl, startsWith('https://clouddock.753210.xyz/connect/?key=bst_test123'));
      expect(pairUrl, isNot(contains('web.app')));
      expect(pairUrl, isNot(contains('boardest-cloud-connect')));

      expect(
        BodockDomains.cloudConnectPreviewQrUrl,
        'https://clouddock.753210.xyz/connect/?key=preview',
      );
      expect(
        BodockDomains.cloudConnectPortalUrl,
        'https://clouddock.753210.xyz/connect/',
      );
      expect(BodockDomains.cdnHost, 'bdo.753210.xyz');
      expect(BodockDomains.cloudConnectPortalDisplay, 'clouddock.753210.xyz/connect');
      expect(BodockDomains.teacherConsoleHost, 'teach.753210.xyz');
    });

    test('Built-in mod-cloud manifest description and hosting QR pages have no user-facing web.app', () {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final cloud = manager.findModuleById('mod-cloud');
      expect(cloud, isNotNull);
      expect(cloud!.description, isNot(contains('web.app')));

      final repoRoot = _findRepoRoot();
      final bdmHtml = File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();
      expect(bdmHtml, contains('https://clouddock.753210.xyz/connect/?role=teacher'));
      expect(bdmHtml, isNot(contains('bdm.web.app')));
      expect(bdmHtml, isNot(contains('clouddock.web.app')));

      final connectHtml = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();
      expect(connectHtml, isNot(contains('bodock.web.app')));
    });
  });

  test(
    'PR #178: TBP close detaches Windows WebView2 texture BEFORE Navigator.pop and reclaims focus AFTER dispose',
    () {
      final dialogSrc = File(
        'lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();
      final webviewSrc = File(
        'lib/src/evc/bodock_native_webview.dart',
      ).readAsStringSync();

      // 1. _handleClosePressed must detach Windows texture before popping dialog
      final closeIdx = dialogSrc.indexOf('Future<void> _handleClosePressed(');
      final teardownIdx = dialogSrc.indexOf('Future<void> _teardownPlatformWebViewAfterPop(');
      expect(closeIdx, greaterThan(0));
      expect(teardownIdx, greaterThan(closeIdx));
      final closeBody = dialogSrc.substring(closeIdx, teardownIdx);
      expect(closeBody, contains('detachWindowsForBackgroundDispose()'));
      expect(
        closeBody.indexOf('detachWindowsForBackgroundDispose()'),
        lessThan(closeBody.indexOf('routeNav.pop()')),
      );

      // 2. _teardownPlatformWebViewAfterPop must await pending dispose BEFORE reclaimHostFocus
      final teardownEnd = dialogSrc.indexOf('Future<void> _onPageJumpSubmitted', teardownIdx);
      final teardownBody = dialogSrc.substring(teardownIdx, teardownEnd);
      expect(teardownBody, contains('awaitPendingWindowsDispose()'));
      expect(
        teardownBody.indexOf('awaitPendingWindowsDispose()'),
        lessThan(teardownBody.indexOf('reclaimHostFocus(blurDom: false)')),
      );

      // 3. PopScope(canPop: false) guards TBP dialog against DismissIntent bypass
      expect(dialogSrc, contains('PopScope('));
      expect(dialogSrc, contains('canPop: false'));

      // 4. BodockNativeWebViewController.dispose() must await _awaitTextureUnmountFrame before _enqueueWindowsDispose
      // Slice the whole dispose() body (not a fixed 600-char window) so the CEF
      // branch (_cefController / BodockTbpCloseDiag) can grow without pushing
      // the WebView2 dispose wiring out of the pinned slice.
      final dispIdx = webviewSrc.indexOf('void dispose() {');
      expect(dispIdx, greaterThan(0));
      final dispEnd = webviewSrc.indexOf('\n  }\n', dispIdx);
      expect(dispEnd, greaterThan(dispIdx));
      final dispBody = webviewSrc.substring(dispIdx, dispEnd);
      expect(dispBody, contains('_awaitTextureUnmountFrame().then((_) => _enqueueWindowsDispose(wc))'));
    },
  );

  testWidgets(
    'PR #178: TBP title-bar focus + single Esc closes ONLY TBP dialog and never closes host sub-window',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      BodockModalOverlayRegistry.instance.resetForTest();
      final webCtrl = BodockNativeWebViewController();
      webCtrl.headlessJsEvaluator = (_) async => null;
      addTearDown(webCtrl.dispose);

      var hostClosed = false;
      final hostNavKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: hostNavKey,
          home: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event.logicalKey == LogicalKeyboardKey.escape &&
                  event is KeyDownEvent &&
                  !BodockModalOverlayRegistry.instance.isEscapeBlocked) {
                hostClosed = true;
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: const Scaffold(body: Text('CloudDock SubWindow Host')),
          ),
        ),
      );
      await tester.pump();

      unawaited(
        showDialog<void>(
          context: hostNavKey.currentContext!,
          builder: (_) => BodockTbpViewerDialog(
            title: 'Kor2-1.tbp',
            url: 'https://example.invalid/kor2-1.html',
            webViewController: webCtrl,
            onOpenExternal: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Click TBP title bar (simulating real-device Flutter focus)
      await tester.tap(find.text('Kor2-1.tbp'));
      await tester.pump();

      // Press Esc once (KeyDown + KeyUp)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsNothing);
      expect(find.text('CloudDock SubWindow Host'), findsOneWidget);
      expect(hostClosed, isFalse);
      expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isTrue);

      BodockModalOverlayRegistry.instance.resetForTest();
    },
  );
}

class _DelayedDisposeWebViewController extends BodockNativeWebViewController {
  _DelayedDisposeWebViewController(this._gate);

  final Future<void> _gate;
  bool disposeStarted = false;
  bool disposeCompleted = false;

  @override
  Future<void> disposePlatformWebView() async {
    disposeStarted = true;
    await _gate;
    disposeCompleted = true;
    await super.disposePlatformWebView();
  }
}
