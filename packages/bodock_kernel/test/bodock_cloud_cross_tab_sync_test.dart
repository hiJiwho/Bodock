import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('CloudDock cross-tab sync & popup rehydration', () {
    test('ensureCloudCrossTabSync is idempotent and reloadCloudSessionFromStorage rehydrates token from sys-auth', () async {
      final syscalls = BodockSyscalls();
      final manager = BodockModuleManager(syscalls: syscalls);
      addTearDown(manager.dispose);

      // Register after BodockModuleManager construction so built-in registration
      // does not overwrite the test stub.
      String? seenAccessToken;
      manager.syscalls.registerService('sys-drive', (method, params) async {
        if (method == 'listFolder') {
          seenAccessToken = params['accessToken']?.toString();
          return <String, dynamic>{
            'ok': true,
            'origin': 'drive',
            'files': const <Map<String, dynamic>>[],
          };
        }
        return <String, dynamic>{'ok': true};
      });

      // Calling repeatedly must be a safe no-op.
      manager.ensureCloudCrossTabSync();
      manager.ensureCloudCrossTabSync();
      expect(manager.cloudConnected, isFalse);

      // Simulate another popup/tab persisting an approved teacher Drive token.
      await syscalls.kvSet('sys-auth', 'class_drive_token', 'tok_cross_tab_123');
      await manager.reloadCloudSessionFromStorage();

      expect(manager.cloudConnected, isTrue);
      expect(manager.cloudDriveToken, 'tok_cross_tab_123');
      expect(seenAccessToken, 'tok_cross_tab_123');
    });
  });
}
