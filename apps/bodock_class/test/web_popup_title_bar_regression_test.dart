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

  group('Web popup scaffold removes custom titlebar (desktop-only policy)', () {
    for (final chromeHidden in [true, false]) {
      for (final canFullscreen in [true, false]) {
        testWidgets(
          'renders only body without bodock_titlebar/maximize/close/minimize/back (chromeHidden=$chromeHidden, canFullscreen=$canFullscreen)',
          (tester) async {
            await tester.pumpWidget(
              MaterialApp(
                home: buildBodockWebPopupScaffold(
                  module: testModule,
                  chromeHidden: chromeHidden,
                  isMaximized: false,
                  canFullscreen: canFullscreen,
                  onToggleMaximize: canFullscreen ? () {} : null,
                  onClose: () {},
                  body: const Center(
                    key: Key('popup_module_body'),
                    child: Text('Popup Body'),
                  ),
                ),
              ),
            );

            // Body is visible
            expect(find.byKey(const Key('popup_module_body')), findsOneWidget);
            expect(find.text('Popup Body'), findsOneWidget);

            // Custom titlebar & maximize/close buttons must NOT be rendered on web popup
            expect(find.byKey(const Key('bodock_titlebar')), findsNothing);
            expect(find.byKey(const Key('bodock_titlebar_maximize')), findsNothing);
            expect(find.byKey(const Key('bodock_titlebar_close')), findsNothing);
            expect(find.byTooltip('최대화'), findsNothing);
            expect(find.byTooltip('복원'), findsNothing);
            expect(find.byTooltip('닫기 (Esc)'), findsNothing);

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
          },
        );
      }
    }

    testWidgets(
      'provides ScaffoldMessenger so PenDock save snackbar renders inside web popup',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: buildBodockWebPopupScaffold(
              module: testModule,
              onClose: () {},
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    key: const Key('popup_save_trigger'),
                    onPressed: () {
                      ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                        const SnackBar(content: Text('판서를 저장했습니다 (1쪽)')),
                      );
                    },
                    child: const Text('저장'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('popup_save_trigger')));
        await tester.pump();
        expect(find.text('판서를 저장했습니다 (1쪽)'), findsOneWidget);
      },
    );
  });
}
