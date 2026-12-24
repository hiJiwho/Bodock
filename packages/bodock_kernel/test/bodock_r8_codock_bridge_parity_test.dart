import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R8-01 & BDK-R8-02: Codock bridge parity', () {
    test('module.open works in invokeBridge and invokeBridgeSync with tier enforcement', () async {
      final opened = <String>[];
      final bridge = BodockRootBridge(
        onOpenModuleApp: (id, params) async {
          opened.add(id);
        },
      );

      // Async invokeBridge alias
      final asyncRes = jsonDecode(
        await bridge.invokeBridge(
          'module.open',
          jsonEncode({'moduleId': 'tbp-viewer'}),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-host',
        ),
      ) as Map<String, dynamic>;
      expect(asyncRes['ok'], isTrue);
      expect(opened, contains('tbp-viewer'));

      // Sync invokeBridgeSync alias (used by Codock _bodockSync('module.open', ...))
      final syncRes = jsonDecode(
        bridge.invokeBridgeSync(
          'module.open',
          jsonEncode({'moduleId': 'pdf-viewer'}),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-host',
        ),
      ) as Map<String, dynamic>;
      expect(syncRes['ok'], isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(opened, contains('pdf-viewer'));

      // External tier cannot open a different module
      final deniedRes = jsonDecode(
        bridge.invokeBridgeSync(
          'module.open',
          jsonEncode({'moduleId': 'other-mod'}),
          callerTier: BodockTier.third,
          callerModuleId: 'my-mod',
        ),
      ) as Map<String, dynamic>;
      expect(deniedRes['ok'], isFalse);
    });

    test('ipc.call forwards kv.set, kv.get, and kv.remove to built-in KV handlers', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final bridge = BodockRootBridge();

      final setRes = jsonDecode(
        await bridge.invokeBridge(
          'ipc.call',
          jsonEncode({
            'channel': 'kv.set',
            'payload': {'key': 'codock_key', 'value': 'codock_val'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-app',
        ),
      ) as Map<String, dynamic>;
      expect(setRes['ok'], isTrue);

      final getRes = jsonDecode(
        await bridge.invokeBridge(
          'ipc.call',
          jsonEncode({
            'channel': 'kv.get',
            'payload': {'key': 'codock_key'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-app',
        ),
      ) as Map<String, dynamic>;
      expect(getRes['ok'], isTrue);
      expect(getRes['value'], 'codock_val');

      final remRes = jsonDecode(
        await bridge.invokeBridge(
          'ipc.call',
          jsonEncode({
            'channel': 'kv.remove',
            'payload': {'key': 'codock_key'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-app',
        ),
      ) as Map<String, dynamic>;
      expect(remRes['ok'], isTrue);

      final afterRes = jsonDecode(
        await bridge.invokeBridge(
          'ipc.call',
          jsonEncode({
            'channel': 'kv.get',
            'payload': {'key': 'codock_key'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'codock-app',
        ),
      ) as Map<String, dynamic>;
      expect(afterRes['ok'], isTrue);
      expect(afterRes['value'], isNull);
    });
  });
}
