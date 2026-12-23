import 'dart:async';
import 'dart:io';

import 'package:bodock_class/services/deep_link_platform_io.dart';
import 'package:bodock_class/services/windows_desktop_shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows registry subprocess timeout hardening', () {
    tearDown(() {
      WindowsDesktopShellService.regCommandTimeout = const Duration(seconds: 10);
    });

    test('registerWindowsUrlProtocols times out cleanly when reg.exe hangs', () async {
      final ok = await registerWindowsUrlProtocols(
        schemes: const {'bodock'},
        executablePath: r'C:\Program Files\BoDock\bodock.exe',
        isWindowsOverride: true,
        timeout: const Duration(milliseconds: 30),
        commandRunner: (_, _) => Completer<ProcessResult>().future,
      );
      expect(ok, isFalse);
    });

    test('registerWindowsUrlProtocols succeeds when reg.exe completes within timeout', () async {
      var calls = 0;
      final ok = await registerWindowsUrlProtocols(
        schemes: const {'bodock'},
        executablePath: r'C:\Program Files\BoDock\bodock.exe',
        isWindowsOverride: true,
        timeout: const Duration(seconds: 1),
        commandRunner: (exe, args) async {
          expect(exe, 'reg');
          calls++;
          return ProcessResult(100 + calls, 0, '', '');
        },
      );
      expect(ok, isTrue);
      expect(calls, 3);
    });

    test('WindowsDesktopShellService setBootAutoStart & migrateLegacyAutoStart honor regCommandTimeout', () async {
      expect(
        WindowsDesktopShellService.regCommandTimeout,
        const Duration(seconds: 10),
      );
      WindowsDesktopShellService.regCommandTimeout =
          const Duration(milliseconds: 30);

      final setOk = await WindowsDesktopShellService.setBootAutoStart(
        true,
        isWindowsOverride: true,
        executablePath: r'C:\Program Files\BoDock\bodock.exe',
        commandRunner: (_, _) => Completer<ProcessResult>().future,
      );
      expect(setOk, isFalse);

      final migrated = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: true,
        isWindowsOverride: true,
        executablePath: r'C:\Program Files\BoDock\bodock.exe',
        commandRunner: (_, _) => Completer<ProcessResult>().future,
      );
      expect(migrated.changed, isFalse);
    });
  });
}
