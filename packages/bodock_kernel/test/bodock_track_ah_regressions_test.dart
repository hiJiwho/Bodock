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

        // Cooldown expires cleanly with zero leaked tokens.
        await tester.pump(const Duration(milliseconds: 500));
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

        await tester.pump(const Duration(milliseconds: 900));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
        expect(subWindowClosedCount, 0);
      },
    );

    test('BodockModalOverlayRegistry default cooldown is 650ms for slow Windows teardown', () {
      expect(
        BodockModalOverlayRegistry.defaultReleaseCooldown,
        const Duration(milliseconds: 650),
      );
    });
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
}
