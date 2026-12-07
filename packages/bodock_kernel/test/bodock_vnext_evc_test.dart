import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockModuleCrypto', () {
    test('encrypts and decrypts payload with integrity check', () {
      final plain = Uint8List.fromList(List<int>.generate(256, (i) => i));
      final envelope = BodockModuleCrypto.encrypt(
        plaintext: plain,
        moduleId: 'sys-store',
      );
      expect(BodockModuleCrypto.isEncryptedEnvelope(envelope), isTrue);
      expect(envelope.length, plain.length + BodockModuleCrypto.headerLength);

      final decrypted = BodockModuleCrypto.decrypt(
        envelope: envelope,
        moduleId: 'sys-store',
      );
      expect(decrypted, equals(plain));

      // Tampering a single bit must fail HMAC check
      final tampered = Uint8List.fromList(envelope);
      tampered[tampered.length - 1] ^= 0x01;
      expect(
        () => BodockModuleCrypto.decrypt(
          envelope: tampered,
          moduleId: 'sys-store',
        ),
        throwsFormatException,
      );

      // Wrong moduleId must fail
      expect(
        () => BodockModuleCrypto.decrypt(
          envelope: envelope,
          moduleId: 'mod-meal',
        ),
        throwsFormatException,
      );
    });
  });

  group('BodockAbSlotStore & BodockEvcRuntime', () {
    test('stages encrypted EVC in A/B slots, runs functions/widgets, and rolls back', () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_ab_test_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      final bridge = BodockRootBridge();
      await bridge.init();
      final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

      // Compile v1 Flutter widget module to EVC bytecode
      final compiler1 = Compiler()..addPlugin(flutterEvalPlugin);
      final prog1 = compiler1.compile({
        'mod_meal': {
          'main.dart': '''
            import 'package:flutter/material.dart';

            String getVersion() => '1.0.0';

            Widget buildRoot() {
              return const MaterialApp(
                home: Scaffold(
                  body: Center(child: Text('Meal v1 EVC')),
                ),
              );
            }
          ''',
        },
      });
      final enc1 = BodockModuleCrypto.encrypt(
        plaintext: prog1.write().buffer.asUint8List(),
        moduleId: 'mod-meal',
      );

      final updated1 = await abStore.silentAbUpdate(
        moduleId: 'mod-meal',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: enc1,
        expectedSha256: BodockModuleCrypto.sha256Hex(enc1),
      );
      expect(updated1, isTrue);
      expect(abStore.getRecord('mod-meal')?.activeSlot, 'a');

      // Execute function & render widget from encrypted slot A
      final verRes = await runtime.executeFunction(
        moduleId: 'mod-meal',
        libraryUri: 'package:mod_meal/main.dart',
        functionName: 'getVersion',
      );
      expect(verRes.ok, isTrue);
      expect(verRes.value, '1.0.0');

      final widget = await runtime.buildModuleWidget(
        moduleId: 'mod-meal',
        libraryUri: 'package:mod_meal/main.dart',
      );
      expect(widget, isA<Widget>());

      // While in-use, silentAbUpdate must skip
      final skipped = await abStore.silentAbUpdate(
        moduleId: 'mod-meal',
        tier: 'first',
        version: '2.0.0',
        encryptedBytes: enc1,
      );
      expect(skipped, isFalse);

      // Unload (idle) -> stage v2 into slot B
      runtime.unload('mod-meal');
      final compiler2 = Compiler()..addPlugin(flutterEvalPlugin);
      final prog2 = compiler2.compile({
        'mod_meal': {
          'main.dart': '''
            String getVersion() => '2.0.0';
          ''',
        },
      });
      final enc2 = BodockModuleCrypto.encrypt(
        plaintext: prog2.write().buffer.asUint8List(),
        moduleId: 'mod-meal',
      );
      final updated2 = await abStore.silentAbUpdate(
        moduleId: 'mod-meal',
        tier: 'first',
        version: '2.0.0',
        encryptedBytes: enc2,
      );
      expect(updated2, isTrue);
      expect(abStore.getRecord('mod-meal')?.activeSlot, 'b');

      final verRes2 = await runtime.executeFunction(
        moduleId: 'mod-meal',
        libraryUri: 'package:mod_meal/main.dart',
        functionName: 'getVersion',
      );
      expect(verRes2.ok, isTrue);
      expect(verRes2.value, '2.0.0');

      // Explicit rollback returns to slot A (v1.0.0)
      runtime.unload('mod-meal');
      expect(await abStore.rollback('mod-meal'), isTrue);
      expect(abStore.getRecord('mod-meal')?.activeSlot, 'a');
    });
  });

  group('BodockRootBridge & BodockNativePenEngine', () {
    test('supports IPC callbacks and teacher/classroom mode separation', () async {
      final bridge = BodockRootBridge();
      await bridge.init();
      expect(bridge.mode, BodockOperatingMode.classroom);

      String? receivedMode;
      bridge.onEvent('root.modeChanged', (p) => receivedMode = p);
      await bridge.setMode(BodockOperatingMode.teacher);
      expect(bridge.mode, BodockOperatingMode.teacher);
      expect(receivedMode, contains('teacher'));

      bridge.registerIpc('sys-auth.ping', (payload) => '{"ok":true,"echo":$payload}');
      final resp = await bridge.callIpc('sys-auth.ping', '{"hi":1}');
      expect(resp, '{"ok":true,"echo":{"hi":1}}');
    });

    test('BodockPenController records strokes, undo/redo, and JSON round-trip', () {
      final ctrl = BodockPenController();
      ctrl.colorValue = 0xFFFF0000;
      ctrl.strokeWidth = 6.0;
      ctrl.beginStroke(const Offset(10, 10));
      ctrl.appendPoint(const Offset(40, 50));
      ctrl.endStroke();

      expect(ctrl.strokes.length, 1);
      final json = ctrl.exportJson();
      ctrl.clear();
      expect(ctrl.strokes, isEmpty);

      ctrl.importJson(json);
      expect(ctrl.strokes.length, 1);
      expect(ctrl.strokes.first.colorValue, 0xFFFF0000);
      ctrl.undo();
      expect(ctrl.strokes, isEmpty);
      ctrl.redo();
      expect(ctrl.strokes.length, 1);
    });
  });
}
