import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bodockWebResetCloudSessionBusForTest();
  });

  tearDown(() {
    bodockWebResetCloudSessionBusForTest();
  });

  group('CloudDock cross-tab sync & popup rehydration', () {
    test(
      'ensureCloudCrossTabSync is idempotent and reloadCloudSessionFromStorage rehydrates token from sys-auth',
      () async {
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
        await syscalls.kvSet(
          'sys-auth',
          'class_drive_token',
          'tok_cross_tab_123',
        );
        await manager.reloadCloudSessionFromStorage();

        expect(manager.cloudConnected, isTrue);
        expect(manager.cloudDriveToken, 'tok_cross_tab_123');
        expect(manager.cloudQrStatusText, 'Google Drive 연결됨');
        expect(seenAccessToken, 'tok_cross_tab_123');
      },
    );

    test(
      'BroadcastChannel session_connected immediately updates home tab without writing class_drive_token to storage',
      () async {
        final homeSyscalls = BodockSyscalls();
        final homeManager = BodockModuleManager(syscalls: homeSyscalls);
        addTearDown(homeManager.dispose);

        String? seenDriveToken;
        homeManager.syscalls.registerService('sys-drive', (
          method,
          params,
        ) async {
          if (method == 'listFolder') {
            seenDriveToken = params['accessToken']?.toString();
            return <String, dynamic>{
              'ok': true,
              'origin': 'drive',
              'files': const <Map<String, dynamic>>[
                {'id': 'f1', 'name': '국어2-1.tbp'},
              ],
            };
          }
          return <String, dynamic>{'ok': true};
        });

        homeManager.ensureCloudCrossTabSync();
        expect(homeManager.cloudConnected, isFalse);

        // Simulate CloudDock popup tab broadcasting OTP approval (zero-persistence RAM only).
        bodockWebBroadcastCloudSession(<String, dynamic>{
          'type': 'session_connected',
          'senderId': 'popup_peer_otp_1',
          'accessToken': 'tok_otp_ram_only_999',
          'teacherName': '김보독',
          'cloudId': 'OTP',
          'otp': '601947',
        });

        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(homeManager.cloudConnected, isTrue);
        expect(homeManager.cloudDriveToken, 'tok_otp_ram_only_999');
        expect(homeManager.cloudTeacherName, '김보독');
        expect(homeManager.cloudOtp, '601947');
        expect(homeManager.cloudQrStatusText, 'Google Drive 연결됨');
        expect(homeManager.cloudQrStatusText.contains('만료'), isFalse);
        expect(seenDriveToken, 'tok_otp_ram_only_999');

        // Zero-persistence security default: token must NOT be persisted in KV storage.
        final storedToken = await homeSyscalls.kvGet(
          'sys-auth',
          'class_drive_token',
        );
        expect(storedToken, isNull);
      },
    );

    test(
      'Reopening CloudDock popup rehydrates RAM session via sync_request/sync_response handshake',
      () async {
        final homeSyscalls = BodockSyscalls();
        final homeManager = BodockModuleManager(syscalls: homeSyscalls);
        addTearDown(homeManager.dispose);
        homeManager.syscalls.registerService('sys-drive', (
          method,
          params,
        ) async {
          return <String, dynamic>{
            'ok': true,
            'origin': 'drive',
            'files': const <Map<String, dynamic>>[],
          };
        });

        homeManager.ensureCloudCrossTabSync();
        bodockWebBroadcastCloudSession(<String, dynamic>{
          'type': 'session_connected',
          'senderId': 'initial_popup_peer',
          'accessToken': 'tok_reopen_ram_777',
          'teacherName': '이선생',
          'cloudId': 'OTP',
          'otp': '123456',
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(homeManager.cloudConnected, isTrue);

        // Now simulate closing the original popup and opening a brand-new CloudDock popup window.
        final reopenedSyscalls = BodockSyscalls();
        final reopenedPopup = BodockModuleManager(syscalls: reopenedSyscalls);
        addTearDown(reopenedPopup.dispose);

        String? popupDriveToken;
        reopenedPopup.syscalls.registerService('sys-drive', (
          method,
          params,
        ) async {
          if (method == 'listFolder') {
            popupDriveToken = params['accessToken']?.toString();
          }
          return <String, dynamic>{
            'ok': true,
            'origin': 'drive',
            'files': const <Map<String, dynamic>>[],
          };
        });

        await reopenedPopup.ensureCloudSessionStarted();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(reopenedPopup.cloudConnected, isTrue);
        expect(reopenedPopup.cloudDriveToken, 'tok_reopen_ram_777');
        expect(reopenedPopup.cloudTeacherName, '이선생');
        expect(reopenedPopup.cloudQrStatusText, 'Google Drive 연결됨');
        expect(popupDriveToken, 'tok_reopen_ram_777');
      },
    );

    test(
      'session_disconnected clears RAM session on sibling tab',
      () async {
        final homeManager = BodockModuleManager(syscalls: BodockSyscalls());
        addTearDown(homeManager.dispose);
        homeManager.syscalls.registerService('sys-drive', (
          method,
          params,
        ) async {
          return <String, dynamic>{
            'ok': true,
            'origin': 'drive',
            'files': const <Map<String, dynamic>>[],
          };
        });

        homeManager.ensureCloudCrossTabSync();
        bodockWebBroadcastCloudSession(<String, dynamic>{
          'type': 'session_connected',
          'senderId': 'popup_peer_2',
          'accessToken': 'tok_temp_555',
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(homeManager.cloudConnected, isTrue);

        bodockWebBroadcastCloudSession(<String, dynamic>{
          'type': 'session_disconnected',
          'senderId': 'popup_peer_2',
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(homeManager.cloudConnected, isFalse);
        expect(homeManager.cloudDriveToken, isNull);
      },
    );
  });
}
