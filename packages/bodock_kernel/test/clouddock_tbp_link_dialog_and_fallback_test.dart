import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('CloudDock TBP link dialog & sys-cloud echo-stub fallback (S-1)', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_s1_tbp_test_');
      abStore = BodockAbSlotStore(tmpDir);
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets(
      'S-1a: falls back to built-in L0 when sys-cloud.saveTbpLink returns echo stub and persists alongside Kor2-1 in tbp_links.json',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final storePath = '${tmpDir.path}/tbp_links.json';
        final store = BodockTbpLinkStore(filePathOverride: storePath);
        await store.saveAll(<BodockTbpLink>[
          const BodockTbpLink(
            id: 'tbp_existing_kor21',
            title: 'Kor2-1',
            url: 'https://example.com/kor2-1',
            createdAtMs: 1700000000000,
          ),
        ]);

        // Simulate classroom-mode cloud-core .sys.BDM returning a generic echo stub
        // without `file` payload.
        evcRuntime.bridge.registerIpc('sys-cloud.saveTbpLink', (_) async {
          return jsonEncode(<String, dynamic>{
            'ok': true,
            'service': 'sys-cloud',
            'method': 'saveTbpLink',
          });
        });

        final manager = BodockModuleManager()
          ..configureTbpLinkStore(store)
          ..attachEvcRuntime(evcRuntime);
        await manager.initialize();
        addTearDown(manager.dispose);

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
              body: BodockModuleView(
                module: cloudModule,
                manager: manager,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Kor2-1'), findsOneWidget);

        // Open TBP link dialog
        await tester.tap(find.text('TBP 링크 추가'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsOneWidget);

        // S-1b: clicking title field focuses title input (not URL input).
        final titleField = find.byKey(const Key('bodock_tbp_title_input'));
        final urlField = find.byKey(const Key('bodock_tbp_url_input'));
        await tester.tap(titleField);
        await tester.pump();
        final titleWidget = tester.widget<TextField>(titleField);
        final urlWidget = tester.widget<TextField>(urlField);
        expect(titleWidget.focusNode?.hasFocus, isTrue);
        expect(urlWidget.focusNode?.hasFocus, isFalse);

        await tester.enterText(titleField, 'link1');
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
        expect(urlWidget.focusNode?.hasFocus, isTrue);

        await tester.enterText(urlField, 'https://example.com/tbp');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        // Dialog closes, new link appears in CloudDock list, and tbp_links.json has both Kor2-1 and link1.
        expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsNothing);
        expect(find.textContaining('link1'), findsOneWidget);
        expect(find.textContaining('Kor2-1'), findsOneWidget);

        final persisted = await store.loadLinks();
        expect(persisted.length, 2);
        expect(
          persisted.any(
            (e) => e.title == 'link1' && e.url == 'https://example.com/tbp',
          ),
          isTrue,
        );
        expect(persisted.any((e) => e.title == 'Kor2-1'), isTrue);
      },
    );
  });
}
