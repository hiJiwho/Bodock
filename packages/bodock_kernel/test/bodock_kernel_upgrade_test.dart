import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockModuleManager.isNewerVersion', () {
    test('compares semantic versions accurately', () {
      expect(BodockModuleManager.isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.1.0', '1.0.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('v1.2.0', '1.1.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0-beta'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0+2', '1.0.0+1'), isTrue);

      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.1'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0-beta', '1.0.0'), isFalse);
    });
  });

  group('Required Layer 1A system modules & built-in IPC services', () {
    test('defines all 10 required Layer 1A system modules', () {
      expect(
        BodockModuleManager.requiredSystemModuleIds,
        containsAll([
          'sys-store',
          'sys-auth',
          'sys-rtdb',
          'sys-drive',
          'sys-neis',
          'sys-school',
          'sys-pdf',
          'sys-tbp',
          'sys-ppt-overlay',
          'second-layer',
        ]),
      );
      expect(BodockModuleManager.requiredSystemModuleIds.length, 10);
    });

    test('registers all 9 system IPC services immediately on construction', () async {
      final opened = <String>[];
      final manager = BodockModuleManager(
        syscalls: BodockSyscalls(
          onOpenModule: (moduleId, params) async {
            opened.add(moduleId);
          },
        ),
      );

      const expectedServices = [
        'sys-neis',
        'sys-rtdb',
        'sys-auth',
        'sys-drive',
        'sys-school',
        'sys-pdf',
        'sys-tbp',
        'sys-ppt-overlay',
        'sys-store',
      ];

      for (final svc in expectedServices) {
        expect(
          manager.syscalls.hasService(svc),
          isTrue,
          reason: 'Expected IPC service $svc to be registered',
        );
      }

      // Verify working fallback/live handlers for each service
      final meal = await manager.syscalls.ipcCall('sys-neis', 'getMeal');
      expect(meal['dishes'], isA<List>());

      final otp = await manager.syscalls.ipcCall('sys-auth', 'encodeOtp', {
        'cloudId': '07',
        'totp': '4821',
      });
      expect((otp['code'] as String).length, 6);
      final decoded = await manager.syscalls.ipcCall('sys-auth', 'decodeOtp', {
        'code': otp['code'],
      });
      expect(decoded['cloudId'], '07');
      expect(decoded['totp'], '4821');

      final folders =
          await manager.syscalls.ipcCall('sys-drive', 'ensureStandardFolders');
      expect(folders['ok'], isTrue);

      final school = await manager.syscalls.ipcCall('sys-school', 'getProfile');
      expect(school['schoolName'], isNotEmpty);

      final pdf = await manager.syscalls.ipcCall('sys-pdf', 'openPdf');
      expect(pdf['ok'], isTrue);
      expect(opened, contains('second-layer'));

      final tbp = await manager.syscalls.ipcCall('sys-tbp', 'listTextbooks');
      expect(tbp['files'], isA<List>());

      final overlayStart =
          await manager.syscalls.ipcCall('sys-ppt-overlay', 'startOverlay');
      expect(overlayStart['overlayActive'], isTrue);
      final overlayStop =
          await manager.syscalls.ipcCall('sys-ppt-overlay', 'stopOverlay');
      expect(overlayStop['overlayActive'], isFalse);

      final installed =
          await manager.syscalls.ipcCall('sys-store', 'listInstalled');
      expect(installed, isA<List>());
    });
  });
}
