import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kTestTbpUrl =
    'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BodockTbpDhashEngine unit tests', () {
    test('parses dhashResult, requestNavigation, hotspotContext, and ignores invalid JSON',
        () {
      final hashes = <String>[];
      final navs = <bool>[];
      final contexts = <(double, double)>[];

      final engine = BodockTbpDhashEngine(
        onDhashChanged: hashes.add,
        onNavigationRequested: navs.add,
        onWebContextMenu: (rx, ry) => contexts.add((rx, ry)),
        isWebOverride: false,
      );
      addTearDown(engine.dispose);

      engine.onDhashMessage('not valid json');
      engine.onDhashMessage(jsonEncode({'type': 'dhashResult', 'hash': ''}));
      engine.onDhashMessage(
        jsonEncode({'type': 'dhashResult', 'hash': 'page_1'}),
      );
      // Duplicate hash should not re-trigger
      engine.onDhashMessage(
        jsonEncode({'type': 'dhashResult', 'hash': 'page_1'}),
      );
      engine.onDhashMessage(
        jsonEncode({'type': 'dhashResult', 'hash': 'ebook_p2'}),
      );
      engine.onDhashMessage(
        jsonEncode({'type': 'requestNavigation', 'isNext': true}),
      );
      engine.onDhashMessage(
        jsonEncode({'type': 'requestNavigation', 'isNext': false}),
      );
      engine.onDhashMessage(
        jsonEncode({'type': 'hotspotContext', 'rx': 0.35, 'ry': 0.62}),
      );
      // Out-of-bounds clamped
      engine.onDhashMessage(
        jsonEncode({'type': 'hotspotContext', 'rx': 2.0, 'ry': -0.5}),
      );

      expect(hashes, ['page_1', 'ebook_p2']);
      expect(engine.currentDhash, 'ebook_p2');
      expect(engine.knownHashes, containsAll(['page_1', 'ebook_p2']));
      expect(navs, [true, false]);
      expect(contexts, [(0.35, 0.62), (1.0, 0.0)]);
    });

    test('hammingDistance handles 64-bit hex, non-hex strings, and length mismatch',
        () {
      expect(
        BodockTbpDhashEngine.hammingDistance(
          'ffffffffffffffff',
          'fffffffffffffffe',
        ),
        1,
      );
      expect(
        BodockTbpDhashEngine.hammingDistance(
          'ffffffffffffffff',
          '0000000000000000',
        ),
        64,
      );
      expect(BodockTbpDhashEngine.hammingDistance('page_1', 'page_2'), 1);
      expect(BodockTbpDhashEngine.hammingDistance('short', 'much_longer'), 9999);
    });

    test('tryParsePageNumber extracts page numbers from Boardest hash tokens',
        () {
      expect(BodockTbpDhashEngine.tryParsePageNumber('page_12'), 12);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ebook_p7'), 7);
      expect(BodockTbpDhashEngine.tryParsePageNumber('canva_p3'), 3);
      expect(BodockTbpDhashEngine.tryParsePageNumber('frame_p4'), 4);
      expect(BodockTbpDhashEngine.tryParsePageNumber('web_page_2'), 2);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_viewer_5_m1_s2'), 5);
      expect(BodockTbpDhashEngine.tryParsePageNumber('dhash_987654'), isNull);
    });

    test('buildHashJsScript posts to both WebView2 and BodockNativeChannel', () {
      final script = BodockTbpDhashEngine.buildHashJsScript();
      expect(script, contains('window.chrome.webview.postMessage'));
      expect(script, contains('window.BodockNativeChannel.postMessage'));
      expect(script, contains('sync1536Scale'));
      expect(script, contains('w.Ui && w.Ui.now'));
      expect(script, contains('canva.com'));
      expect(script, contains('.viewer-page-number'));
      expect(script, contains('hotspotContext'));
      expect(script, contains('requestNavigation'));
    });

    test('navigatePage enforces 350ms cooldown and injects arrow/pageUpDown scripts',
        () async {
      final evaluated = <String>[];
      final webCtrl = BodockNativeWebViewController()
        ..headlessJsEvaluator = (script) async {
          evaluated.add(script);
          return null;
        };
      addTearDown(webCtrl.dispose);

      final engine = BodockTbpDhashEngine(
        onDhashChanged: (_) {},
        pollingInterval: const Duration(hours: 1),
        isWebOverride: false,
      );
      addTearDown(engine.dispose);

      engine.attachController(webCtrl);
      await Future<void>.delayed(Duration.zero);
      expect(evaluated.length, 1); // Initial hash JS injection

      // First navigatePage (arrow)
      await engine.navigatePage(isNext: true, pageTurnMode: 'arrow');
      expect(evaluated.length, 2);
      expect(evaluated.last, contains("key: 'ArrowRight'"));
      expect(evaluated.last, contains('keyCode: 39'));

      // Immediate second call within 350ms must be suppressed by cooldown
      await engine.navigatePage(isNext: true, pageTurnMode: 'arrow');
      expect(evaluated.length, 2);

      // After cooldown, pageUpDown mode injects PageUp
      await Future<void>.delayed(const Duration(milliseconds: 380));
      await engine.navigatePage(isNext: false, pageTurnMode: 'pageUpDown');
      final navScripts =
          evaluated.where((s) => s.contains("KeyboardEvent('keydown'")).toList();
      expect(navScripts.length, 2);
      expect(navScripts.first, contains("key: 'ArrowRight'"));
      expect(navScripts.last, contains("key: 'PageUp'"));
      expect(navScripts.last, contains('keyCode: 33'));

      // Dispose clears timer safely
      engine.dispose();
      expect(engine.isDisposed, isTrue);
    });

    test('stepWebVirtualPage steps virtual pages forward and backward', () {
      final seen = <String>[];
      final engine = BodockTbpDhashEngine(
        onDhashChanged: seen.add,
        isWebOverride: true,
      );
      addTearDown(engine.dispose);

      engine.stepWebVirtualPage(1);
      engine.stepWebVirtualPage(1);
      engine.stepWebVirtualPage(-1);
      engine.stepWebVirtualPage(-1);
      engine.stepWebVirtualPage(-1); // clamps at page 1 ('default')

      expect(seen, ['web_page_2', 'web_page_3', 'web_page_2', 'default']);
    });
  });

  group('BodockTbpViewerDialog Boardest integration tests', () {
    test('BodockTbpViewerStateData preserves backward compatibility with v1 JSON',
        () {
      final v1Json = <String, dynamic>{
        'currentPage': 3,
        'pages': {'3': '[]'},
        'bookmarks': [
          {'page': 3, 'label': '3 쪽', 'createdAtMs': 123},
        ],
        'hotspots': [
          {
            'id': 'legacy_hs',
            'page': 3,
            'pageHash': 'ffffffffffffffff',
            'title': '기존 자료',
            'url': 'https://example.com/old.pdf',
          },
        ],
      };
      final data = BodockTbpViewerStateData.fromJson(v1Json);
      expect(data.currentPage, 3);
      expect(data.currentDhash, '');
      expect(data.hashStrokesJson, isEmpty);
      expect(data.hotspots.single.hasPinPosition, isFalse);
      expect(data.hotspots.single.matchesPage(3, null), isTrue);
      expect(
        data.hotspots.single.matchesPage(99, 'fffffffffffffffe'),
        isTrue,
      );
    });

    testWidgets(
      'JS dhashResult swaps per-hash strokes and hotspotContext adds a tappable relative pin',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);
        final webCtrl = BodockNativeWebViewController();
        addTearDown(webCtrl.dispose);
        final openedHotspots = <String>[];

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: 'Boardest dHash 테스트',
                url: _kTestTbpUrl,
                penController: penCtrl,
                webViewController: webCtrl,
                onOpenExternal: () async {},
                onOpenHotspotUrl: (url) async {
                  openedHotspots.add(url);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Simulate JS detecting page_1
        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'dhashResult', 'hash': 'dhash_111'}),
        );
        await tester.pumpAndSettle();
        expect(find.text('dhash_111'), findsOneWidget);

        // Draw 1 stroke on dhash_111
        await tester.tap(find.byKey(const Key('bodock_tbp_mode_toggle_button')));
        await tester.pumpAndSettle();
        final center = tester.getCenter(
          find.byKey(const Key('bodock_tbp_pen_overlay')),
        );
        await tester.dragFrom(center, const Offset(80, 50));
        await tester.pumpAndSettle();
        expect(penCtrl.strokes.length, 1);

        // 2. Switch back to interaction mode and open hotspot pin modal via JS contextmenu
        await tester.tap(find.byKey(const Key('bodock_tbp_mode_toggle_button')));
        await tester.pumpAndSettle();
        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'hotspotContext', 'rx': 0.35, 'ry': 0.42}),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_tbp_ctx_add_hotspot')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_ctx_add_hotspot')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_tbp_hotspot_pin_dialog')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_pin_title_input')),
          '탐구 활동지',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_pin_url_input')),
          'https://example.com/activity.pdf',
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_pin_save_button')));
        await tester.pumpAndSettle();

        // Pin should be visible on dhash_111 and tappable
        expect(find.text('탐구 활동지'), findsWidgets);
        final pinFinder = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>)
                  .value
                  .startsWith('bodock_tbp_hotspot_pin_'),
        );
        expect(pinFinder, findsOneWidget);
        await tester.tap(pinFinder);
        await tester.pumpAndSettle();
        expect(openedHotspots, ['https://example.com/activity.pdf']);

        // 3. Simulate JS detecting another unparsed fast hash (dhash_222)
        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'dhashResult', 'hash': 'dhash_222'}),
        );
        await tester.pumpAndSettle();
        expect(find.text('dhash_222'), findsOneWidget);
        expect(penCtrl.strokes.length, 0);
        expect(pinFinder, findsNothing);

        // 4. Return to dhash_111 -> stroke AND hotspot pin restored!
        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'dhashResult', 'hash': 'dhash_111'}),
        );
        await tester.pumpAndSettle();
        expect(penCtrl.strokes.length, 1);
        expect(pinFinder, findsOneWidget);
      },
    );
  });

  group('Defect #4: Extended page number parsing & explicit JS page payload', () {
    test('tryParsePageNumber parses extended publisher page hash formats', () {
      expect(BodockTbpDhashEngine.tryParsePageNumber('page_12p'), 12);
      expect(BodockTbpDhashEngine.tryParsePageNumber('page_12_of_30'), 12);
      expect(BodockTbpDhashEngine.tryParsePageNumber('page_p7'), 7);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_study_14_m1_s2'), 14);
      expect(BodockTbpDhashEngine.tryParsePageNumber('hash_page_5'), 5);
      expect(BodockTbpDhashEngine.tryParsePageNumber('dhash_987654'), isNull);
    });

    test('onDhashMessage captures explicit numeric page even for opaque dhash', () {
      final hashes = <String>[];
      final engine = BodockTbpDhashEngine(
        onDhashChanged: hashes.add,
      );
      addTearDown(engine.dispose);

      engine.onDhashMessage('{"type":"dhashResult","hash":"dhash_111","page":5}');
      expect(hashes, ['dhash_111']);
      expect(engine.lastDetectedPage, 5);

      // Same hash but updated explicit page still notifies callback.
      engine.onDhashMessage('{"type":"dhashResult","hash":"dhash_111","page":6}');
      expect(hashes, ['dhash_111', 'dhash_111']);
      expect(engine.lastDetectedPage, 6);
    });
  });

  group('Surface QA 2nd-round TBP page tracking & navigation regressions', () {
    test('buildHashJsScript wires fast burst rescan, MutationObserver, iframe binding, and editable input guard', () {
      final script = BodockTbpDhashEngine.buildHashJsScript();
      expect(script, contains('window.__bstScheduleBurstCheck'));
      expect(script, contains('MutationObserver'));
      expect(script, contains('history.pushState'));
      expect(script, contains('isEditableTarget'));
      expect(script, contains("addEventListener('pointerup'"));
      expect(script, contains('window.checkPage(true)'));
      expect(script, contains('meta.content !== targetViewport'));
    });

    test('navigatePage generates guarded clickable selectors, viewer API probe, keydown+keyup, and gotoPage support', () async {
      final evaluated = <String>[];
      final webCtrl = BodockNativeWebViewController()
        ..headlessJsEvaluator = (script) async {
          evaluated.add(script);
          return null;
        };
      addTearDown(webCtrl.dispose);

      final engine = BodockTbpDhashEngine(
        onDhashChanged: (_) {},
        pollingInterval: const Duration(hours: 1),
        isWebOverride: false,
      );
      addTearDown(engine.dispose);

      engine.attachController(webCtrl);
      await Future<void>.delayed(Duration.zero);
      evaluated.clear();

      // Next page uses guarded selectors, viewer API, and keydown+keyup fallback
      await engine.navigatePage(isNext: true, pageTurnMode: 'pageUpDown');
      expect(evaluated.length, 1);
      final nextScript = evaluated.single;
      expect(nextScript, contains('isClickable'));
      expect(nextScript, contains('aria-disabled'));
      expect(nextScript, contains('tryViewerApi'));
      expect(nextScript, contains("KeyboardEvent('keydown'"));
      expect(nextScript, contains("KeyboardEvent('keyup'"));
      expect(nextScript, contains('window.__bstScheduleBurstCheck'));

      // Lightweight burst checks fire after 50ms without re-injecting full script
      await Future<void>.delayed(const Duration(milliseconds: 220));
      final lightChecks = evaluated
          .where((s) => s.contains('window.checkPage(false)'))
          .toList();
      expect(lightChecks.length, greaterThanOrEqualTo(2));
      expect(lightChecks.every((s) => !s.contains('sync1536Scale')), isTrue);

      // Direct targetPage jump (e.g. 160 + GO)
      await Future<void>.delayed(const Duration(milliseconds: 200));
      evaluated.clear();
      await engine.navigatePage(
        isNext: true,
        pageTurnMode: 'pageUpDown',
        targetPage: 160,
      );
      expect(evaluated.first, contains('var targetPage = 160;'));
      expect(evaluated.first, contains('tryGotoInput'));
    });

    testWidgets(
        'BodockTbpViewerDialog updates immediately from ui_home to ui_ebook_158_4003_1 without stale page drift',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final webCtrl = BodockNativeWebViewController();
      addTearDown(webCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockTbpViewerDialog(
              title: '국어 2-1',
              url: _kTestTbpUrl,
              webViewController: webCtrl,
              onOpenExternal: () async {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Home scene should not spuriously advance page number
      webCtrl.dispatchJsMessage(
        jsonEncode({'type': 'dhashResult', 'hash': 'ui_home'}),
      );
      await tester.pump();
      expect(find.byKey(const Key('bodock_tbp_dhash_label')), findsOneWidget);
      expect(find.text('ui_home'), findsOneWidget);

      // TOC jump to page 158 updates both page label and dHash label immediately
      webCtrl.dispatchJsMessage(
        jsonEncode({'type': 'dhashResult', 'hash': 'ui_ebook_158_4003_1'}),
      );
      await tester.pump();
      expect(find.text('158 쪽'), findsOneWidget);
      expect(find.text('ui_ebook_158_4003_1'), findsOneWidget);
    });
  });
}
