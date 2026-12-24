import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R7-04: BodockEvalPlugin controllerId namespacing', () {
    test('namespaceControllerId scopes IDs by callerModuleId idempotently', () {
      expect(
        BodockEvcRuntime.namespaceControllerId('mod-alpha', 'default'),
        'mod-alpha::default',
      );
      expect(
        BodockEvcRuntime.namespaceControllerId('mod-beta', 'default'),
        'mod-beta::default',
      );
      expect(
        BodockEvcRuntime.namespaceControllerId('mod-alpha', 'mod-alpha::default'),
        'mod-alpha::default',
      );
      expect(
        BodockEvcRuntime.namespaceControllerId('  ', ''),
        'unknown::default',
      );
    });

    test('two modules using the same controllerId mutate isolated pen controllers', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_r704_');
      try {
        final bridge = BodockRootBridge();
        final runtime = BodockEvcRuntime(
          abStore: BodockAbSlotStore(tmp),
          bridge: bridge,
        );

        // Simulate module A and module B both invoking pen.setColor with controllerId='default'
        // through the plugin's runtime dispatcher contract.
        final idA = BodockEvcRuntime.namespaceControllerId('mod-a', 'default');
        final idB = BodockEvcRuntime.namespaceControllerId('mod-b', 'default');
        final ctrlA = runtime.penController(idA);
        final ctrlB = runtime.penController(idB);
        expect(identical(ctrlA, ctrlB), isFalse);

        ctrlA.colorValue = 0xFFFF0000;
        ctrlB.colorValue = 0xFF0000FF;
        expect(runtime.penController(idA).colorValue, 0xFFFF0000);
        expect(runtime.penController(idB).colorValue, 0xFF0000FF);

        // WebView controllers are similarly isolated.
        final wvA = runtime.webViewController(idA);
        final wvB = runtime.webViewController(idB);
        expect(identical(wvA, wvB), isFalse);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('bodock_evc_runtime scopes pen/webview bindings and webviewMessage events', () {
      final src = File('lib/src/evc/bodock_evc_runtime.dart').readAsStringSync();
      expect(src, contains("b.emitEvent('root.webviewMessage.\$scopedId', msg);"));
      expect(src, contains('evc.penController(scopedId)'));
      expect(src, contains('evc.webViewController(scopedId)'));
    });
  });

  group('Codock PR #147 .flutter.BDM compatibility', () {
    test('invokeBridgeSync supports clipboard.write alias with permission check', () {
      final bridge = BodockRootBridge();

      // First-party / system tier with os.clipboard capability succeeds synchronously.
      final okRaw = bridge.invokeBridgeSync(
        'clipboard.write',
        jsonEncode({'text': 'hello-codock'}),
        callerTier: BodockTier.first,
        callerModuleId: 'codock-app',
      );
      final ok = jsonDecode(okRaw) as Map<String, dynamic>;
      expect(ok['ok'], isTrue);

      // Third-party module without os.clipboard permission is rejected cleanly.
      final deniedRaw = bridge.invokeBridgeSync(
        'clipboard.write',
        jsonEncode({'text': 'blocked'}),
        callerTier: BodockTier.third,
        callerModuleId: 'untrusted-mod',
      );
      final denied = jsonDecode(deniedRaw) as Map<String, dynamic>;
      expect(denied['ok'], isFalse);
      expect(denied['error'].toString(), contains('os.clipboard'));
    });
  });
}
