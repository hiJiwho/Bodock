import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _compileTestBdm({
  required String moduleId,
  required String packageName,
  required String dartSource,
}) {
  final compiler = Compiler()
    ..addPlugin(flutterEvalPlugin)
    ..addPlugin(const BodockEvalPlugin.compileOnly());
  final program = compiler.compile({
    packageName: {'main.dart': dartSource},
  });
  final rawBytecode = program.write();
  return BodockModuleCrypto.encrypt(
    plaintext: Uint8List.fromList(rawBytecode),
    moduleId: moduleId,
  );
}

void main() {
  group('Web .BDM dart_eval runtime & cache round-trip', () {
    test('BodockAbSlotStore.web persists and restores encrypted .BDM bytes across instances', () async {
      final store1 = BodockAbSlotStore.web();
      await store1.init();

      final encrypted = _compileTestBdm(
        moduleId: 'web-cache-demo',
        packageName: 'web_cache_demo',
        dartSource: '''
String ping() => 'pong-web-cache';
''',
      );

      final updated = await store1.silentAbUpdate(
        moduleId: 'web-cache-demo',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: encrypted,
        skipIfInUse: false,
      );
      expect(updated, isTrue);

      // Re-instantiate a fresh web slot store to simulate reload from IndexedDB/cache.
      final store2 = BodockAbSlotStore.web();
      await store2.init();
      final rec = store2.getRecord('web-cache-demo');
      expect(rec, isNotNull);
      expect(rec!.activeVersion, '1.0.0');

      final restoredBytes = await store2.readActiveBytecode('web-cache-demo');
      expect(restoredBytes, isNotNull);
      expect(restoredBytes!.isNotEmpty, isTrue);
    });

    testWidgets('executes both buildRoot and buildWidget with Container/Icon/Material/TextStyle bindings', (tester) async {
      final store = BodockAbSlotStore.web();
      await store.init();
      final bridge = BodockRootBridge();
      final runtime = BodockEvcRuntime(abStore: store, bridge: bridge);

      final encrypted = _compileTestBdm(
        moduleId: 'web-ui-demo',
        packageName: 'web_ui_demo',
        dartSource: '''
import 'package:flutter/widgets.dart';
import 'package:bodock_root/bridge.dart';

Widget buildRoot() {
  return bodockMaterial(
    0xFF141824,
    2.0,
    12.0,
    bodockContainer(
      0xFF1E293B,
      12.0,
      8.0,
      bodockStyledText('Web BDM Body OK', 16.0, 0xFFFFFFFF, true),
    ),
  );
}

Widget buildWidget() {
  return bodockContainer(
    0xFF0F172A,
    8.0,
    10.0,
    bodockIcon(0xe88a, 24.0, 0xFF00F5D4),
  );
}
''',
      );

      await store.silentAbUpdate(
        moduleId: 'web-ui-demo',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: encrypted,
        skipIfInUse: false,
      );

      final bodyWidget = await runtime.buildModuleWidget(
        moduleId: 'web-ui-demo',
        libraryUri: 'package:web_ui_demo/main.dart',
      );
      expect(bodyWidget, isNotNull);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: bodyWidget!)));
      expect(find.text('Web BDM Body OK'), findsOneWidget);
      expect(find.byType(Material), findsWidgets);
      expect(find.byType(Container), findsWidgets);

      final homeWidget = await runtime.buildModuleHomeWidget(
        moduleId: 'web-ui-demo',
        libraryUri: 'package:web_ui_demo/main.dart',
        spanX: 2,
        spanY: 2,
      );
      expect(homeWidget, isNotNull);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: homeWidget!)));
      expect(find.byType(Icon), findsOneWidget);
    });

    test('surfaces runtime exceptions via result.error and lastErrorFor without swallowing', () async {
      final store = BodockAbSlotStore.web();
      await store.init();
      final bridge = BodockRootBridge();
      final runtime = BodockEvcRuntime(abStore: store, bridge: bridge);

      final encrypted = _compileTestBdm(
        moduleId: 'web-err-demo',
        packageName: 'web_err_demo',
        dartSource: '''
String buildRoot() {
  throw 'intentional-web-eval-failure';
}
''',
      );

      await store.silentAbUpdate(
        moduleId: 'web-err-demo',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: encrypted,
        skipIfInUse: false,
      );

      final widget = await runtime.buildModuleWidget(
        moduleId: 'web-err-demo',
        libraryUri: 'package:web_err_demo/main.dart',
      );
      expect(widget, isNull);
      expect(runtime.lastErrorFor('web-err-demo'), contains('intentional-web-eval-failure'));
    });
  });
}
