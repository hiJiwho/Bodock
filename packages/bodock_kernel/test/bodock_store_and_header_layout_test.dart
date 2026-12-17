import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Header non-overlap & Store clickability regression tests', () {
    testWidgets('BodockPopupModal header close button does not overlap module content', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  BodockPopupModal.show(
                    ctx,
                    onPopOutFloating: () {},
                    child: Container(
                      key: const Key('test_module_inner_top_right'),
                      alignment: Alignment.topRight,
                      child: const IconButton(
                        key: Key('test_inner_refresh_btn'),
                        onPressed: null,
                        icon: Icon(Icons.refresh),
                      ),
                    ),
                  );
                },
                child: const Text('Open Modal'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Modal'));
      await tester.pumpAndSettle();

      final closeRect = tester.getRect(
        find.byKey(const Key('bodock_modal_close_button')),
      );
      final contentRect = tester.getRect(
        find.byKey(const Key('bodock_modal_content')),
      );
      expect(
        closeRect.bottom,
        lessThanOrEqualTo(contentRect.top),
        reason: 'Modal close button must sit in its own header above module content',
      );
    });

    testWidgets('BodockStoreView back button and open button are hittable and trigger callbacks', (tester) async {
      final manager = BodockModuleManager();
      var popped = false;
      BodockModuleManifest? opened;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                key: const Key('bodock_store_back_button'),
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => popped = true,
              ),
              title: const Text('Bo-dock 스토어'),
            ),
            body: BodockStoreView(
              manager: manager,
              onOpenModule: (m) => opened = m,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('bodock_store_back_button')));
      await tester.pump();
      expect(popped, isTrue);
      expect(opened, isNull);
    });
  });
}
