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

  group('Web popup custom titlebar removal regression', () {
    testWidgets(
      'does NOT render BodockCustomTitleBar, maximize, close, minimize, or back button when chromeHidden is true',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              chromeHidden: true,
              isMaximized: false,
              canFullscreen: true,
              onToggleMaximize: () {},
              onClose: () {},
              body: const Center(
                key: Key('popup_module_body'),
                child: Text('Popup Body'),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('bodock_titlebar')), findsNothing);
        expect(find.byKey(const Key('bodock_titlebar_maximize')), findsNothing);
        expect(find.byKey(const Key('bodock_titlebar_close')), findsNothing);
        expect(find.byKey(const Key('popup_module_body')), findsOneWidget);

        // Strictly NO minimize or back button
        expect(find.byTooltip('최소화'), findsNothing);
        expect(find.byIcon(Icons.minimize), findsNothing);
        expect(find.byIcon(Icons.minimize_rounded), findsNothing);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byIcon(Icons.arrow_back), findsNothing);
        expect(find.byIcon(Icons.arrow_back_ios), findsNothing);
        expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
        expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
        expect(find.byTooltip('Back'), findsNothing);
        expect(find.byTooltip('뒤로'), findsNothing);
      },
    );

    testWidgets(
      'does NOT render BodockCustomTitleBar regardless of chromeHidden or canFullscreen false',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              chromeHidden: false,
              isMaximized: true,
              canFullscreen: false,
              onToggleMaximize: null,
              onClose: () {},
              body: const Center(
                key: Key('popup_module_body_2'),
                child: Text('Popup Body 2'),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('bodock_titlebar')), findsNothing);
        expect(find.byKey(const Key('bodock_titlebar_maximize')), findsNothing);
        expect(find.byKey(const Key('bodock_titlebar_close')), findsNothing);
        expect(find.byKey(const Key('popup_module_body_2')), findsOneWidget);

        expect(find.byTooltip('최소화'), findsNothing);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byTooltip('뒤로'), findsNothing);
      },
    );
  });
}
