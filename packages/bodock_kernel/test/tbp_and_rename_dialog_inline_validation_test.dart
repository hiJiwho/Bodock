import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('D-B2: TBP link dialog validates URL inline without losing user input', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'keeps TBP add dialog open with errorText and preserves title/url when URL is invalid',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager()
          ..tbpPrefsLoaderOverride = SharedPreferences.getInstance;
        addTearDown(manager.dispose);
        await tester.runAsync(() => manager.initialize());

        const cloudModule = BodockModuleManifest(
          id: 'mod-clouddock',
          name: 'CloudDock',
          version: '0.9.7',
          description: 'CloudDock',
          layer: BodockLayer.firstmod,
          entry: 'package:clouddock/main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                module: cloudModule,
                manager: manager,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_cloud_add_tbp_button')));
        await tester.pumpAndSettle();

        final titleField = find.byKey(const Key('bodock_tbp_title_input'));
        final urlField = find.byKey(const Key('bodock_tbp_url_input'));
        await tester.enterText(titleField, '내 교과서');
        await tester.enterText(urlField, 'not-a-valid-url');

        await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
        await tester.pumpAndSettle();

        // Dialog must remain open, show inline error, and keep entered values.
        expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsOneWidget);
        expect(find.text('유효한 http(s) TBP 링크를 입력해 주세요.'), findsOneWidget);
        expect(tester.widget<TextField>(titleField).controller?.text, '내 교과서');
        expect(tester.widget<TextField>(urlField).controller?.text, 'not-a-valid-url');

        // Fixing URL clears error and submits cleanly.
        await tester.enterText(urlField, 'https://example.com/fixed-tbp');
        await tester.pump();
        expect(find.text('유효한 http(s) TBP 링크를 입력해 주세요.'), findsNothing);

        await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsNothing);
        expect(find.textContaining('내 교과서'), findsOneWidget);
      },
    );
  });
}
