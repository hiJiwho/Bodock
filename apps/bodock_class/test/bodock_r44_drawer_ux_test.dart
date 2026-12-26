@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_class/widgets/aosp_popups.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

List<LauncherItem> _sampleDrawerApps() => const [
      LauncherItem(
        id: 1,
        title: 'Bodock 스토어',
        itemType: AospFavorites.itemTypeApplication,
        url: 'bodock://store',
        packageName: 'bodock.module.store',
        iconData: Icons.storefront_rounded,
      ),
      LauncherItem(
        id: 2,
        title: '타이머',
        itemType: AospFavorites.itemTypeApplication,
        url: 'bodock://module/mod-timer',
        packageName: 'bodock.module.timer',
        iconData: Icons.timer_rounded,
      ),
      LauncherItem(
        id: 3,
        title: '수업 메모',
        itemType: AospFavorites.itemTypeApplication,
        url: 'bodock://module/mod-notes',
        packageName: 'bodock.module.notes',
        iconData: Icons.note_alt_rounded,
      ),
    ];

Widget _buildDrawerHarness({
  required List<LauncherItem> apps,
  required ValueChanged<LauncherItem> onLaunch,
  required ValueChanged<LauncherItem> onPinToHome,
  void Function(LauncherItem, Offset)? onStartDragToHome,
  VoidCallback? onClose,
  VoidCallback? onOpenStore,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox.expand(
        child: AllAppsDrawer(
          apps: apps,
          settings: const LauncherVisualSettings(),
          onLaunch: onLaunch,
          onPinToHome: onPinToHome,
          onStartDragToHome: onStartDragToHome,
          onClose: onClose,
          onOpenStore: onOpenStore,
          showSuggestions: false,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R44-01 P1-A: AllAppsDrawer long-press threshold & gesture guards', () {
    testWidgets(
      'slow click (300ms and 400ms) launches app instead of opening context menu',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final launched = <int>[];
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (item) => launched.add(item.id),
            onPinToHome: (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final tileFinder = find.text('Bodock 스토어').first;
        expect(tileFinder, findsOneWidget);
        final center = tester.getCenter(tileFinder);

        // 300ms slow click (used to misfire at old 250ms threshold).
        final g1 = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 300));
        await g1.up();
        await tester.pump(const Duration(milliseconds: 80));

        expect(launched, [1]);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsNothing);

        // 400ms slow click (still safely below kLongPressTimeout 500ms).
        final g2 = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 400));
        await g2.up();
        await tester.pump(const Duration(milliseconds: 80));

        expect(launched, [1, 1]);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsNothing);
      },
    );

    testWidgets(
      'deliberate long-press (>= 500ms) opens context menu and does not launch',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final launched = <int>[];
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (item) => launched.add(item.id),
            onPinToHome: (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final tileFinder = find.text('Bodock 스토어').first;
        final center = tester.getCenter(tileFinder);

        final g = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 60));
        await g.up();
        await tester.pump(const Duration(milliseconds: 120));

        expect(launched, isEmpty);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsOneWidget);
      },
    );

    testWidgets(
      'pre-hold drag > 12dp cancels long-press timer and suppresses launch/menu',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final launched = <int>[];
        final dragged = <int>[];
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (item) => launched.add(item.id),
            onPinToHome: (_) {},
            onStartDragToHome: (item, _) => dragged.add(item.id),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final center = tester.getCenter(find.text('Bodock 스토어').first);
        final g = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 100));
        await g.moveBy(const Offset(0, 25)); // > 12dp slop before hold
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
        await g.up();
        await tester.pump(const Duration(milliseconds: 80));

        expect(launched, isEmpty);
        expect(dragged, isEmpty);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsNothing);
      },
    );

    testWidgets(
      'post-hold drag > 16dp hands off to home drag without opening menu',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final launched = <int>[];
        final dragged = <int>[];
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (item) => launched.add(item.id),
            onPinToHome: (_) {},
            onStartDragToHome: (item, _) => dragged.add(item.id),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final center = tester.getCenter(find.text('Bodock 스토어').first);
        final g = await tester.startGesture(center, kind: PointerDeviceKind.mouse);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        await g.moveBy(const Offset(24, 0)); // > 16dp drag handoff threshold
        await tester.pump(const Duration(milliseconds: 50));
        await g.up();
        await tester.pump(const Duration(milliseconds: 80));

        expect(dragged, [1]);
        expect(launched, isEmpty);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsNothing);
      },
    );

    testWidgets(
      'secondary mouse click opens context menu without launching app',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final launched = <int>[];
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (item) => launched.add(item.id),
            onPinToHome: (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final center = tester.getCenter(find.text('Bodock 스토어').first);
        final g = await tester.startGesture(
          center,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump(const Duration(milliseconds: 30));
        await g.up();
        await tester.pump(const Duration(milliseconds: 120));

        expect(launched, isEmpty);
        expect(find.byKey(const Key('all_apps_option_add_to_home')), findsOneWidget);
      },
    );
  });

  group('BDK-R44-01 P1-B: Popup anchor positioning & viewport clamping', () {
    testWidgets(
      'top-left tile in 1680x945 opens popup anchored near tile, not screen center',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (_) {},
            onPinToHome: (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final tileFinder = find.text('Bodock 스토어').first;
        final tileRect = tester.getRect(tileFinder);

        final g = await tester.startGesture(
          tileRect.center,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump(const Duration(milliseconds: 30));
        await g.up();
        await tester.pump(const Duration(milliseconds: 120));

        final menuItemFinder = find.byKey(const Key('all_apps_option_add_to_home'));
        expect(menuItemFinder, findsOneWidget);
        final menuRect = tester.getRect(menuItemFinder);

        // Must be anchored near the top-left tile, never drifting near center (840, 472).
        expect((menuRect.left - tileRect.left).abs(), lessThan(180.0));
        expect(menuRect.top, lessThan(tileRect.bottom + 140.0));
        expect(menuRect.left, lessThan(500.0));
        expect(menuRect.top, lessThan(450.0));
      },
    );

    testWidgets(
      'computeAospPopupPosition flips and clamps inside viewport margins at all corners',
      (tester) async {
        tester.view.physicalSize = const Size(1680, 945);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late BuildContext capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) {
                  capturedContext = ctx;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));

        const estSize = Size(220, 200);

        // Top-left anchor (~190, 213)
        final tl = computeAospPopupPosition(
          capturedContext,
          anchorGlobalRect: const Rect.fromLTWH(150, 170, 80, 86),
          estimatedMenuSize: estSize,
        );
        expect(tl.left, closeTo(150.0, 0.5));
        expect(tl.top, closeTo(256.0, 0.5));

        // Bottom-right anchor (near 1660, 920): must flip left & upward within 12px margin.
        final br = computeAospPopupPosition(
          capturedContext,
          anchorGlobalRect: const Rect.fromLTWH(1590, 850, 80, 86),
          estimatedMenuSize: estSize,
        );
        expect(br.left, greaterThanOrEqualTo(kAospPopupViewportMargin));
        expect(
          br.left + estSize.width,
          lessThanOrEqualTo(1680.0 - kAospPopupViewportMargin + 0.5),
        );
        expect(br.top, greaterThanOrEqualTo(kAospPopupViewportMargin));
        expect(
          br.top + estSize.height,
          lessThanOrEqualTo(945.0 - kAospPopupViewportMargin + 0.5),
        );
        expect(br.top, lessThan(850.0)); // flipped above the tile
      },
    );

    testWidgets(
      'computeAospPopupPosition uses overlay-local coordinates when overlay is offset',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late BuildContext anchorCtx;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Padding(
              padding: const EdgeInsets.only(left: 120, top: 80),
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => Stack(
                    children: [
                      Positioned(
                        left: 40,
                        top: 50,
                        width: 90,
                        height: 100,
                        child: Builder(
                          builder: (ctx) {
                            anchorCtx = ctx;
                            return const SizedBox.expand();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));

        final pos = computeAospPopupPosition(
          anchorCtx,
          anchorContext: anchorCtx,
          estimatedMenuSize: const Size(200, 180),
        );

        // Overlay-local left should be 40 (NOT 120 + 40 = 160), top should be 150 (NOT 80 + 150 = 230).
        expect(pos.left, closeTo(40.0, 0.5));
        expect(pos.top, closeTo(150.0, 0.5));
      },
    );
  });

  group('BDK-R44-01 A11y & Keyboard', () {
    testWidgets(
      'drawer tile exposes Semantics button and app label',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();

        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (_) {},
            onPinToHome: (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        final tileSemantics = find.ancestor(
          of: find.text('Bodock 스토어').first,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.button == true,
          ),
        );
        expect(tileSemantics, findsAtLeastNWidgets(1));
        final semanticsWidget = tester.widget<Semantics>(tileSemantics.first);
        expect(semanticsWidget.properties.label, contains('Bodock 스토어'));
        expect(semanticsWidget.properties.hintOverrides?.onLongPressHint, '옵션 메뉴 열기');
        semanticsHandle.dispose();
      },
    );

    testWidgets(
      'Escape key closes AllAppsDrawer via onClose',
      (tester) async {
        var closed = false;
        await tester.pumpWidget(
          _buildDrawerHarness(
            apps: _sampleDrawerApps(),
            onLaunch: (_) {},
            onPinToHome: (_) {},
            onClose: () => closed = true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.byKey(const Key('all_apps_search_field')));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 50));
        expect(closed, isTrue);
      },
    );
  });
}
