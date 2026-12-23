import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/firebase.json').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  tearDown(() {
    BodockModalOverlayRegistry.clockNow = DateTime.now;
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('Track AC-1: TBP Esc 1-press close + CloudDock sub-window preservation', () {
    testWidgets(
      '(a)(b) 1st Esc closes only TBP dialog keeping CloudDock open; fresh Esc after settle closes sub-window',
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
            url: 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
            onOpenExternal: () async {},
          ),
        ),);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(BodockTbpViewerDialog), findsOneWidget);
        expect(BodockModalOverlayRegistry.instance.hasActiveOverlay, isTrue);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isTrue);

        // 1st Esc: closes ONLY TBP dialog, never CloudDock sub-window.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(subWindowClosedCount, 0);

        // Wait past post-frame, blackout (2s), and post-pop cooldown (1500ms) so fresh Esc works.
        await tester.pump(const Duration(milliseconds: 2000));
        expect(BodockModalOverlayRegistry.instance.hasActiveOverlay, isFalse);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);

        // Fresh Esc after TBP closed: now closes sub-window.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(subWindowClosedCount, 1);
      },
    );

    testWidgets(
      '(c) JS bridge bodock_tbp_escape closes TBP once without duplicate close or closing sub-window',
      (tester) async {
        _setDesktopViewport(tester);
        var subWindowClosedCount = 0;
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final controller = BodockNativeWebViewController();
        addTearDown(controller.dispose);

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
            url: 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
            onOpenExternal: () async {},
            webViewController: controller,
          ),
        ),);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Dispatch duplicate bodock_tbp_escape messages back-to-back.
        controller.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
        controller.dispatchJsMessage('{"type":"bodock_tbp_escape"}');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(BodockTbpViewerDialog), findsNothing);
        expect(subWindowClosedCount, 0);
      },
    );

    testWidgets(
      '(d) consecutive TBP open/close cycles do not leak modal overlay tokens',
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
              title: '반복 $i',
              url: 'https://example.com/book/$i',
              onOpenExternal: () async {},
            ),
          ),);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(BodockModalOverlayRegistry.instance.activeCount.value, 1);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
          }

        await tester.pump(const Duration(milliseconds: 2000));
        expect(BodockModalOverlayRegistry.instance.activeCount.value, 0);
        expect(BodockModalOverlayRegistry.instance.isEscapeBlocked, isFalse);
        expect(subWindowClosedCount, 0);
      },
    );

    test('(e) dHash JS & TBP dialog Escape bridge include iframe + stopImmediatePropagation', () {
      final dhashJs = BodockTbpDhashEngine.buildHashJsScript();
      expect(dhashJs, contains('bodock_tbp_escape'));
      expect(dhashJs, contains('stopImmediatePropagation'));
      expect(dhashJs, isNot(contains('background-color: #0F0E17 !important')));
      expect(dhashJs, contains('window.__bstCleanup'));

      final root = _repoRoot();
      final dialogSrc = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();
      expect(dialogSrc, contains('e.stopImmediatePropagation()'));
      expect(dialogSrc, contains('contentWindow'));
      expect(dialogSrc, contains('contentDocument'));
      expect(dialogSrc, contains('BodockModalOverlayRegistry.instance.acquire()'));
    });
  });

  group('Track AC-2: TBP repeated reopen stability, auto-reload, and 1st-click focus', () {
    testWidgets(
      '(a) 1st pointer down on page input immediately focuses it and accepts digits',
      (tester) async {
        _setDesktopViewport(tester);
        await tester.pumpWidget(
          MaterialApp(
            theme: bodockThemeData(),
            home: BodockTbpViewerDialog(
              title: '국어 2-1',
              url: 'https://example.com/kor2-1',
              onOpenExternal: () async {},
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final inputFinder = find.byKey(const Key('bodock_tbp_page_input'));
        expect(inputFinder, findsOneWidget);

        // Single tap (pointer down + up) should immediately focus the TextField.
        await tester.tap(inputFinder);
        await tester.pump();

        final tf = tester.widget<TextField>(inputFinder);
        expect(tf.focusNode?.hasFocus, isTrue);
        expect(tf.decoration?.focusedBorder, isA<OutlineInputBorder>());

        await tester.enterText(inputFinder, '120');
        await tester.pump();
        expect(tf.controller?.text, '120');
      },
    );

    testWidgets(
      '(b) first load error triggers 1x auto-reload; second error before finish shows retry UI and manual retry clears error',
      (tester) async {
        _setDesktopViewport(tester);
        final controller = BodockNativeWebViewController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: bodockThemeData(),
            home: BodockTbpViewerDialog(
              title: '국어 2-1',
              url: 'https://example.com/kor2-1',
              onOpenExternal: () async {},
              webViewController: controller,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // 1st error -> auto-reloads once (clears controller error immediately and shows toast).
        controller.reportError('시간 초과');
        expect(controller.lastError, isNull);
        await tester.pump();
        expect(find.byKey(const Key('bodock_native_webview_error')), findsNothing);

        // Verify terminal error UI & manual "다시 시도" recovery on BodockNativeWebView.
        var retryCalls = 0;
        final retryCtrl = BodockNativeWebViewController();
        addTearDown(retryCtrl.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: bodockThemeData(),
            home: Scaffold(
              body: BodockNativeWebView(
                controller: retryCtrl,
                initialUrl: 'https://example.com/kor2-1',
                onRetry: () => retryCalls++,
              ),
            ),
          ),
        );
        await tester.pump();
        retryCtrl.reportError('시간 초과');
        await tester.pump();
        expect(
          find.byKey(const Key('bodock_native_webview_retry_button')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('bodock_native_webview_retry_button')),
        );
        await tester.pump();
        expect(retryCalls, 1);
        expect(retryCtrl.lastError, isNull);
        expect(find.byKey(const Key('bodock_native_webview_error')), findsNothing);
      },
    );

    test('(c) AC-2 source contracts: dispose queue, _loadGeneration, .tbp cache, Win32 GUITHREADINFO', () {
      final root = _repoRoot();
      final wvSrc = File(
        '$root/packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
      ).readAsStringSync();
      expect(wvSrc, contains('_loadGeneration'));
      expect(wvSrc, contains('_disposeGeneration'));
      expect(wvSrc, contains('await wc.initialize().timeout('));
      expect(wvSrc, contains('BodockNativeWebViewController._enqueueWindowsDispose(wc)'));

      final pkgSrc = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_tbp_package_io.dart',
      ).readAsStringSync();
      expect(pkgSrc, contains("raw.toLowerCase().endsWith('.tbp')"));

      final cppSrc = File(
        '$root/apps/bodock_class/windows/runner/flutter_window.cpp',
      ).readAsStringSync();
      expect(cppSrc, contains('GUITHREADINFO'));
      expect(cppSrc, contains('GetGUIThreadInfo'));
    });
  });

  group('Track AC-3: Zero runtime fonts.gstatic.com fallback fetches on Flutter Web', () {
    test('all Flutter web apps configure fontFallbackBaseUrl and bundle Roboto + Noto Sans KR locally', () {
      final root = _repoRoot();
      for (final app in const <String>[
        'bodock_class',
        'bodock_teacher_web',
        'boteach',
      ]) {
        final bootstrap = File('$root/apps/$app/web/flutter_bootstrap.js');
        expect(bootstrap.existsSync(), isTrue, reason: '$app missing flutter_bootstrap.js');
        final bootText = bootstrap.readAsStringSync();
        expect(bootText, contains('fontFallbackBaseUrl'));
        expect(bootText, isNot(contains('fonts.gstatic.com')));

        final pubspec = File('$root/apps/$app/pubspec.yaml').readAsStringSync();
        expect(pubspec, contains('family: Roboto'), reason: '$app pubspec missing Roboto');
        expect(pubspec, contains('family: Noto Sans KR'), reason: '$app pubspec missing Noto Sans KR');
        expect(pubspec, contains('assets/fonts/NotoSansKR-Regular.otf'));

        final fontFile = File('$root/apps/$app/assets/fonts/NotoSansKR-Regular.otf');
        expect(fontFile.existsSync(), isTrue, reason: '$app missing bundled NotoSansKR-Regular.otf');
        expect(fontFile.lengthSync(), greaterThan(500 * 1024));
      }
    });

    test('BodockModuleSubWindowApp, boteach, and bodock_class secondary themes avoid bare Roboto default', () {
      final root = _repoRoot();
      final subWinSrc = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_module_sub_window_app.dart',
      ).readAsStringSync();
      expect(subWinSrc, contains('bodockThemeData()'));

      final boteachMain = File(
        '$root/apps/boteach/lib/main.dart',
      ).readAsStringSync();
      expect(boteachMain, contains('bodockThemeData()'));

      final workflow = File(
        '$root/.github/workflows/deploy-web.yml',
      ).readAsStringSync();
      expect(workflow, contains('"family":"Roboto"'));
      expect(workflow, contains('fontFallbackBaseUrl'));
    });
  });
}
