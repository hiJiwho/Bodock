import 'package:bodock_class/screens/bodock_class_shell.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const testModule = BodockModuleManifest(
    id: 'mod-clock',
    name: 'ClockDock',
    version: kBodockAppVersion,
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
  );

  group('Web popup custom titlebar (chrome=0 regression)', () {
    testWidgets(
      'renders 40px BodockCustomTitleBar with maximize & close when chrome=0, and no minimize or back button',
      (tester) async {
        var maximizeTapped = false;
        var closeTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              chromeHidden: true,
              isMaximized: false,
              canFullscreen: true,
              onToggleMaximize: () => maximizeTapped = true,
              onClose: () => closeTapped = true,
              body: const Center(
                key: Key('popup_module_body'),
                child: Text('Popup Body'),
              ),
            ),
          ),
        );

        final barFinder = find.byKey(const Key('bodock_titlebar'));
        final maxFinder = find.byKey(const Key('bodock_titlebar_maximize'));
        final closeFinder = find.byKey(const Key('bodock_titlebar_close'));

        expect(barFinder, findsOneWidget);
        expect(maxFinder, findsOneWidget);
        expect(closeFinder, findsOneWidget);
        expect(tester.getSize(barFinder).height, 40);

        expect(
          find.text(bodockDisplayName(testModule.id, fallback: testModule.name)),
          findsOneWidget,
        );
        expect(find.byKey(const Key('popup_module_body')), findsOneWidget);

        // Tooltips for maximize + close
        expect(find.byTooltip('최대화'), findsOneWidget);
        expect(find.byTooltip('복원'), findsNothing);
        expect(find.byTooltip('닫기 (Esc)'), findsOneWidget);

        // Strictly NO minimize button
        expect(find.byTooltip('최소화'), findsNothing);
        expect(find.byIcon(Icons.minimize), findsNothing);
        expect(find.byIcon(Icons.minimize_rounded), findsNothing);

        // Strictly NO back button
        expect(find.byType(BackButton), findsNothing);
        expect(find.byIcon(Icons.arrow_back), findsNothing);
        expect(find.byIcon(Icons.arrow_back_ios), findsNothing);
        expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
        expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
        expect(find.byTooltip('Back'), findsNothing);
        expect(find.byTooltip('뒤로'), findsNothing);

        // Callbacks
        await tester.tap(maxFinder);
        await tester.pump();
        expect(maximizeTapped, isTrue);

        await tester.tap(closeFinder);
        await tester.pump();
        expect(closeTapped, isTrue);
      },
    );

    testWidgets(
      'shows restore tooltip when isMaximized is true and chrome=0',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              chromeHidden: true,
              isMaximized: true,
              canFullscreen: true,
              onToggleMaximize: () {},
              onClose: () {},
              body: const SizedBox.shrink(),
            ),
          ),
        );

        expect(find.byKey(const Key('bodock_titlebar')), findsOneWidget);
        expect(find.byKey(const Key('bodock_titlebar_maximize')), findsOneWidget);
        expect(find.byKey(const Key('bodock_titlebar_close')), findsOneWidget);
        expect(find.byTooltip('복원'), findsOneWidget);
        expect(find.byTooltip('최대화'), findsNothing);
      },
    );

    testWidgets(
      'keeps titlebar and close when fullscreen is unsupported (canFullscreen: false)',
      (tester) async {
        var closeTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              chromeHidden: true,
              isMaximized: false,
              canFullscreen: false,
              onToggleMaximize: null,
              onClose: () => closeTapped = true,
              body: const SizedBox.shrink(),
            ),
          ),
        );

        final barFinder = find.byKey(const Key('bodock_titlebar'));
        expect(barFinder, findsOneWidget);
        expect(tester.getSize(barFinder).height, 40);
        expect(find.byKey(const Key('bodock_titlebar_maximize')), findsNothing);
        expect(find.byKey(const Key('bodock_titlebar_close')), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_titlebar_close')));
        await tester.pump();
        expect(closeTapped, isTrue);
      },
    );
  });
}
