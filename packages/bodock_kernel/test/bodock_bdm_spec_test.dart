import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _compileFlutterBdm({
  required String moduleId,
  required String label,
}) {
  final pkg = moduleId.replaceAll('-', '_');
  final compiler = Compiler()..addPlugin(flutterEvalPlugin);
  final program = compiler.compile({
    pkg: {
      'main.dart': '''
import 'package:flutter/widgets.dart';

Widget buildRoot() {
  return Center(child: Text('$label', textDirection: TextDirection.ltr));
}
''',
    },
  });
  final rawBytes = program.write();
  return BodockModuleCrypto.encrypt(
    plaintext: rawBytes,
    moduleId: moduleId,
  );
}

void main() {
  group('BoDockMod (.BDM) extension spec', () {
    test('maps system -> .sys.BDM, first & second -> .flutter.BDM, third -> .web.BDM', () {
      expect(BodockModKind.sys.extension, '.sys.BDM');
      expect(BodockModKind.flutter.extension, '.flutter.BDM');
      expect(BodockModKind.web.extension, '.web.BDM');

      expect(BodockModKind.fromTier('system'), BodockModKind.sys);
      expect(BodockModKind.fromTier('first'), BodockModKind.flutter);
      expect(BodockModKind.fromTier('second'), BodockModKind.flutter);
      expect(BodockModKind.fromTier('third'), BodockModKind.web);

      expect(BodockTier.system.modKind, BodockModKind.sys);
      expect(BodockTier.first.modKind, BodockModKind.flutter);
      expect(BodockTier.second.modKind, BodockModKind.flutter);
      expect(BodockTier.third.modKind, BodockModKind.web);

      expect(BodockModKind.sys.fileNameFor('sys-store'), 'sys-store.sys.BDM');
      expect(BodockModKind.flutter.fileNameFor('mod-clock'), 'mod-clock.flutter.BDM');
      expect(BodockModKind.web.fileNameFor('web-quiz'), 'web-quiz.web.BDM');

      expect(BodockModKind.parseFileName('sys-store.sys.BDM'), BodockModKind.sys);
      expect(BodockModKind.parseFileName('mod-clock.flutter.BDM'), BodockModKind.flutter);
      expect(BodockModKind.parseFileName('web-quiz.web.BDM'), BodockModKind.web);
      expect(BodockModKind.isSupportedModuleFile('legacy.bdec'), isTrue);
      expect(BodockModKind.isSupportedModuleFile('readme.txt'), isFalse);
    });

    test('BodockAbSlotStore writes and hot-swaps .sys.BDM, .flutter.BDM, .web.BDM files', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_bdm_ab_test_');
      addTearDown(() async {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });

      final store = BodockAbSlotStore(tmp);
      await store.init();

      final sysV1 = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([1, 2, 3, 4]),
        moduleId: 'sys-store',
      );
      final flutterV1 = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([10, 20, 30]),
        moduleId: 'mod-clock',
      );
      final flutterV2 = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([99, 88, 77]),
        moduleId: 'mod-clock',
      );
      final webV1 = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([7, 8, 9]),
        moduleId: 'web-quiz',
      );

      expect(
        await store.silentAbUpdate(
          moduleId: 'sys-store',
          tier: 'system',
          version: '1.0.0',
          encryptedBytes: sysV1,
        ),
        isTrue,
      );
      expect(
        await store.silentAbUpdate(
          moduleId: 'mod-clock',
          tier: 'first',
          version: '1.0.0',
          encryptedBytes: flutterV1,
        ),
        isTrue,
      );
      expect(
        await store.silentAbUpdate(
          moduleId: 'web-quiz',
          tier: 'third',
          version: '1.0.0',
          encryptedBytes: webV1,
        ),
        isTrue,
      );

      expect(File('${tmp.path}/sys-store_slot_a.sys.BDM').existsSync(), isTrue);
      expect(File('${tmp.path}/mod-clock_slot_a.flutter.BDM').existsSync(), isTrue);
      expect(File('${tmp.path}/web-quiz_slot_a.web.BDM').existsSync(), isTrue);

      // Hot-swap mod-clock to v2 in slot B
      expect(
        await store.silentAbUpdate(
          moduleId: 'mod-clock',
          tier: 'first',
          version: '2.0.0',
          encryptedBytes: flutterV2,
        ),
        isTrue,
      );
      expect(File('${tmp.path}/mod-clock_slot_b.flutter.BDM').existsSync(), isTrue);
      expect(await store.readActiveBytecode('mod-clock'), Uint8List.fromList([99, 88, 77]));

      // Rollback returns v1 from slot A
      expect(await store.rollback('mod-clock'), isTrue);
      expect(await store.readActiveBytecode('mod-clock'), Uint8List.fromList([10, 20, 30]));
    });

    testWidgets(
      'BodockRfwView executes installed .flutter.BDM first and live hot-swaps v1 -> v2 without kernel rebuild',
      (tester) async {
        final tmp = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('bodock_bdm_live_test_'),
        ))!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });

        final abStore = BodockAbSlotStore(tmp);
        final v1Bdm = _compileFlutterBdm(
          moduleId: 'mod-sample-bdm',
          label: 'BDM_SAMPLE_V1',
        );
        await tester.runAsync(() async {
          await abStore.init();
          await abStore.silentAbUpdate(
            moduleId: 'mod-sample-bdm',
            tier: 'first',
            version: '1.0.0',
            encryptedBytes: v1Bdm,
          );
        });
        final bridge = BodockRootBridge();
        final evcRuntime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const modSample = BodockModuleManifest(
          id: 'mod-sample-bdm',
          name: 'SampleBdm',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          description: 'Sample .flutter.BDM hot-swap test',
          entry: 'main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockRfwView(
                manager: manager,
                module: modSample,
                evcRuntime: evcRuntime,
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();

        expect(find.text('BDM_SAMPLE_V1'), findsOneWidget);

        // Now hot-swap mod-sample-bdm to v2 (.flutter.BDM) in slot B
        evcRuntime.unload('mod-sample-bdm');
        final v2Bdm = _compileFlutterBdm(
          moduleId: 'mod-sample-bdm',
          label: 'BDM_SAMPLE_V2_HOTSWAPPED',
        );
        await tester.runAsync(
          () => abStore.silentAbUpdate(
            moduleId: 'mod-sample-bdm',
            tier: 'first',
            version: '2.0.0',
            encryptedBytes: v2Bdm,
          ),
        );
        manager.attachEvcRuntime(evcRuntime);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();

        expect(find.text('BDM_SAMPLE_V2_HOTSWAPPED'), findsOneWidget);
        expect(find.text('BDM_SAMPLE_V1'), findsNothing);
      },
    );

    testWidgets(
      'BodockRfwView executes installed .web.BDM via onOpenWebView',
      (tester) async {
        final tmp = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('bodock_bdm_web_test_'),
        ))!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });

        final abStore = BodockAbSlotStore(tmp);
        final webPayload = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList(
            utf8.encode(jsonEncode({'url': 'https://timer.bodock.web.app', 'title': 'TimerWeb'})),
          ),
          moduleId: 'timer-web',
        );
        await tester.runAsync(() async {
          await abStore.init();
          await abStore.silentAbUpdate(
            moduleId: 'timer-web',
            tier: 'third',
            version: '1.0.0',
            encryptedBytes: webPayload,
          );
        });
        final bridge = BodockRootBridge();
        final evcRuntime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);

        const webMod = BodockModuleManifest(
          id: 'timer-web',
          name: 'TimerWeb',
          version: '1.0.0',
          layer: BodockLayer.thirdmod,
          description: 'Third-party .web.BDM test',
          entry: 'index.html',
        );

        String? openedUrl;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockRfwView(
                manager: manager,
                module: webMod,
                evcRuntime: evcRuntime,
                onOpenWebView: (url, id) {
                  openedUrl = url;
                  return Center(child: Text('WEB_BDM:$id:$url'));
                },
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();

        expect(openedUrl, 'https://timer.bodock.web.app');
        expect(find.text('WEB_BDM:timer-web:https://timer.bodock.web.app'), findsOneWidget);
      },
    );
  });

  test('Track S-2(f): BodockModuleIds canonicalizes msgdock/*dock aliases and includes class-msg/meal-call in firstPartyModules', () {
    expect(BodockModuleIds.canonicalize('msgdock'), 'class-msg');
    expect(BodockModuleIds.canonicalize('classmsg'), 'class-msg');
    expect(BodockModuleIds.canonicalize('clockdock'), 'clock');
    expect(BodockModuleIds.canonicalize('noisedock'), 'noise');
    expect(BodockModuleIds.canonicalize('randomdock'), 'random');
    expect(BodockModuleIds.canonicalize('calcdock'), 'calculator');
    expect(BodockModuleIds.firstPartyModules, contains('class-msg'));
    expect(BodockModuleIds.firstPartyModules, contains('meal-call'));
  });
}
