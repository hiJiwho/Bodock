import 'dart:convert';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _makeGradientRgba(
  int w,
  int h, {
  int delta = 0,
  bool invert = false,
}) {
  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 4;
      final base = ((x * 255) ~/ (w - 1) + (y * 127) ~/ (h - 1)) ~/ 2;
      final val = (invert ? (255 - base) : base) + delta;
      final c = val.clamp(0, 255);
      out[idx] = c;
      out[idx + 1] = c;
      out[idx + 2] = c;
      out[idx + 3] = 255;
    }
  }
  return out;
}

String _flipHexBits(String hex16, int bitCount) {
  final hi = int.parse(hex16.substring(0, 8), radix: 16);
  var lo = int.parse(hex16.substring(8, 16), radix: 16);
  for (var i = 0; i < bitCount && i < 32; i++) {
    lo ^= (1 << i);
  }
  return '${hi.toRadixString(16).padLeft(8, '0')}${lo.toRadixString(16).padLeft(8, '0')}';
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('TBP §3-2-D: 64-bit perceptual pageDhash64 & normalized ink anchoring', () {
    test('computeFromRgba is deterministic and tolerates +/-2% luminance noise (Hamming <= 6)', () {
      final base = _makeGradientRgba(72, 64);
      final noisy = _makeGradientRgba(72, 64, delta: 4); // ~1.6% luminance shift
      final h1 = BodockTbpPageDHash.computeFromRgba(base, 72, 64);
      final h2 = BodockTbpPageDHash.computeFromRgba(base, 72, 64);
      final hNoisy = BodockTbpPageDHash.computeFromRgba(noisy, 72, 64);

      expect(h1.length, 16);
      expect(h1, h2);
      expect(BodockTbpPageDHash.hammingDistance(h1, hNoisy), lessThanOrEqualTo(6));
    });

    test('resolvePageDhashMatch matches Hamming <= 6, rejects near 7..18, and returns none for > 18', () {
      const anchorHash = 'a5a5a5a5a5a5a5a5';
      const storedJson = '{"normalized":true,"strokes":[{"c":4278190080,"w":4,"p":[[0.1,0.2],[0.3,0.4]]}]}';
      final map = <String, String>{anchorHash: storedJson};

      // Exact match
      final exact = BodockTbpViewerStateData.resolvePageDhashMatch(anchorHash, map);
      expect(exact.status, 'exact');
      expect(exact.distance, 0);
      expect(exact.strokesJson, storedJson);

      // Same page slight shift (Hamming 4 <= 6)
      final closeHash = _flipHexBits(anchorHash, 4);
      final close = BodockTbpViewerStateData.resolvePageDhashMatch(closeHash, map);
      expect(close.status, 'hamming');
      expect(close.distance, 4);
      expect(close.strokesJson, storedJson);

      // Near candidate (Hamming 10 in 7..18) -> no auto-migration
      final nearHash = _flipHexBits(anchorHash, 10);
      final near = BodockTbpViewerStateData.resolvePageDhashMatch(nearHash, map);
      expect(near.status, 'near');
      expect(near.distance, 10);
      expect(near.strokesJson, isNull);

      // Different page (Hamming 24 > 18) -> empty/new page
      final diffHash = _flipHexBits(anchorHash, 24);
      final diff = BodockTbpViewerStateData.resolvePageDhashMatch(diffHash, map);
      expect(diff.status, 'none');
      expect(diff.distance, 24);
      expect(diff.strokesJson, isNull);
    });

    test('BodockPenController normalized export/import preserves relative coordinates across surface resize', () {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);

      ctrl.beginStroke(const Offset(250, 150));
      ctrl.appendPoint(const Offset(750, 450));
      ctrl.endStroke();

      final normalized = ctrl.exportNormalizedJson(const Size(1000, 600));
      final decoded = jsonDecode(normalized) as Map<String, dynamic>;
      expect(decoded['normalized'], isTrue);

      final restored = BodockPenController();
      addTearDown(restored.dispose);
      restored.importNormalizedJson(normalized, const Size(800, 480));

      expect(restored.strokes.length, 1);
      expect(restored.strokes.first.points.first.dx, closeTo(200.0, 0.01));
      expect(restored.strokes.first.points.first.dy, closeTo(120.0, 0.01));
      expect(restored.strokes.first.points.last.dx, closeTo(600.0, 0.01));
      expect(restored.strokes.first.points.last.dy, closeTo(360.0, 0.01));
    });

    test('importNormalizedJson remains backward-compatible with legacy pixel JSON & state data roundtrip', () {
      final legacyCtrl = BodockPenController();
      addTearDown(legacyCtrl.dispose);
      legacyCtrl.beginStroke(const Offset(42, 84));
      legacyCtrl.appendPoint(const Offset(100, 200));
      legacyCtrl.endStroke();
      final legacyJson = legacyCtrl.exportJson();

      final target = BodockPenController();
      addTearDown(target.dispose);
      target.importNormalizedJson(legacyJson, const Size(800, 480));
      expect(target.strokes.length, 1);
      expect(target.strokes.first.points.first, const Offset(42, 84));

      final state = BodockTbpViewerStateData(
        currentPage: 3,
        currentDhash: 'dhash_legacy',
        currentPageDhash64: '1234567890abcdef',
        pageStrokesJson: <int, String>{3: legacyJson},
        hashStrokesJson: <String, String>{'dhash_legacy': legacyJson},
        classHashStrokesJson: <String, String>{'기본::dhash_legacy': legacyJson},
        pageDhashStrokesJson: <String, String>{'1234567890abcdef': legacyJson},
      );
      final roundtrip = BodockTbpViewerStateData.fromJson(state.toJson());
      expect(roundtrip.currentPageDhash64, '1234567890abcdef');
      expect(roundtrip.pageDhashStrokesJson['1234567890abcdef'], legacyJson);
      expect(roundtrip.hashStrokesJson['dhash_legacy'], legacyJson);
      expect(roundtrip.pageStrokesJson[3], legacyJson);
    });

    test('BodockTbpHotspot.matchesPage prioritizes pageDhash64 (Hamming <= 6) and falls back cleanly', () {
      const base64 = 'fedcba9876543210';
      final spot = BodockTbpHotspot(
        id: 'hs_64',
        page: 2,
        dhash: 'dhash_old',
        pageDhash64: base64,
        rx: 0.01,
        ry: 0.99,
        title: '앵커 핀',
        url: 'https://example.com/anchor',
      );

      // Hamming <= 6 wins even if fast dhash/page changed
      expect(
        spot.matchesPage(99, 'dhash_different', currentPageDhash64: _flipHexBits(base64, 5)),
        isTrue,
      );
      // Hamming > 6 returns false when both pageDhash64 values are present
      expect(
        spot.matchesPage(2, 'dhash_old', currentPageDhash64: _flipHexBits(base64, 10)),
        isFalse,
      );
      // Fallback when currentPageDhash64 is omitted
      expect(spot.matchesPage(2, 'dhash_old'), isTrue);

      // Serialization preserves pageDhash64 and unclamped edge coordinates (0.01 / 0.99)
      final roundtrip = BodockTbpHotspot.fromJson(spot.toJson())!;
      expect(roundtrip.pageDhash64, base64);
      expect(roundtrip.rx, closeTo(0.01, 0.0001));
      expect(roundtrip.ry, closeTo(0.99, 0.0001));
    });
  });

  group('TBP §2-4 & G6: Right-click hotspot menu, pen secondary tap, iframe JS & KeyDown-only nav', () {
    test('dHash JS includes recursive iframe offset, 0..1 clamp, and KeyDown-only interceptNavKey (G1, G3, G6)', () {
      final js = BodockTbpDhashEngine.buildHashJsScript();
      expect(js, contains('w.frameElement'));
      expect(js, contains('fe.getBoundingClientRect()'));
      expect(js, contains('Math.max(0, Math.min(1, cx / vw))'));
      expect(js, contains('Math.max(0, Math.min(1, cy / vh))'));
      expect(js, isNot(contains('Math.max(0.02, Math.min(0.98')));
      // G6: requestNavigation is guarded by e.type === 'keydown'
      final navIdx = js.indexOf("type: 'requestNavigation'");
      expect(navIdx, greaterThan(0));
      final beforeNav = js.substring(navIdx - 260, navIdx);
      expect(beforeNav, contains("if (e.type === 'keydown')"));
    });

    testWidgets('hotspotContext opens showMenu and saves unclamped edge coordinates (G3, G4)', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final webCtrl = BodockNativeWebViewController();
      final penCtrl = BodockPenController();
      addTearDown(webCtrl.dispose);
      addTearDown(penCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockTbpViewerDialog(
              title: '테스트 교과서',
              url: 'https://example.com/tbp-ctx',
              webViewController: webCtrl,
              penController: penCtrl,
              onOpenExternal: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      webCtrl.dispatchJsMessage(
        jsonEncode({'type': 'hotspotContext', 'rx': 0.01, 'ry': 0.99}),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_tbp_ctx_add_hotspot')), findsOneWidget);
      expect(find.byKey(const Key('bodock_tbp_ctx_add_ink_note')), findsOneWidget);

      await tester.tap(find.byKey(const Key('bodock_tbp_ctx_add_hotspot')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('bodock_tbp_pin_title_input')),
        '가장자리 핀',
      );
      await tester.enterText(
        find.byKey(const Key('bodock_tbp_pin_url_input')),
        'https://example.com/edge',
      );
      await tester.tap(find.byKey(const Key('bodock_tbp_pin_save_button')));
      await tester.pumpAndSettle();

      final saved = await BodockTbpAnnotationStore.load('https://example.com/tbp-ctx');
      expect(saved.hotspots.length, 1);
      expect(saved.hotspots.first.rx, closeTo(0.01, 0.0001));
      expect(saved.hotspots.first.ry, closeTo(0.99, 0.0001));
    });

    testWidgets('pen mode secondary click opens context menu without starting stroke (G2, G5)', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final webCtrl = BodockNativeWebViewController();
      final penCtrl = BodockPenController();
      addTearDown(webCtrl.dispose);
      addTearDown(penCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockTbpViewerDialog(
              title: '펜모드 우클릭 테스트',
              url: 'https://example.com/tbp-pen-ctx',
              webViewController: webCtrl,
              penController: penCtrl,
              onOpenExternal: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to pen drawing mode
      await tester.tap(find.byKey(const Key('bodock_tbp_input_mode_pen')));
      await tester.pumpAndSettle();

      final penCenter = tester.getCenter(find.byKey(const Key('bodock_tbp_pen_overlay')));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.down(penCenter);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_tbp_ctx_add_hotspot')), findsOneWidget);
      expect(penCtrl.strokes, isEmpty);
    });
  });
}
